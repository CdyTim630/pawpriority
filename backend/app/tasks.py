"""志工端：我的任務和班表、今天的放風單。只看得到已發布的班表。"""
from datetime import date, datetime, time
from typing import Literal

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import scheduling as sch
from . import seed
from .deps import Db, Volunteer
from .models import Animal, Schedule, Walk, WalkRecord
from .outputs import AnimalOut
from .schedules import cleared_rounds
from .writes import audit, serialize

router = APIRouter()

# 牽涉到狗或帶的人的違規，卡片立刻擋下，不等重新發布
HEALTH = {"paused", "companion_paused"}
STOP = HEALTH | {"no_companion", "conflict", "needs_senior", "twice_a_day", "same_dog_twice"}

WalkState = Literal["waiting", "out", "back"]
SheetState = Literal["none", "filling", "draft", "confirmed"]


class NoteOut(BaseModel):
    kind: Literal["together", "avoid", "handler"]
    text: str


class TaskOut(BaseModel):
    animal: AnimalOut
    notes: list[NoteOut]
    out_status: Literal["ready", "wait_corridor", "hold", "health_hold"]
    out_text: str
    walk: WalkState
    sheet: SheetState  # 放風單填到哪了


class ShiftOut(BaseModel):
    model_config = {"from_attributes": True}
    user_id: int
    date: date
    start: time
    end: time
    absent: bool


class RoundTimeOut(BaseModel):
    model_config = {"from_attributes": True}
    date: date
    seq: int
    start: time
    end: time


class MyRoundOut(RoundTimeOut):
    round_id: int
    present: bool
    task: TaskOut | None


class MyAssignmentsOut(BaseModel):
    now: datetime
    schedule_id: int | None  # 變了就是班表更新了
    rounds: list[MyRoundOut]  # 我整輪都在的，加上已經排給我的
    shifts: list[ShiftOut]  # 我每天從幾點待到幾點
    scheduled_days: list[date]  # 已發布的班表排到哪幾天；其他天是還沒排，不是沒排到


class SheetRowOut(BaseModel):
    user_name: str
    mine: bool
    task: TaskOut


class SheetRoundOut(RoundTimeOut):
    round_id: int
    rows: list[SheetRowOut]


class SheetOut(BaseModel):
    now: datetime
    schedule_id: int | None
    rounds: list[SheetRoundOut]  # 只有今天
    paused: list[AnimalOut]  # 今天先不要帶的


def walk_state(w: Walk | None) -> WalkState:
    return "waiting" if w is None else "back" if w.back_at else "out"


def sheet_state(r: WalkRecord | None) -> SheetState:
    if r is None:
        return "none"
    if r.ai_state == "filling":
        return "filling"
    return "draft" if r.draft is not None else "confirmed" if r.confirmed_at else "none"


def cards(db: Session, p: sch.Problem, s: Schedule | None, plan: sch.Plan) -> dict[tuple[int, int], TaskOut]:
    """（輪次, 狗）→ 任務卡片：能不能出門、要注意什麼、走到哪了。都用當下的規則和傷病算。"""
    cleared = cleared_rounds(db, s) if s else set()
    walks = {(w.round_id, w.animal_id): walk_state(w) for w in db.scalars(select(Walk))}
    sheets = {(r.round_id, r.animal_id): sheet_state(r) for r in db.scalars(select(WalkRecord).where(WalkRecord.round_id.is_not(None)))}
    locked, p.locked = p.locked, {}  # 進行中的輪次也要檢查：帶到一半發現傷病，卡片一樣要擋
    stop: dict[tuple[int, int | None], set[str]] = {}
    for v in sch.violations(p, plan):
        if v.code in STOP:
            stop.setdefault((v.round_id, v.animal_id), set()).add(v.code)
    p.locked = locked
    waits = [c for c in sch.corridor_waits(p, plan) if c.round_id not in cleared]
    handler_of = {(t, a): u for t, u, a in plan}
    start = {r.id: r.start for r in p.rounds}

    def name(a: int) -> str:
        return p.animals[a].name

    def notes(t: int, a: int) -> list[NoteOut]:
        res = []
        for r in p.rules:
            if r.type == "needs" and r.animal_id == a and (t, r.with_id) in handler_of:
                who = p.users[handler_of[t, r.with_id]].name
                gone = walks.get((t, r.with_id)) == "out"
                text = f"{name(r.with_id)}已出門，可以跟上（{who}帶）" if gone else f"等{name(r.with_id)}先走（{who}帶）"
                res.append(NoteOut(kind="together", text=text))
            elif r.type == "needs" and r.with_id == a and (t, r.animal_id) in handler_of:
                who = p.users[handler_of[t, r.animal_id]].name
                res.append(NoteOut(kind="together", text=f"先走，讓{name(r.animal_id)}跟上（{who}帶）"))
            elif r.type == "conflict" and a in (r.animal_id, r.with_id):
                other = r.with_id if a == r.animal_id else r.animal_id
                res.append(NoteOut(kind="avoid", text=f"不能和{name(other)}碰面"))
            elif r.type == "handler" and r.animal_id == a:
                res.append(NoteOut(kind="handler", text="只有資深志工能帶，不要換手"))
        return res

    def card(t: int, a: int) -> TaskOut:
        codes, walk = stop.get((t, a), set()), walks.get((t, a), "waiting")
        waiting = [c for c in waits if c.next_round_id == t and c.second == a]
        if codes:
            status = "health_hold" if codes & HEALTH else "hold"
            text = {"waiting": "先不要帶出門，等帶班者通知", "out": "先帶回籠，等帶班者通知", "back": "已回籠，先不要再帶出門"}[walk]
        elif walk != "waiting":
            status, text = "ready", {"out": "出門中", "back": "已回籠"}[walk]
        elif waiting:
            status, text = "wait_corridor", f"先別出籠，等{'、'.join(name(c.first) for c in waiting)}回籠、走道清空"
        else:
            status, text = "ready", f"{start[t]:%H:%M} 可以出籠"
        return TaskOut(animal=AnimalOut.of(p.animals[a], p.paused), notes=notes(t, a), out_status=status, out_text=text, walk=walk,
                       sheet=sheets.get((t, a), "none"))

    return {(t, a): card(t, a) for t, _, a in plan}


def times(r: sch.Round) -> dict:
    return RoundTimeOut.model_validate(r).model_dump()


@router.get("/me/assignments")
def my_assignments(db: Db, user: Volunteer) -> MyAssignmentsOut:
    p, s = sch.load_problem(db), sch.published(db)
    plan = sch.plan_of(db, s)
    card = cards(db, p, s, plan)
    mine = {t: card[t, a] for t, u, a in plan if u == user.id}
    hours = [x for x in p.shifts if x.user_id == user.id]
    signed = {r.id for r in p.rounds if any(sch.covers(x, r) for x in hours)}
    return MyAssignmentsOut(
        now=seed.demo_now(),
        schedule_id=s.id if s else None,
        rounds=[
            MyRoundOut(**times(r), round_id=r.id, present=user.id in p.present[r.id], task=mine.get(r.id))
            for r in p.rounds if r.id in signed or r.id in mine
        ],
        shifts=[ShiftOut.model_validate(x) for x in hours],
        scheduled_days=sorted({r.date for r in p.rounds}) if s else [],
    )


@router.get("/walk-sheet")
def walk_sheet(db: Db, user: Volunteer) -> SheetOut:
    p, s = sch.load_problem(db), sch.published(db)
    plan = sch.plan_of(db, s)
    card = cards(db, p, s, plan)
    return SheetOut(
        now=seed.demo_now(),
        schedule_id=s.id if s else None,
        rounds=[
            SheetRoundOut(
                **times(r), round_id=r.id,
                rows=[SheetRowOut(user_name=p.users[u].name, mine=u == user.id, task=card[t, a]) for t, u, a in plan if t == r.id],
            )
            for r in p.rounds if r.date == p.today
        ],
        paused=[AnimalOut.of(p.animals[a], p.paused) for a in sorted(p.paused)],
    )


class WalkIn(BaseModel):
    animal_id: int  # 畫面上看到的狗。班表剛換過時會對不上，要擋下來
    state: WalkState


@router.put("/me/walks/{round_id}", status_code=204)
def set_walk(round_id: int, body: WalkIn, db: Db, user: Volunteer) -> None:
    """在放風單上打勾。往回改就是按錯了。有狗出門的輪次算已開始，重排不會再動它。"""
    serialize(db)
    p, s = sch.load_problem(db), sch.published(db)
    plan = sch.plan_of(db, s)
    a = body.animal_id
    if (round_id, user.id, a) not in plan:
        raise HTTPException(409, "班表換過了，請看新的任務")
    r = next(r for r in p.rounds if r.id == round_id)
    if r.date != p.today:
        raise HTTPException(409, "這不是今天的班")
    dog, w = db.get(Animal, a, populate_existing=True), db.get(Walk, (round_id, a), populate_existing=True)
    before = walk_state(w)
    if body.state == before:
        return  # 重按或重送，不用再做
    record = db.scalar(select(WalkRecord).where(WalkRecord.round_id == round_id, WalkRecord.animal_id == a))
    if before == "back" and record and record.confirmed_at:
        raise HTTPException(409, "放風單已經送出，不能改回還在外面。記錯了請告訴帶班者")
    if {before, body.state} == {"waiting", "back"}:
        raise HTTPException(409, "要先按出門，才能按回籠")
    if body.state == "out":
        if other := db.scalar(select(Walk).where(Walk.user_id == user.id, Walk.back_at.is_(None))):
            raise HTTPException(409, f"先帶{p.animals[other.animal_id].name}回籠，再帶下一隻")
        if w is None:
            card = cards(db, p, s, plan)[round_id, a]
            if user.id not in p.present[round_id]:
                raise HTTPException(409, "這一輪不在你的時段裡")
            if card.out_status != "ready":
                raise HTTPException(409, card.out_text)
            db.add(Walk(round_id=round_id, animal_id=a, user_id=user.id, out_at=seed.demo_now(), last_walk_before=dog.last_walk))
        else:
            w.back_at, dog.last_walk = None, w.last_walk_before
    elif body.state == "back":
        w.back_at, dog.last_walk = seed.demo_now(), r.date  # 等待天數從這裡重新算
    else:
        db.delete(w)
        if record:
            db.delete(record)  # 沒有出門就沒有放風單；說過的話還在回報裡
    audit(db, user, "walk", f"round:{round_id}:animal:{a}", {"state": before}, {"state": body.state})
    db.commit()
