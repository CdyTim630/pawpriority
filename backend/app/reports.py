"""說話回報：收下原文 → AI 拆成事實 → 依固定的表處理。

變嚴（擋下、暫停）可以自動；放寬一定要人。處理方式只由 (type, basis) 決定，見 docs/2-data-api.md。
"""
import io
import logging
import wave
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, Body, HTTPException
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import delete, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from . import ai, seed, triage, walk_form
from .pauses import cagemate_note
from .ai.facts import Fact
from .config import settings
from .db import SessionLocal
from .deps import CurrentUser, Db, Lead, Volunteer
from .models import Animal, EmergencyAlert, EvaluationRequest, HealthEvent, HealthEventReport, Question, Report, Rule, RuleSource, StoolPhoto, User, WalkRecord, WoundPhoto
from .scheduling import EFFECTIVE
from .writes import audit, serialize

log = logging.getLogger("uvicorn.error")
router = APIRouter()
MAX_AUDIO_S = 60
OPEN_CASE = ("waiting", "in_care", "at_hospital")  # closed_paused 已結案，新的狀況要另開一筆


# --- 處理 ---
def process(report_id: int) -> None:
    """背景執行。AI 失敗或程式出錯時，原文還在，標成 needs_human。"""
    with SessionLocal() as db:
        report = db.get(Report, report_id)
        if report is None:
            return
        text, hint = report.text, report.animal_hint_id
        names = dict(db.execute(select(Animal.id, Animal.name).order_by(Animal.id)).all())
        db.rollback()  # 等 AI 的時候不佔用資料庫連線
        try:
            facts, dropped = ai.understand(text, names, hint)
        except ai.AiFailed:
            facts, dropped = [], True
        try:
            serialize(db)
            report = db.get(Report, report_id, populate_existing=True)
            if report is None or report.ai_status != "pending" or report.text != text:  # 示範資料被還原了
                return
            Apply(db, report, names).run(facts, dropped)
            db.commit()
        except Exception as e:
            db.rollback()
            log.error("回報 %s 處理失敗：%s", report_id, type(e).__name__)
            db.execute(update(Report).where(Report.id == report_id, Report.ai_status == "pending").values(ai_status="needs_human"))
            db.commit()


def fill_sheets(report_id: int) -> None:
    """背景執行，排在 process() 之後：傷病和規則先處理完，再填放風單。AI 填不出來就留白，志工自己點。"""
    with SessionLocal() as db:
        report = db.get(Report, report_id)
        todo = [r.id for r in walk_form.of_report(db, report_id)] if report else []
        if not todo:
            return
        text = report.text
        names = dict(db.execute(select(Animal.id, Animal.name).order_by(Animal.id)).all())
        for record_id in todo:
            animal_id = db.scalar(select(WalkRecord.animal_id).where(WalkRecord.id == record_id))
            db.rollback()  # 等 AI 的時候不佔用資料庫連線
            if animal_id is None:
                return
            try:
                cells, state = ai.fill_sheet(text, names, animal_id), "filled"
            except ai.AiFailed:
                cells, state = {}, "failed"
            try:
                serialize(db)
                report, record = db.get(Report, report_id, populate_existing=True), db.get(WalkRecord, record_id, populate_existing=True)
                if report is None or record is None or report.text != text or report_id not in record.report_ids:  # 示範資料被還原了
                    return
                Apply(db, report, names).sheet(animal_id, cells)
                if cells or record.cells is None:
                    record.draft = walk_form.merge(record.draft or record.cells or {}, cells)
                record.ai_state = state
                db.commit()
            except Exception as e:
                db.rollback()
                log.error("放風單 %s 填寫失敗：%s", record_id, type(e).__name__)
                db.execute(update(WalkRecord).where(WalkRecord.id == record_id, WalkRecord.ai_state == "filling").values(ai_state="failed"))
                db.commit()


def give_up_unfinished(db: Session) -> None:
    """後端重啟時，還沒處理完的回報交給人，不要一直停在處理中。"""
    db.execute(update(WalkRecord).where(WalkRecord.ai_state == "filling").values(ai_state="failed"))
    db.execute(update(Report).where(Report.ai_status == "pending").values(ai_status="needs_human"))
    db.commit()


class Apply:
    def __init__(self, db: Session, report: Report, names: dict[int, str], by: User | None = None) -> None:
        self.db, self.report, self.names = db, report, names
        self.user = by or db.get(User, report.user_id)
        self.results: list[dict] = []
        self.unclear = False
        # 補充急件時，收下回報的當下就接到案件了，見 link_emergency()
        self.linked = db.scalar(
            select(HealthEvent).join(HealthEventReport, HealthEventReport.health_event_id == HealthEvent.id)
            .where(HealthEventReport.report_id == report.id, HealthEvent.status.in_(OPEN_CASE)).limit(1)
        )

    def run(self, facts: list[Fact], dropped: bool) -> None:
        for f in sorted(facts, key=lambda f: f.type != "health"):  # 傷病先處理，也先顯示
            self._one(f)
        self.report.results = self.results
        self.report.ai_status = "needs_human" if dropped or self.unclear else "done"

    def photo(self, f: Fact, because: str | None) -> None:
        """便便和傷口照片：事實由按鈕或分數來，不經過語言模型。because 是「不是志工自己說的」的原因。"""
        self._health(f)
        if because:
            self.results[0] |= {"quote": "", "because": because}
        self.report.results = [*self.report.results, *self.results]

    def sheet(self, animal_id: int, cells: walk_form.Cells) -> None:
        """放風單上的傷病和不融洽的狗，走和說話回報一樣的流程。這次回報已經處理過的不重複。"""
        self.linked = None  # 案件可能就是這次回報開的，新的原句還是要放進去
        said = [r for r in self.report.results if animal_id in r.get("animal_ids", [])]
        for symptom, label, quote in walk_form.symptoms(cells):
            if not self._covered(animal_id, symptom, quote, said):
                self._from_sheet(Fact(animal_id=animal_id, type="health", with_id=None, handler=None, symptom=symptom, basis="seen", quote=quote or label), quote)
        other = cells.get("dogs", {}).get("with_id")
        if other is not None and not any(r["kind"] == "rule" and other in r["animal_ids"] for r in said):
            quote = cells["dogs"]["quotes"].get("conflict")
            self._from_sheet(Fact(animal_id=animal_id, type="conflict", with_id=other, handler=None, symptom=None, basis="seen",
                                  quote=quote or f"和{self.names[other]}不融洽"), quote)
        self.report.results = [*self.report.results, *self.results]

    def _from_sheet(self, f: Fact, quote: str | None) -> None:
        n = len(self.results)
        self._one(f)
        if quote is None:
            self.results[n] |= {"quote": "", "because": "你在放風單上選的"}

    def _covered(self, animal_id: int, symptom: str, quote: str | None, said: list[dict]) -> bool:
        """已經在案件裡，或同一段話已經當成一樣急或更急的傷病處理。"""
        cases = list(self.db.scalars(select(HealthEvent).where(HealthEvent.animal_id == animal_id, HealthEvent.status.in_(OPEN_CASE))))
        if symptom != "unclear" and any(symptom in e.symptoms for e in cases):
            return True
        level = triage.symptoms()[symptom]["level"]
        heard = any(r["kind"] == "health" and r["quote"] and quote and (r["quote"] in quote or quote in r["quote"]) for r in said)
        return heard and any(triage.most_urgent(e.level, level) == e.level for e in cases)

    def _one(self, f: Fact) -> None:
        happened = f.basis in ("seen", "hearsay")
        if f.type == "health" and happened:
            return self._health(f)
        if f.animal_id is None or (f.type in ("needs", "conflict") and f.with_id is None):
            self.unclear = True
            return self._say("unclear", "聽不出是哪一隻狗，沒有改任何規則。", f)
        dog = self.names[f.animal_id]
        if f.type == "handler" and f.handler == "any":
            return self._loosen(f, dog)
        if not happened or f.type in ("ok", "behavior"):
            return self._say("note", f"{dog}：已記錄。", f)
        if f.type == "needs":
            what, status = f"{dog}要{self.names[f.with_id]}陪", "pending"
        elif f.type == "conflict":
            what, status = f"{dog}和{self.names[f.with_id]}不能碰面", "held"
        else:
            what, status = f"{dog}只有資深志工能帶", "held"
        self._rule(f, what, status)

    def _say(self, kind: str, text: str, f: Fact) -> None:
        dogs = [i for i in (f.animal_id, f.with_id) if i is not None]  # 身分卡的時間軸和 App 的頭像用這個
        self.results.append({"kind": kind, "text": text, "quote": f.quote, "animal_ids": dogs})

    # 規則
    def _rule(self, f: Fact, what: str, status: str) -> None:
        old = same_rule(self.db, f.type, f.animal_id, f.with_id)
        rule = old or Rule(type=f.type, animal_id=f.animal_id, with_id=f.with_id, handler=f.handler, status=status, source="report", quote=f.quote)
        if old is None:
            self.db.add(rule)
            self.db.flush()
            audit(self.db, self.user, "rule.create", f"rule:{rule.id}", None, {"status": status, "report_id": self.report.id})
        self.db.execute(
            insert(RuleSource).values(rule_id=rule.id, report_id=self.report.id, quote=f.quote, basis=f.basis).on_conflict_do_nothing()
        )
        if old:
            tail = "原本就有這條，已加上這次的回報。"
        elif status == "held":
            tail = "已先擋下，等帶班者確認。"
        else:
            tail = "帶班者確認後才會生效。"
        self._say("rule", f"{what}。{tail}", f)

    def _loosen(self, f: Fact, dog: str) -> None:
        """放寬不能自動。規則不變，只留下評估需求。"""
        rule = same_rule(self.db, "handler", f.animal_id, None)
        if rule is None or rule.status not in EFFECTIVE:
            return self._say("note", f"{dog}目前沒有限制誰能帶，已記錄。", f)
        self.db.execute(
            insert(EvaluationRequest).values(rule_id=rule.id, report_id=self.report.id, quote=f.quote).on_conflict_do_nothing()
        )
        self._say("evaluation", f"{dog}還是只有資深志工能帶。已記下你的看法，要評估過才能放寬。", f)

    # 傷病
    def _health(self, f: Fact) -> None:
        s = triage.symptoms()[f.symptom]
        level = s["level"]
        if self.linked:  # 補充急件：沒說哪隻就是急件那隻；急件還沒選狗的，用這句話補上
            if f.animal_id is None:
                f = f.model_copy(update={"animal_id": self.linked.animal_id})
            elif self.linked.animal_id is None:
                self.linked = assign_dog(self.db, self.user, self.linked, f.animal_id)
        if f.animal_id is None:
            self.unclear = self.unclear or self.linked is None
            level = triage.most_urgent(level, "yellow")
        event, already = self._case(f.animal_id, [f.symptom], level, s["infectious"], f.quote)
        what = "不舒服" if f.symptom == "unclear" else s["label"]
        if f.animal_id is None and self.linked:
            text = f"{what}。已補進急件，還要選是哪一隻狗。"
        elif f.animal_id is None:
            text = "有狗不舒服，但聽不出是哪一隻。請馬上當面告訴帶班者。"
        elif already:
            text = f"{self.names[f.animal_id]}：{what}。已記下，繼續暫停出門，等獸醫看過。"
        else:
            text = f"{self.names[f.animal_id]}：{what}。已先暫停出門，等獸醫看過。"
        self._say("health", text, f)
        if s["infectious"] and f.animal_id is not None:
            self._cagemates(f.animal_id, f)
        self._alert(event)
        ask = triage.follow_up(f.symptom)
        if ask and f.animal_id is not None and self.user.role == "volunteer":  # 獸醫自己看照片改的，不用再問
            self.db.add(Question(
                kind="triage", asked_to=self.user.id, report_id=self.report.id, health_event_id=event.id, symptom=f.symptom,
                text=f"{self.names[f.animal_id]}{ask['question']}", options=[o["label"] for o in ask["options"]],
            ))

    def _case(self, animal_id: int | None, symptoms: list[str], level: str, infectious: bool, quote: str) -> tuple[HealthEvent, bool]:
        """同一隻狗的未結案案件只有一筆，後續回報併入；級別只會變急。回傳（案件, 之前就暫停了）。"""
        db = self.db
        mine = [] if animal_id is None else list(
            db.scalars(select(HealthEvent).where(HealthEvent.animal_id == animal_id, HealthEvent.released_at.is_(None)).order_by(HealthEvent.id))
        )
        event = self.linked if animal_id is None else next((e for e in mine if e.status in OPEN_CASE), None)
        if event is None:
            event = HealthEvent(animal_id=animal_id, symptoms=symptoms, level=level, infectious=infectious, status="waiting",
                                opened_at=seed.demo_now(), report_quotes=[quote])
            db.add(event)
            db.flush()
            audit(db, self.user, "case.open", f"case:{event.id}", None, case_state(event))
        else:
            worsen(db, self.user, event, symptoms, level, infectious)
            if self.linked is None or event.id != self.linked.id:  # 補充急件的原句收下時就放進去了
                event.report_quotes = [*event.report_quotes, quote]
        db.execute(insert(HealthEventReport).values(health_event_id=event.id, report_id=self.report.id).on_conflict_do_nothing())
        return event, bool(mine)

    def _cagemates(self, animal_id: int, f: Fact) -> None:
        new = pause_cagemates(self.db, self.user, animal_id)
        if new:
            names = "、".join(self.names[i] for i in new)
            self.results.append({"kind": "health", "text": f"{names}也先暫停出門。", "quote": "", "animal_ids": new,
                                 "because": f"和{self.names[animal_id]}同籠，怕傳染"})

    def _alert(self, event: HealthEvent) -> None:
        if raise_alert(self.db, self.user, event, self.report.client_id):
            self.report.emergency = True


def same_rule(db: Session, type_: str, animal_id: int, with_id: int | None) -> Rule | None:
    """還有效或等確認的同一條規則。不能碰面不分先後；要陪有方向。"""
    pairs = {(animal_id, with_id)} | ({(with_id, animal_id)} if type_ == "conflict" else set())
    rows = db.scalars(select(Rule).where(Rule.type == type_, Rule.status.in_((*EFFECTIVE, "pending"))).order_by(Rule.id))
    return next((r for r in rows if (r.animal_id, r.with_id) in pairs), None)


def case_state(e: HealthEvent) -> dict:
    return {"animal_id": e.animal_id, "symptoms": e.symptoms, "level": e.level, "infectious": e.infectious, "status": e.status}


def worsen(db: Session, user: User, e: HealthEvent, symptoms: list[str], level: str, infectious: bool) -> None:
    """回報只能讓案件變急，不能調低。"""
    before = case_state(e)
    e.symptoms = [*e.symptoms, *(s for s in symptoms if s not in e.symptoms)]
    e.level = triage.most_urgent(e.level, level)
    e.infectious = e.infectious or infectious
    if e.level != before["level"]:
        e.manual_order = None  # 變急了，不能留在獸醫之前排的位置
    if case_state(e) != before:
        audit(db, user, "case.update", f"case:{e.id}", before, case_state(e))


def assign_dog(db: Session, user: User, e: HealthEvent, animal_id: int) -> HealthEvent:
    """還不確定是哪隻的案件，補上狗。那隻狗已有未結案的案件時，併進去。"""
    before = case_state(e)
    old = db.scalar(
        select(HealthEvent).where(HealthEvent.animal_id == animal_id, HealthEvent.status.in_(OPEN_CASE)).order_by(HealthEvent.id).limit(1)
    )
    if old is None:
        e.animal_id = animal_id
        audit(db, user, "case.update", f"case:{e.id}", before, case_state(e))
        return e
    worsen(db, user, old, e.symptoms, e.level, e.infectious)
    old.report_quotes = [*old.report_quotes, *e.report_quotes]
    db.execute(update(EmergencyAlert).where(EmergencyAlert.health_event_id == e.id).values(health_event_id=old.id))
    db.execute(update(Question).where(Question.health_event_id == e.id).values(health_event_id=old.id))
    for report_id in db.scalars(select(HealthEventReport.report_id).where(HealthEventReport.health_event_id == e.id)).all():
        db.execute(insert(HealthEventReport).values(health_event_id=old.id, report_id=report_id).on_conflict_do_nothing())
    db.execute(delete(HealthEventReport).where(HealthEventReport.health_event_id == e.id))
    audit(db, user, "case.merge", f"case:{e.id}", before, {"into": old.id})
    db.delete(e)
    db.flush()
    return old


def pause_cagemates(db: Session, user: User, animal_id: int) -> list[int]:
    """疑似傳染時，同籠的狗也開觀察案件。回傳這次新暫停的狗。"""
    me = db.get(Animal, animal_id)
    new = []
    for a in db.scalars(select(Animal).where(Animal.cage == me.cage, Animal.id != me.id).order_by(Animal.id)):
        if db.scalar(select(HealthEvent.id).where(HealthEvent.animal_id == a.id, HealthEvent.released_at.is_(None)).limit(1)):
            continue
        e = HealthEvent(animal_id=a.id, symptoms=[], level="green", infectious=True, status="waiting", opened_at=seed.demo_now(),
                        report_quotes=[cagemate_note(me.name)])
        db.add(e)
        db.flush()
        audit(db, user, "case.open", f"case:{e.id}", None, case_state(e))
        new.append(a.id)
    return new


def raise_alert(db: Session, user: User, event: HealthEvent, client_id: UUID) -> bool:
    """紅、橙建立急件警示。同一個案件還沒人看到之前，不重複建立。"""
    if event.level not in triage.URGENT:
        return False
    waiting = select(EmergencyAlert.id).where(EmergencyAlert.health_event_id == event.id, EmergencyAlert.acked_at.is_(None))
    if db.scalar(waiting.limit(1)) is None:
        db.execute(
            insert(EmergencyAlert)
            .values(client_id=client_id, health_event_id=event.id, user_id=user.id, created_at=seed.demo_now())
            .on_conflict_do_nothing()
        )
    return True


# --- 路徑 ---
@router.post("/transcriptions")
def transcribe(user: Volunteer, db: Db, wav: Annotated[bytes, Body(media_type="audio/wav")]) -> dict[str, str]:
    """錄音只在記憶體裡，轉完就丟，不存檔。不建立回報。"""
    if settings.ai_mode != "mock":
        check_wav(wav)
    dogs = list(db.scalars(select(Animal.name).order_by(Animal.id)))
    people = list(db.scalars(select(User.name).order_by(User.id)))
    db.rollback()
    try:
        return {"text": ai.transcribe(wav, dogs, people)}
    except ai.AiFailed as e:
        raise HTTPException(503, "現在聽不了錄音，請改用打字") from e


def check_wav(data: bytes) -> None:
    try:
        with wave.open(io.BytesIO(data)) as w:
            seconds, ok = w.getnframes() / w.getframerate(), w.getnchannels() == 1 and w.getsampwidth() == 2 and w.getframerate() == 16_000
    except (wave.Error, EOFError, ZeroDivisionError) as e:
        raise HTTPException(422, "錄音檔讀不到，請再錄一次") from e
    if not ok:
        raise HTTPException(422, "錄音格式要是 16 kHz 單聲道 WAV")
    if seconds > MAX_AUDIO_S + 1:
        raise HTTPException(413, f"錄音太長，最多 {MAX_AUDIO_S} 秒")


class ReportIn(BaseModel):
    client_id: UUID
    text: str = Field(max_length=500)
    animal_hint_id: int | None = None
    emergency_id: int | None = None  # 補充哪一筆急件

    @field_validator("text")
    @classmethod
    def not_blank(cls, v: str) -> str:
        if not v.strip():
            raise ValueError("沒有內容")
        return v.strip()


@router.post("/reports", status_code=202)
def send(body: ReportIn, db: Db, user: Volunteer, later: BackgroundTasks) -> dict[str, int]:
    if body.animal_hint_id is not None and db.get(Animal, body.animal_hint_id) is None:
        raise HTTPException(422, "找不到這隻狗")
    new = db.scalar(
        insert(Report)
        .values(client_id=body.client_id, user_id=user.id, animal_hint_id=body.animal_hint_id, text=body.text,
                created_at=seed.demo_now(), ai_status="pending", emergency=False, results=[])
        .on_conflict_do_nothing(index_elements=["client_id"])
        .returning(Report.id)
    )
    if new is not None and body.emergency_id is not None:
        link_emergency(db, user, db.get(Report, new), body.emergency_id)
    elif new is not None:
        walk_form.start(db, db.get(Report, new))
    db.commit()
    if new is not None:
        later.add_task(process, new)
        later.add_task(fill_sheets, new)
        return {"id": new}
    old = db.scalar(select(Report).where(Report.client_id == body.client_id))  # 重送：回原本那筆
    if old is None or old.user_id != user.id:
        raise HTTPException(409, "這筆回報的編號已經用過")
    return {"id": old.id}


def link_emergency(db: Session, user: User, r: Report, alert_id: int) -> None:
    """補充急件：原句馬上放進案件給帶班者看，不等 AI。"""
    serialize(db)
    alert = db.get(EmergencyAlert, alert_id, populate_existing=True)
    e = alert and db.get(HealthEvent, alert.health_event_id, populate_existing=True)
    if e is None or e.status not in OPEN_CASE:
        return  # 案件已經結束，當成一般回報處理
    e.report_quotes = [*e.report_quotes, r.text]
    db.add(HealthEventReport(health_event_id=e.id, report_id=r.id))
    if raise_alert(db, user, e, r.client_id):  # 帶班者已經看過的話，再通知一次有新的說明
        r.emergency = True


class ResultOut(BaseModel):
    kind: Literal["health", "rule", "evaluation", "note", "unclear"]
    text: str
    quote: str
    because: str | None = None  # 不是從原句來的，說明原因
    animal_ids: list[int] = []


class QuestionOut(BaseModel):
    model_config = {"from_attributes": True}
    id: int
    text: str
    options: list[str]


class AlertRef(BaseModel):
    model_config = {"from_attributes": True}
    id: int
    client_id: UUID
    animal_id: int | None


class ReportOut(BaseModel):
    id: int
    text: str
    ai_status: str
    emergency: bool
    alert: AlertRef | None  # App 用這個跳到急件頁，看管理端收到了沒
    results: list[ResultOut]
    question: QuestionOut | None
    disputed: bool
    from_photo: bool  # 便便或傷口照片，沒有「AI 聽錯了」
    sheets: list[walk_form.SheetRef]  # 這句話填進哪幾張放風單


def show(db: Session, r: Report) -> ReportOut:
    q = db.scalar(select(Question).where(Question.report_id == r.id, Question.answer.is_(None)).order_by(Question.id).limit(1))
    # 同一個案件可能已經有別人的通報；還沒收到的優先
    alert = r.emergency and db.execute(
        select(EmergencyAlert.id, EmergencyAlert.client_id, HealthEvent.animal_id)
        .join(HealthEvent, HealthEvent.id == EmergencyAlert.health_event_id)
        .join(HealthEventReport, HealthEventReport.health_event_id == HealthEvent.id)
        .where(HealthEventReport.report_id == r.id).order_by(EmergencyAlert.acked_at.is_not(None), EmergencyAlert.id.desc()).limit(1)
    ).first()
    return ReportOut(id=r.id, text=r.text, ai_status=r.ai_status, emergency=r.emergency, results=r.results,
                     alert=AlertRef.model_validate(alert) if alert else None, disputed=r.disputed,
                     question=q and QuestionOut.model_validate(q),
                     from_photo=any(db.scalar(select(p.id).where(p.report_id == r.id)) is not None for p in (StoolPhoto, WoundPhoto)),
                     sheets=walk_form.refs(db, r.id))


@router.get("/reports/{report_id}")
def get_report(report_id: int, db: Db, user: CurrentUser) -> ReportOut:
    r = db.get(Report, report_id)
    if r is None or (user.role != "lead" and r.user_id != user.id):
        raise HTTPException(404, "找不到這筆回報")
    return show(db, r)


@router.post("/reports/{report_id}/dispute")
def dispute(report_id: int, db: Db, user: Volunteer) -> ReportOut:
    """「AI 聽錯了」。交給人看原句；已經擋下的規則和暫停都不會自動解除。"""
    serialize(db)
    r = db.get(Report, report_id, populate_existing=True)
    if r is None or r.user_id != user.id:
        raise HTTPException(404, "找不到這筆回報")
    if r.ai_status == "pending":
        raise HTTPException(409, "AI 還沒聽完，請等一下")
    if not r.disputed:
        paused = any(x["kind"] == "health" for x in r.results)
        r.disputed, r.ai_status, r.resolved_by = True, "needs_human", None
        db.execute(delete(Question).where(Question.report_id == r.id, Question.answer.is_(None)))  # 聽錯的話不用再追問
        text = "已告訴帶班者和獸醫。狗先繼續暫停，獸醫看過才能出門。" if paused else "已告訴帶班者，會對照你的原句。"
        r.results = [*r.results, {"kind": "note", "text": text, "quote": ""}]
        audit(db, user, "report.dispute", f"report:{r.id}", None, None)
        db.flush()
    out = show(db, r)
    db.commit()
    return out


@router.post("/reports/{report_id}/resolve", status_code=204)
def resolve(report_id: int, db: Db, user: Lead) -> None:
    """帶班者看過 AI 沒聽懂的原句，處理完了。"""
    r = db.get(Report, report_id, with_for_update=True)
    if r is None:
        raise HTTPException(404, "找不到這筆回報")
    if r.ai_status != "needs_human":
        raise HTTPException(409, "這筆回報不需要處理")
    if r.resolved_by is None:
        r.resolved_by = user.id
        audit(db, user, "report.resolve", f"report:{r.id}", None, None)
    db.commit()


def answer_triage(db: Session, user: User, q: Question, choice: str) -> ReportOut:
    """回報後追問的一題。答案只會讓案件變急。由呼叫的人排隊、檢查是不是問他、commit。"""
    r = db.get(Report, q.report_id, populate_existing=True)
    if q.answer is not None:
        return show(db, r)
    option = next((o for o in triage.follow_up(q.symptom)["options"] if o["label"] == choice), None)
    if option is None:
        raise HTTPException(422, "沒有這個選項")
    e = db.get(HealthEvent, q.health_event_id, populate_existing=True)
    if e.status not in OPEN_CASE:
        raise HTTPException(409, "這個案件已經結束，請重新回報")
    q.answer = choice
    table = triage.symptoms()
    if code := option["set_symptom"]:
        worsen(db, user, e, [code], table[code]["level"], table[code]["infectious"])
        if table[code]["infectious"]:
            pause_cagemates(db, user, e.animal_id)
    elif option.get("raise_one_level"):
        worsen(db, user, e, [], triage.one_level_up(table[q.symptom]["level"]), False)
    e.report_quotes = [*e.report_quotes, f"{q.text}{choice}"]
    if raise_alert(db, user, e, r.client_id):
        r.emergency = True
    r.results = [*r.results, {"kind": "health", "text": f"{q.text}{choice}。已加進案件。", "quote": ""}]
    db.flush()
    return show(db, r)
