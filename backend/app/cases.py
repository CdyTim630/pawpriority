"""獸醫端：案件清單、看診、改順序、放行。

順序由程式算，語言模型只寫摘要；摘要失敗時清單和排序照常。只有獸醫能調低級別和解除暫停。
"""
import hashlib
import json
from dataclasses import dataclass
from datetime import datetime, timedelta
from threading import Lock
from typing import Literal
from uuid import uuid4

from fastapi import APIRouter, BackgroundTasks, HTTPException
from pydantic import BaseModel, ConfigDict
from sqlalchemy import select, update
from sqlalchemy.orm import Session

from . import ai, seed, triage, wound_form
from .ai.summary import ASK_FIRST, CHECKLIST
from .db import SessionLocal
from .deps import Db, Vet
from .models import Animal, AuditLog, EmergencyAlert, HealthEvent, HealthEventReport, Question, Report, User
from .reports import OPEN_CASE, assign_dog, case_state, pause_cagemates, raise_alert
from .writes import audit, serialize

router = APIRouter()

Level = Literal["red", "orange", "yellow", "green"]
# 放行另外走 /release
MOVES = {"waiting": {"in_care", "at_hospital"}, "in_care": {"at_hospital", "closed_paused"}, "at_hospital": {"in_care"}}
ORDER_REASONS = ("現場看過，有狗比較急", "現場看過，有狗可以等", "同籠或同區一起看", "其他")


# --- 排序 ---
def urgency(e: HealthEvent) -> tuple:
    """級別 → 疑似傳染在前 → 等最久的在前 → 編號小的在前。"""
    return triage.order().index(e.level), not e.infectious, e.opened_at, e.animal_id or 10**9, e.id


def arrange(events: list[HealthEvent]) -> list[HealthEvent]:
    """獸醫排過的保持原樣；其他的插在第一個比它不急的前面，所以紅、橙不會被壓在下面。"""
    out = sorted((e for e in events if e.manual_order is not None), key=lambda e: e.manual_order)
    for e in sorted((e for e in events if e.manual_order is None), key=urgency):
        at = next((i for i, x in enumerate(out) if urgency(x) > urgency(e)), len(out))
        out.insert(at, e)
    return out


def open_cases(db: Session) -> list[HealthEvent]:
    return arrange(list(db.scalars(select(HealthEvent).where(HealthEvent.status.in_(OPEN_CASE)))))


# --- 紀錄與摘要 ---
@dataclass
class Entry:
    at: datetime
    who: str | None  # null 是系統或匯入的紀錄
    kind: Literal["said", "answer", "note", "alert", "dispute"]
    text: str

    @property
    def tells(self) -> bool:
        """有沒有說到狀況。「按下急件」和「AI 聽錯了」沒有，不拿去寫摘要。"""
        return self.kind not in ("alert", "dispute")


def entries(db: Session, e: HealthEvent) -> list[Entry]:
    """這個案件的原始紀錄。摘要的每一句都要對得回這裡。"""
    said = db.execute(
        select(Report, User.name).join(User, User.id == Report.user_id)
        .join(HealthEventReport, HealthEventReport.report_id == Report.id)
        .where(HealthEventReport.health_event_id == e.id).order_by(Report.id)
    ).all()
    answers = db.execute(
        select(Question, User.name).join(User, User.id == Question.asked_to)
        .where(Question.health_event_id == e.id, Question.answer.is_not(None)).order_by(Question.id)
    ).all()
    presses = db.execute(
        select(EmergencyAlert, User.name).join(User, User.id == EmergencyAlert.user_id)
        .where(EmergencyAlert.health_event_id == e.id).order_by(EmergencyAlert.id)
    ).all()
    known = [r.text for r, _ in said] + [q.text + q.answer for q, _ in answers]
    from_reports = {r.client_id for r, _ in said}
    out = [Entry(a.created_at, name, "alert", "按下急件") for a, name in presses if a.client_id not in from_reports]
    for r, name in said:
        out.append(Entry(r.created_at, name, "said", r.text))
        if r.disputed:
            out.append(Entry(r.created_at, name, "dispute", "說 AI 聽錯了上面這句，請直接問本人"))
        out += [Entry(r.created_at, who, "answer", f"{q.text}{q.answer}") for q, who in answers if q.report_id == r.id]
    # 放最後：便便照片的分數和志工的回答同時間，要排在回答後面，清單才看得到開案的原因
    out += [Entry(e.opened_at, None, "note", x) for x in e.report_quotes if not any(x in k for k in known)]
    return sorted(out, key=lambda x: x.at)


def lines_of(e: HealthEvent, log: list[Entry]) -> list[str]:
    """要給語言模型整理的紀錄。同籠觀察沒有症狀，也沒有人說過話，不用整理。"""
    if not e.symptoms and not any(x.kind in ("said", "answer") for x in log):
        return []
    return [x.text for x in log if x.tells]


def key_of(name: str, lines: list[str]) -> str:
    return hashlib.sha256(json.dumps([name, lines], ensure_ascii=False).encode()).hexdigest()


_writing = Lock()


def write_summaries(case_ids: list[int]) -> None:
    """背景執行，一次一件。正在寫的時候不重複開；畫面每 3 秒更新，下一次會補上。"""
    if not _writing.acquire(blocking=False):
        return
    try:
        for case_id in case_ids:
            with SessionLocal() as db:
                e = db.get(HealthEvent, case_id)
                if e is None:
                    continue
                dogs = dict(db.execute(select(Animal.id, Animal.name)).all())
                name, lines = dogs.get(e.animal_id, "這隻狗"), lines_of(e, entries(db, e))
                key = key_of(name, lines)
                if not lines or e.summary_key == key:
                    continue
                db.rollback()  # 等 AI 的時候不佔用資料庫連線
                try:
                    summary = ai.summarize(lines, name, list(dogs.values())).model_dump()
                except ai.AiFailed:
                    summary = None
                # key 是內容算出來的；這段時間有新回報的話，key 會對不上，下次再寫
                db.execute(update(HealthEvent).where(HealthEvent.id == case_id).values(summary=summary, summary_key=key))
                db.commit()
    finally:
        _writing.release()


# --- 輸出 ---
class DogOut(BaseModel):
    model_config = {"from_attributes": True}
    id: int
    shelter_no: str
    name: str
    cage: str


class PatientOut(DogOut):
    sex: str
    age: int
    weight_kg: float

    @classmethod
    def of(cls, a: Animal) -> "PatientOut":
        return cls(**DogOut.model_validate(a).model_dump(), sex=a.sex, age=seed.demo_now().year - a.birth_year, weight_kg=a.weight_kg)


class CaseOut(BaseModel):
    id: int
    animal: PatientOut | None
    level: Level
    level_label: str
    infectious: bool
    status: str
    symptoms: list[str]
    line: str  # 一行摘要
    line_by_ai: bool
    reason: str  # 為什麼排在這裡：只看級別、疑似傳染、等待時間
    see_within_min: int | None  # 分級表寫的時間；0 是馬上，null 是排進下次看診
    see_by: str | None  # 最晚幾點要看
    next_visit: str | None  # 綠級：排進哪天看診
    wound_photos: int  # 有幾張傷口照片
    overdue: bool  # 還沒開始看，而且已經超過上面的時間
    alerted_at: str | None  # 志工按過急件的時間，例如 09:00
    reporters: list[str]
    summary_state: Literal["none", "pending", "ready", "failed"]


class OrderNote(BaseModel):
    user_name: str
    reason: str


class CaseListOut(BaseModel):
    open: list[CaseOut]
    closed_paused: list[CaseOut]  # 已結案，但還沒放行
    order: OrderNote | None  # 獸醫調過順序
    order_reasons: list[str]


class EntryOut(BaseModel):
    at: str
    user_name: str | None
    kind: str
    text: str


class SentenceOut(BaseModel):
    text: str
    source: int  # entries 的第幾筆，從 0 開始


class MateOut(BaseModel):
    animal: DogOut
    paused: bool
    case_id: int | None


class CaseDetailOut(CaseOut):
    wounds: list[wound_form.WoundOut]
    entries: list[EntryOut]
    summary: list[SentenceOut]
    missing: list[str]
    ask_first: list[str]  # 這種狀況固定要先問的事，不管說過沒有
    cagemates: list[MateOut]
    other_case_ids: list[int]  # 同一隻狗其他還沒放行的案件


def waited(e: HealthEvent) -> str:
    hours = int((seed.demo_now() - e.opened_at).total_seconds() // 3600)
    if hours < 1:
        return "剛回報"
    days, rest = divmod(hours, 24)
    text = "等了 " + " ".join([f"{days} 天"] * (days > 0) + [f"{rest} 小時"] * (rest > 0))
    day = e.opened_at.astimezone(seed.demo_now().tzinfo).date()
    return text if day == seed.demo_now().date() else f"{text}（{day.month}/{day.day} 回報）"  # 原句裡的「早上」才不會看錯天


def overdue(e: HealthEvent) -> bool:
    limit = triage.see_within(e.level)
    return limit is not None and e.status == "waiting" and seed.demo_now() - e.opened_at > timedelta(minutes=limit)


def show(db: Session, e: HealthEvent, log: list[Entry] | None = None) -> CaseOut:
    log = entries(db, e) if log is None else log
    dog = db.get(Animal, e.animal_id) if e.animal_id else None
    label = {code: s["label"] for code, s in triage.symptoms().items()}
    lines = lines_of(e, log)
    fresh = e.summary_key == key_of(dog.name if dog else "這隻狗", lines)
    state = "none" if not lines else "pending" if not fresh else "ready" if e.summary else "failed"
    if state == "ready":
        line = "".join(f"{x['text'].rstrip('。')}。" for x in e.summary["sentences"])
    else:
        line = next((x.text for x in reversed(log) if x.tells), "志工按了急件，還沒說明狀況")
    level = triage.label(e.level)
    alerted = db.scalar(select(EmergencyAlert.created_at).where(EmergencyAlert.health_event_id == e.id).order_by(EmergencyAlert.id).limit(1))
    return CaseOut(
        id=e.id, animal=dog and PatientOut.of(dog), see_within_min=triage.see_within(e.level), see_by=triage.see_by(e.level, e.opened_at), overdue=overdue(e),
        next_visit=triage.next_visit(e.level), wound_photos=wound_form.count(db, e.id),
        alerted_at=alerted and f"{alerted.astimezone(seed.demo_now().tzinfo):%H:%M}", reporters=list(dict.fromkeys(x.who for x in log if x.who)), level=e.level, level_label=level, infectious=e.infectious, status=e.status,
        symptoms=[label[s] for s in e.symptoms], line=line, line_by_ai=state == "ready", summary_state=state,
        reason="・".join([f"{level}級", *(["疑似傳染"] if e.infectious else []), waited(e)]),
    )


def detail(db: Session, e: HealthEvent) -> CaseDetailOut:
    log = entries(db, e)
    base = show(db, e, log)
    tz = seed.demo_now().tzinfo
    summary, missing = [], []
    if base.summary_state == "ready":
        at = [i for i, x in enumerate(log) if x.tells]
        summary = [SentenceOut(text=x["text"], source=at[x["source"] - 1]) for x in e.summary["sentences"]]
        missing = [CHECKLIST[m] for m in e.summary["missing"]]
    paused = {}
    for i, animal_id in db.execute(select(HealthEvent.id, HealthEvent.animal_id).where(HealthEvent.released_at.is_(None)).order_by(HealthEvent.id.desc())):
        paused[animal_id] = i
    mates = [] if e.animal_id is None else db.scalars(
        select(Animal).where(Animal.cage == base.animal.cage, Animal.id != e.animal_id).order_by(Animal.id)
    )
    others = [] if e.animal_id is None else db.scalars(
        select(HealthEvent.id).where(HealthEvent.animal_id == e.animal_id, HealthEvent.id != e.id, HealthEvent.released_at.is_(None))
    )
    return CaseDetailOut(
        **base.model_dump(), wounds=wound_form.of_case(db, e.id), summary=summary, missing=missing, ask_first=[q for s in e.symptoms for q in ASK_FIRST.get(s, ())], other_case_ids=list(others),
        entries=[EntryOut(at=x.at.astimezone(tz).isoformat(), user_name=x.who, kind=x.kind, text=x.text) for x in log],
        cagemates=[MateOut(animal=DogOut.model_validate(a), paused=a.id in paused, case_id=paused.get(a.id)) for a in mates],
    )


def order_note(db: Session, events: list[HealthEvent]) -> OrderNote | None:
    if all(e.manual_order is None for e in events):
        return None
    row = db.execute(
        select(AuditLog, User.name).join(User, User.id == AuditLog.user_id).where(AuditLog.action == "case.order")
        .order_by(AuditLog.id.desc()).limit(1)
    ).first()
    return row and OrderNote(user_name=row[1], reason=row[0].after["reason"])


# --- 路徑 ---
def get_case(db: Session, case_id: int) -> HealthEvent:
    e = db.get(HealthEvent, case_id, populate_existing=True)
    if e is None:
        raise HTTPException(404, "找不到這個案件")
    return e


@router.get("/cases")
def list_cases(db: Db, _: Vet, later: BackgroundTasks) -> CaseListOut:
    events = open_cases(db)
    rows = [show(db, e) for e in events]
    if stale := [r.id for r in rows if r.summary_state == "pending"]:
        later.add_task(write_summaries, stale)
    closed = db.scalars(
        select(HealthEvent).where(HealthEvent.status == "closed_paused", HealthEvent.animal_id.is_not(None)).order_by(HealthEvent.opened_at, HealthEvent.id)
    )
    return CaseListOut(open=rows, closed_paused=[show(db, e) for e in closed], order=order_note(db, events), order_reasons=list(ORDER_REASONS))


@router.get("/cases/{case_id}")
def read_case(case_id: int, db: Db, _: Vet, later: BackgroundTasks) -> CaseDetailOut:
    out = detail(db, get_case(db, case_id))
    if out.summary_state == "pending":
        later.add_task(write_summaries, [case_id])
    return out


@router.post("/cases/{case_id}/summary", status_code=202)
def retry_summary(case_id: int, db: Db, _: Vet, later: BackgroundTasks) -> None:
    """上次沒寫成功，再請 AI 整理一次。"""
    e = get_case(db, case_id)
    if e.summary is None:
        e.summary_key = None
        db.commit()
        later.add_task(write_summaries, [case_id])


class OrderIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    case_ids: list[int]
    reason: Literal[ORDER_REASONS]


@router.put("/cases/order", status_code=204)
def set_order(body: OrderIn, db: Db, user: Vet) -> None:
    serialize(db)
    before = open_cases(db)
    by_id = {e.id: e for e in before}
    if sorted(body.case_ids) != sorted(by_id):
        raise HTTPException(409, "清單剛剛有變動，請看過新的清單再排一次")
    for i, case_id in enumerate(body.case_ids):
        by_id[case_id].manual_order = i
    audit(db, user, "case.order", "cases", {"case_ids": [e.id for e in before]}, {"case_ids": body.case_ids, "reason": body.reason})
    db.commit()


@router.delete("/cases/order", status_code=204)
def reset_order(db: Db, user: Vet) -> None:
    """改回自動排序。"""
    serialize(db)
    before = open_cases(db)
    if any(e.manual_order is not None for e in before):
        for e in before:
            e.manual_order = None
        audit(db, user, "case.order", "cases", {"case_ids": [e.id for e in before]}, {"case_ids": [e.id for e in arrange(before)], "reason": "改回自動排序"})
    db.commit()


class CaseEdit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    level: Level | None = None
    status: Literal["in_care", "at_hospital", "closed_paused"] | None = None
    animal_id: int | None = None  # 志工沒說是哪一隻時，由獸醫補上


@router.patch("/cases/{case_id}")
def edit_case(case_id: int, body: CaseEdit, db: Db, user: Vet) -> CaseDetailOut:
    serialize(db)
    e = get_case(db, case_id)
    if body.status == e.status and body.level is None and body.animal_id is None:
        return detail(db, e)  # 重按
    if e.status not in OPEN_CASE:
        raise HTTPException(409, "這個案件已經結束，不能再改")
    if body.animal_id is not None:
        if e.animal_id is not None:
            raise HTTPException(409, "這個案件已經有狗了")
        if db.get(Animal, body.animal_id) is None:
            raise HTTPException(422, "找不到這隻狗")
        e = assign_dog(db, user, e, body.animal_id)
        if e.infectious:
            pause_cagemates(db, user, e.animal_id)
    before = case_state(e)
    if body.level is not None and body.level != e.level:
        was_urgent = e.level in triage.URGENT
        e.level, e.manual_order = body.level, None  # 級別變了，照新的級別重新排位
        if not was_urgent:
            raise_alert(db, user, e, uuid4())
    if body.status is not None and body.status != e.status:
        if body.status not in MOVES[e.status]:
            raise HTTPException(409, "要先開始看診" if e.status == "waiting" else "現在不能這樣改，請重新整理")
        e.status = body.status
    if case_state(e) != before:
        audit(db, user, "case.update", f"case:{e.id}", before, case_state(e))
    db.flush()
    out = detail(db, e)
    db.commit()
    return out


@router.post("/cases/{case_id}/release")
def release(case_id: int, db: Db, user: Vet) -> CaseDetailOut:
    """可以放風。只解除這一個案件；同籠的狗、同一隻狗的其他案件要分開放行。不會改動已發布的班表。"""
    serialize(db)
    e = get_case(db, case_id)
    if e.status != "released":
        if e.animal_id is None:
            raise HTTPException(409, "還不知道是哪一隻狗，不能放行")
        if e.status not in ("in_care", "closed_paused"):
            raise HTTPException(409, "要先開始看診，才能放行")
        before = case_state(e)
        e.status, e.released_at, e.released_by = "released", seed.demo_now(), user.id
        audit(db, user, "case.release", f"case:{e.id}", before, case_state(e))
        db.flush()
    out = detail(db, e)
    db.commit()
    return out


class SymptomOut(BaseModel):
    label: str
    level: Level
    infectious: bool


class LevelOut(BaseModel):
    level: Level
    label: str
    see_within_min: int | None  # null 是排進下次看診


class TriageOut(BaseModel):
    approved_by_vet: bool
    levels: list[LevelOut]
    symptoms: list[SymptomOut]


@router.get("/triage")
def triage_table(_: Vet) -> TriageOut:
    return TriageOut.model_validate(seed.load("triage"))
