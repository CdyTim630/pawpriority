"""志工端：我的任務。只看得到已發布的班表。"""
from datetime import date, datetime, time
from typing import Literal

from fastapi import APIRouter
from pydantic import BaseModel
from sqlalchemy import select

from . import scheduling as sch
from . import seed
from .deps import Db, Volunteer
from .outputs import AnimalOut
from .schedules import cleared_rounds

router = APIRouter()

# 牽涉到狗或帶的人的違規，卡片立刻擋下，不等重新發布
HEALTH = {"paused", "companion_paused"}
STOP = HEALTH | {"no_companion", "conflict", "needs_senior", "twice_a_day", "same_dog_twice"}


class NoteOut(BaseModel):
    kind: Literal["together", "avoid", "handler"]
    text: str


class TaskOut(BaseModel):
    animal: AnimalOut
    notes: list[NoteOut]
    out_status: Literal["ready", "wait_corridor", "hold", "health_hold"]
    out_text: str


class ShiftOut(BaseModel):
    model_config = {"from_attributes": True}
    user_id: int
    date: date
    start: time
    end: time
    absent: bool


class MyRoundOut(BaseModel):
    round_id: int
    date: date
    seq: int
    start: time
    end: time
    present: bool
    task: TaskOut | None


class MyAssignmentsOut(BaseModel):
    now: datetime
    schedule_id: int | None  # 變了就是班表更新了
    rounds: list[MyRoundOut]  # 我整輪都在的，加上已經排給我的
    shifts: list[ShiftOut]  # 我每天從幾點待到幾點


@router.get("/me/assignments")
def my_assignments(db: Db, user: Volunteer) -> MyAssignmentsOut:
    p, s = sch.load_problem(db), sch.published(db)
    plan = sch.plan_of(db, s)
    cleared = cleared_rounds(db, s) if s else set()
    p.locked = {}  # 進行中的輪次也要檢查：帶到一半發現傷病，卡片一樣要擋
    stop: dict[tuple[int, int | None], set[str]] = {}
    for v in sch.violations(p, plan):
        if v.code in STOP:
            stop.setdefault((v.round_id, v.animal_id), set()).add(v.code)
    waits = [c for c in sch.corridor_waits(p, plan) if c.round_id not in cleared]
    handler_of = {(t, a): u for t, u, a in plan}
    mine = {t: a for t, u, a in plan if u == user.id}
    hours = [x for x in p.shifts if x.user_id == user.id]
    signed = {r.id for r in p.rounds if any(sch.covers(x, r) for x in hours)}

    def name(a: int) -> str:
        return p.animals[a].name

    def notes(t: int, a: int) -> list[NoteOut]:
        res = []
        for r in p.rules:
            if r.type == "needs" and r.animal_id == a and (t, r.with_id) in handler_of:
                who = p.users[handler_of[t, r.with_id]].name
                res.append(NoteOut(kind="together", text=f"等{name(r.with_id)}先走（{who}帶）"))
            elif r.type == "needs" and r.with_id == a and (t, r.animal_id) in handler_of:
                who = p.users[handler_of[t, r.animal_id]].name
                res.append(NoteOut(kind="together", text=f"先走，讓{name(r.animal_id)}跟上（{who}帶）"))
            elif r.type == "conflict" and a in (r.animal_id, r.with_id):
                other = r.with_id if a == r.animal_id else r.animal_id
                res.append(NoteOut(kind="avoid", text=f"不能和{name(other)}碰面"))
            elif r.type == "handler" and r.animal_id == a:
                res.append(NoteOut(kind="handler", text="只有資深志工能帶，不要換手"))
        return res

    def task(r: sch.Round) -> TaskOut | None:
        if (a := mine.get(r.id)) is None:
            return None
        codes = stop.get((r.id, a), set())
        waiting = [c for c in waits if c.next_round_id == r.id and c.second == a]
        if codes:
            status, text = ("health_hold" if codes & HEALTH else "hold"), "先不要帶出門，等帶班者通知"
        elif waiting:
            status, text = "wait_corridor", f"先別出籠，等{'、'.join(name(c.first) for c in waiting)}回籠、走道清空"
        else:
            status, text = "ready", f"{r.start:%H:%M} 可以出籠"
        return TaskOut(animal=AnimalOut.of(p.animals[a], p.paused), notes=notes(r.id, a), out_status=status, out_text=text)

    return MyAssignmentsOut(
        now=seed.demo_now(),
        schedule_id=s.id if s else None,
        rounds=[
            MyRoundOut(
                round_id=r.id, date=r.date, seq=r.seq, start=r.start, end=r.end, present=user.id in p.present[r.id], task=task(r)
            )
            for r in p.rounds if r.id in signed or r.id in mine
        ],
        shifts=[ShiftOut.model_validate(x) for x in hours],
    )
