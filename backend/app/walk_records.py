"""放風單：AI 先填、志工確認。志工送出才算數，簽名是帶的那個人。

AI 填的時候就把傷病先擋下（reports.fill_sheets）；志工改的在送出時走同一套。把傷病改掉不會解除暫停，要獸醫看過。
"""
from datetime import date, datetime
from typing import Literal
from uuid import uuid4

from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import seed, walk_form, walk_print
from .deps import CurrentUser, Db, Volunteer
from .models import Animal, Report, Round, User, Walk, WalkRecord
from .outputs import AnimalOut
from .pauses import pause_reasons
from .profiles import care_notes
from .reports import Apply
from .scheduling import paused_ids
from .tasks import RoundTimeOut, SheetState, sheet_state
from .walk_form import Cells
from .writes import audit, serialize

router = APIRouter()


class OptionOut(BaseModel):
    code: str
    label: str
    usual: bool = False
    with_dog: bool = False
    symptom: str | None = None  # 選了會先暫停出門，等獸醫看


class LastOut(BaseModel):
    date: date
    text: str


class FieldOut(BaseModel):
    code: str
    label: str
    section: str
    multi: bool
    options: list[OptionOut]
    codes: list[str]  # 空的是沒說到
    with_id: int | None
    text: str
    quotes: list[str]  # AI 根據哪幾句填的；空的是志工自己點的
    last: LastOut | None  # 上一次有記到這一欄的
    mark: Literal["health", "changed"] | None  # 要標出來的：傷病一律標，其他只標和上次不同的


class RecordOut(BaseModel):
    now: datetime
    animal: AnimalOut
    coat: str
    round: RoundTimeOut
    user_name: str
    out_at: datetime
    back_at: datetime | None
    care: list[str]  # 個性與注意事項，照現有的規則和名冊
    paused: str | None
    state: SheetState
    ai_failed: bool
    first: bool  # 這隻狗的第一張，沒有上次可以比
    said: list[str]
    fields: list[FieldOut]
    note: str
    confirmed_at: datetime | None


class SentOut(BaseModel):
    report_id: int | None  # 志工自己點的有傷病或不融洽：處理結果和追問在這筆回報


def find(db: Session, user_id: int, round_id: int, animal_id: int) -> tuple[Walk, WalkRecord | None]:
    walk = db.get(Walk, (round_id, animal_id), populate_existing=True)
    if walk is None or walk.user_id != user_id:
        raise HTTPException(404, "先按出門，才有這張放風單")
    q = select(WalkRecord).where(WalkRecord.round_id == round_id, WalkRecord.animal_id == animal_id)
    return walk, db.scalar(q.execution_options(populate_existing=True))


def current(r: WalkRecord | None) -> Cells:
    return {} if r is None else r.draft if r.draft is not None else r.cells or {}


def before(db: Session, animal_id: int, me: WalkRecord | None) -> list[WalkRecord]:
    """這隻狗之前送出的放風單，新的在前。"""
    q = select(WalkRecord).where(WalkRecord.animal_id == animal_id, WalkRecord.confirmed_at.is_not(None))
    if me is not None:
        q = q.where(WalkRecord.id != me.id)
    return list(db.scalars(q.order_by(WalkRecord.date.desc(), WalkRecord.id.desc()).limit(10)))


def compare(cells: Cells, past: list[WalkRecord], names: dict[int, str]) -> list[FieldOut]:
    out = []
    for f in walk_form.fields():
        code, c = f["code"], cells.get(f["code"])
        old = next((r for r in past if code in r.cells), None)
        chosen = [o for o in f["options"] if c and o["code"] in c["codes"]]
        if any("symptom" in o for o in chosen):
            mark = "health"
        elif c and (not walk_form.same(c, old.cells[code]) if old else not all(o.get("usual") for o in chosen) and any(o.get("usual") for o in f["options"])):
            mark = "changed"
        else:
            mark = None
        out.append(FieldOut(
            code=code, label=f["label"], section=f["section"], multi=f.get("multi", False), options=f["options"],
            codes=c["codes"] if c else [], with_id=c["with_id"] if c else None, text=walk_form.say(code, c, names) if c else "",
            quotes=list(dict.fromkeys(c["quotes"].values())) if c else [], mark=mark,
            last=LastOut(date=old.date, text=walk_form.say(code, old.cells[code], names)) if old else None,
        ))
    return out


@router.get("/walk-records/{round_id}/{animal_id}")
def show(round_id: int, animal_id: int, db: Db, user: Volunteer) -> RecordOut:
    walk, r = find(db, user.id, round_id, animal_id)
    dog = db.get(Animal, animal_id)
    past = before(db, animal_id, r)
    names = dict(db.execute(select(Animal.id, Animal.name)).all())
    texts = dict(db.execute(select(Report.id, Report.text).where(Report.id.in_(r.report_ids if r else []))).all())
    return RecordOut(
        now=seed.demo_now(), animal=AnimalOut.of(dog, paused_ids(db)), coat=dog.coat, round=RoundTimeOut.model_validate(db.get(Round, round_id)),
        user_name=user.name, out_at=walk.out_at, back_at=walk.back_at, care=[*([dog.note] if dog.note else []), *(n.text for n in care_notes(db, animal_id))],
        paused=pause_reasons(db).get(animal_id), state=sheet_state(r), ai_failed=r is not None and r.ai_state == "failed", first=not past,
        said=[texts[i] for i in (r.report_ids if r else []) if i in texts], fields=compare(current(r), past, names),
        note=r.note if r else "", confirmed_at=r.confirmed_at if r else None,
    )


class CellIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    codes: list[str] = Field(min_length=1)
    with_id: int | None = None


class RecordIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    cells: dict[str, CellIn]  # 志工看到的整張；沒有的就是空白
    note: str = Field(default="", max_length=300)


def checked(cells: dict[str, CellIn], animal_id: int, names: dict[int, str]) -> Cells:
    out = {}
    for code, c in cells.items():
        f = walk_form.field(code)
        options = [walk_form.option(code, x) for x in c.codes]
        if f is None or None in options or (len(c.codes) > 1 and not f.get("multi")):
            raise HTTPException(422, "放風單上沒有這個選項")
        if c.with_id is not None and (c.with_id not in names or c.with_id == animal_id or not any(o.get("with_dog") for o in options)):
            raise HTTPException(422, "找不到這隻狗")
        out[code] = walk_form.cell(walk_form.tidy(code, c.codes), c.with_id)
    return out


@router.put("/walk-records/{round_id}/{animal_id}")
def confirm(round_id: int, animal_id: int, body: RecordIn, db: Db, user: Volunteer) -> SentOut:
    """志工按「沒問題」。之後還可以再改，每一版都留在 audit_log。"""
    serialize(db)
    walk, r = find(db, user.id, round_id, animal_id)
    names = dict(db.execute(select(Animal.id, Animal.name)).all())
    if walk.back_at is None:
        raise HTTPException(409, f"先按「{names[animal_id]}回籠了」，再送出放風單")
    if r is not None and r.ai_state == "filling":
        raise HTTPException(409, "AI 還在填，請等一下")
    old, cells = current(r), checked(body.cells, animal_id, names)
    mine: Cells = {}  # 志工這次自己點的。AI 填的在填的時候就處理過了
    for code, c in cells.items():
        was = old.get(code, walk_form.cell([]))
        c["quotes"] = {k: q for k, q in was["quotes"].items() if k in c["codes"]}
        new = [k for k in c["codes"] if k not in was["codes"]]
        if new or c["with_id"] not in (None, was["with_id"]):
            mine[code] = walk_form.cell(new or c["codes"], c["with_id"])
    if r is None:
        r = WalkRecord(round_id=round_id, animal_id=animal_id, user_id=user.id, date=db.get(Round, round_id).date, report_ids=[], ai_state="none")
        db.add(r)
    saved = {"cells": r.cells, "note": r.note} if r.confirmed_at else None
    r.cells, r.draft, r.note, r.confirmed_at = cells, None, body.note.strip(), seed.demo_now()
    r.out_at, r.back_at = walk.out_at, walk.back_at
    db.flush()
    report_id = act_on(db, user, animal_id, mine, names)
    audit(db, user, "walk.confirm", f"walk_record:{r.id}", saved, {"cells": cells, "note": r.note})
    db.commit()
    return SentOut(report_id=report_id)


def act_on(db: Session, user: User, animal_id: int, mine: Cells, names: dict[int, str]) -> int | None:
    """志工自己點的傷病、不融洽，當成他回報的一句話處理。"""
    what = [label for _, label, _ in walk_form.symptoms(mine)]
    if other := mine.get("dogs", {}).get("with_id"):
        what.append(f"和{names[other]}不融洽")
    if not what:
        return None
    report = Report(client_id=uuid4(), user_id=user.id, animal_hint_id=animal_id, text=f"{names[animal_id]}的放風單：{'、'.join(what)}",
                    created_at=seed.demo_now(), ai_status="done", emergency=False, results=[])
    db.add(report)
    db.flush()
    Apply(db, report, names).sheet(animal_id, mine)
    if not report.results:  # 都已經在案件裡了
        db.delete(report)
        return None
    return report.id


@router.get("/walk-sheet/print")
def print_sheet(db: Db, _: CurrentUser) -> Response:
    """今天的放風單，A4 直式。先印起來，沒網路或手機沒電時用手寫；已經送出的會填好。"""
    return Response(walk_print.page(db), media_type="text/html; charset=utf-8", headers={"Cache-Control": "no-store"})
