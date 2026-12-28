"""管理端：到場、草稿、發布、清走道。只有帶班者能用。"""
from datetime import date, datetime, time

from fastapi import APIRouter, BackgroundTasks, HTTPException
from pydantic import BaseModel, field_validator, model_validator
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import asking, basis, seed
from . import scheduling as sch
from .deps import Db, Lead
from .models import Assignment, CorridorClear, Round, Rule, Schedule, Shift, User
from .pauses import pause_reasons
from .writes import audit, serialize

router = APIRouter()


def as_dict(s: Schedule, plan: sch.Plan) -> dict:
    return {"id": s.id, "status": s.status, "goal_order": s.basis["goal_order"], "plan": [list(x) for x in plan]}


# --- 動作 ---
def goal_order(db: Session) -> tuple[str, ...]:
    """沿用最近一份班表的優先順序；草稿優先於已發布。"""
    live = db.scalars(select(Schedule).where(Schedule.status.in_(("draft", "published"))).order_by(Schedule.id.desc()).limit(1)).first()
    return tuple(live.basis["goal_order"]) if live else sch.GOALS


def create_draft(db: Session, user: User, order: tuple[str, ...] | None = None) -> Schedule:
    serialize(db)
    order = order or goal_order(db)
    p = sch.load_problem(db)
    previous = sch.plan_of(db, sch.published(db))
    got = sch.solve(p, previous, order)
    if got is None:
        raise HTTPException(503, "時間內排不出班表，請再試一次")
    if bad := sch.violations(p, got.plan):  # 排班程式和檢查程式不一致，是程式錯誤
        raise HTTPException(500, {"message": "排出的班表沒有通過規則檢查", "violations": sch.messages(bad)})
    for old in db.scalars(select(Schedule).where(Schedule.status == "draft")):
        old.status = "superseded"
    db.flush()
    s = Schedule(status="draft", values=got.values, unscheduled=got.unscheduled, basis=basis.snapshot(db, p, got, len(previous), order), created_by=user.id, created_at=seed.demo_now())
    db.add(s)
    db.flush()
    db.add_all(Assignment(schedule_id=s.id, round_id=t, user_id=u, animal_id=a) for t, u, a in got.plan)
    audit(db, user, "schedule.draft", f"schedule:{s.id}", None, as_dict(s, got.plan))
    db.flush()
    return s


def publish(db: Session, user: User, schedule_id: int) -> Schedule:
    serialize(db)
    s = db.get(Schedule, schedule_id, populate_existing=True)
    if s is None:
        raise HTTPException(404, "找不到這份班表")
    if s.status != "draft":
        raise HTTPException(409, "這份班表不是最新的草稿，請重新整理")
    p, plan = sch.load_problem(db), sch.plan_of(db, s)
    if bad := sch.violations(p, plan):
        raise HTTPException(409, {"message": "狀況變了，這份草稿不能發布，請重排", "violations": sch.messages(bad)})
    old = sch.published(db)
    old_plan = sch.plan_of(db, old)
    before = as_dict(old, old_plan) if old else None
    if old:
        old.status = "superseded"
        db.flush()
        # 狗沒有變的輪次，清過的走道不用再按一次
        for c in db.scalars(select(CorridorClear).where(CorridorClear.schedule_id == old.id)):
            if {a for t, _, a in old_plan if t == c.round_id} == {a for t, _, a in plan if t == c.round_id}:
                db.add(CorridorClear(schedule_id=s.id, round_id=c.round_id, cleared_by=c.cleared_by, cleared_at=c.cleared_at))
    s.status, s.published_by, s.published_at = "published", user.id, seed.demo_now()
    audit(db, user, "schedule.publish", f"schedule:{s.id}", before, as_dict(s, plan))
    db.flush()
    return s


# --- 回傳格式 ---
class PersonOut(BaseModel):
    model_config = {"from_attributes": True}
    id: int
    name: str
    senior: bool


class ShiftOut(BaseModel):
    model_config = {"from_attributes": True}
    user_id: int
    date: date
    start: time
    end: time
    absent: bool


class RoundOut(BaseModel):
    id: int
    date: date
    seq: int
    start: time
    end: time
    capacity: int
    locked: bool
    present_ids: list[int]  # 整輪都在的志工，排班只會用這些人


class AssignmentOut(BaseModel):
    round_id: int
    user_id: int
    user_name: str
    animal_id: int
    animal_name: str
    animal_no: str
    change: str | None  # 和已發布的比：added 這輪新排、handler 換人帶
    previous_user_name: str | None


class RemovedOut(BaseModel):
    round_id: int
    animal_id: int
    animal_name: str
    user_name: str


class UnscheduledOut(BaseModel):
    animal_id: int
    animal_name: str
    animal_no: str
    reason: str
    reason_text: str


class CorridorOut(BaseModel):
    round_id: int
    next_round_id: int
    first_name: str
    second_name: str
    cleared: bool


class ScheduleOut(BaseModel):
    id: int
    status: str
    published_at: datetime | None
    values: dict[str, int]
    assignments: list[AssignmentOut]
    removed: list[RemovedOut]
    unscheduled: list[UnscheduledOut]
    changes: list[str]  # 排完之後才發生的事；重排才會算進來
    violations: list[str]  # 用現在的規則和到場狀況檢查；不是空的就要重排
    corridor: list[CorridorOut]


class BoardQuestionOut(BaseModel):
    id: int
    text: str
    options: list[str]
    asked_name: str
    mine: bool  # 資深都不在場時，由帶班者回答
    answer: str | None
    why: str


class BoardDogOut(BaseModel):
    id: int
    name: str
    shelter_no: str
    wait_days: int
    paused: bool


class BoardOut(BaseModel):
    now: datetime
    rounds: list[RoundOut]
    volunteers: list[PersonOut]
    shifts: list[ShiftOut]
    dogs: list[BoardDogOut]  # 等最久的在前
    published: ScheduleOut | None
    draft: ScheduleOut | None
    question: BoardQuestionOut | None  # 跟著最新的班表，最多一題


def cleared_rounds(db: Session, s: Schedule) -> set[int]:
    return set(db.scalars(select(CorridorClear.round_id).where(CorridorClear.schedule_id == s.id)))


def show(db: Session, p: sch.Problem, s: Schedule) -> ScheduleOut:
    plan = sch.plan_of(db, s)
    current = sch.published(db)
    old = {(t, a): u for t, u, a in sch.plan_of(db, current)} if current and s.status == "draft" else None
    new = {(t, a) for t, _, a in plan}
    dog, person = (lambda a: p.animals[a].name), (lambda u: p.users[u].name)

    def line(t: int, u: int, a: int) -> AssignmentOut:
        before = old.get((t, a)) if old is not None else u
        change = "added" if before is None else "handler" if before != u else None
        return AssignmentOut(
            round_id=t, user_id=u, user_name=person(u), animal_id=a, animal_name=dog(a), animal_no=p.animals[a].shelter_no,
            change=change, previous_user_name=person(before) if change == "handler" else None,
        )

    done, why_paused = cleared_rounds(db, s), pause_reasons(db)

    def reason(a: int, why: str) -> str:
        if why == "health_paused":
            return why_paused.get(a, "獸醫已放行，重排後就能排進去")
        if why == "companion_paused":
            return "、".join(f"要陪牠的{dog(r.with_id)}暫停中" for r in p.rules if r.type == "needs" and r.animal_id == a and r.with_id in p.paused) or sch.REASONS[why]
        return sch.REASONS[why]

    return ScheduleOut(
        id=s.id, status=s.status, published_at=s.published_at, values=s.values,
        assignments=[line(*x) for x in plan],
        removed=[
            RemovedOut(round_id=t, animal_id=a, animal_name=dog(a), user_name=person(u))
            for (t, a), u in (old or {}).items() if (t, a) not in new
        ],
        unscheduled=[
            UnscheduledOut(animal_id=int(a), animal_name=dog(int(a)), animal_no=p.animals[int(a)].shelter_no, reason=why, reason_text=reason(int(a), why))
            for a, why in s.unscheduled.items()
        ],
        changes=basis.changes(db, s.basis, p),
        violations=sch.messages(sch.violations(p, plan)),
        corridor=[
            CorridorOut(
                round_id=c.round_id, next_round_id=c.next_round_id, first_name=dog(c.first), second_name=dog(c.second),
                cleared=c.round_id in done,
            )
            for c in sch.corridor_waits(p, plan)
        ],
    )


# --- 路徑 ---
@router.get("/schedules")
def board(db: Db, user: Lead) -> BoardOut:
    p = sch.load_problem(db)
    live = {s.status: s for s in db.scalars(select(Schedule).where(Schedule.status.in_(("draft", "published"))))}
    return BoardOut(
        now=seed.demo_now(),
        rounds=[
            RoundOut(
                id=r.id, date=r.date, seq=r.seq, start=r.start, end=r.end, capacity=r.capacity,
                locked=r.id in p.locked, present_ids=sorted(p.present[r.id]),
            )
            for r in p.rounds
        ],
        volunteers=[PersonOut.model_validate(p.users[i]) for i in sorted(p.users) if p.users[i].role == "volunteer"],
        shifts=[ShiftOut.model_validate(s) for s in p.shifts],
        dogs=sorted(
            (BoardDogOut(id=a.id, name=a.name, shelter_no=a.shelter_no, wait_days=p.wait_days(a.id), paused=a.id in p.paused) for a in p.animals.values()),
            key=lambda d: (-d.wait_days, d.id),
        ),
        **{k: show(db, p, live[k]) if k in live else None for k in ("published", "draft")},
        question=show_question(db, p, user),
    )


def show_question(db: Session, p: sch.Problem, user: User) -> BoardQuestionOut | None:
    q = asking.current(db)
    if q is None:
        return None
    if q.more_dogs:
        gain = f"能多 {q.more_dogs} 隻狗出門"
    else:  # 改善的是沒排到的狗裡等最久的
        left = [int(a) for a in db.get(Schedule, q.schedule_id).unscheduled if int(a) not in p.paused]
        longest = max(map(p.wait_days, left), default=0)
        gain = f"等了 {longest} 天的{'、'.join(p.animals[a].name for a in left if p.wait_days(a) == longest)}就能出門" if left else "班表會更好"
    return BoardQuestionOut(
        id=q.id, text=q.text, options=q.options, asked_name=p.users[q.asked_to].name, mine=q.asked_to == user.id, answer=q.answer,
        why=f"如果{'不用陪' if db.get(Rule, q.rule_id).type == 'needs' else '一般志工也能帶'}，{gain}",
    )


class DraftIn(BaseModel):
    goal_order: tuple[str, ...]

    @field_validator("goal_order")
    @classmethod
    def all_goals_once(cls, v: tuple[str, ...]) -> tuple[str, ...]:
        if sorted(v) != sorted(sch.GOALS):
            raise ValueError("五個目標都要在，只能換先後")
        return v


@router.post("/schedules", status_code=201)
def make_draft(db: Db, user: Lead, later: BackgroundTasks, body: DraftIn | None = None) -> ScheduleOut:
    """不帶內容就沿用目前的優先順序。只產生草稿，不會發布。"""
    s = create_draft(db, user, body and body.goal_order)
    out = show(db, sch.load_problem(db), s)
    db.commit()
    later.add_task(asking.ask, s.id)
    return out


@router.get("/schedules/{schedule_id}")
def get_schedule(schedule_id: int, db: Db, _: Lead) -> ScheduleOut:
    s = db.get(Schedule, schedule_id)
    if s is None:
        raise HTTPException(404, "找不到這份班表")
    return show(db, sch.load_problem(db), s)


@router.get("/schedules/{schedule_id}/basis")
def get_basis(schedule_id: int, db: Db, _: Lead) -> basis.BasisOut:
    s = db.get(Schedule, schedule_id)
    if s is None:
        raise HTTPException(404, "找不到這份班表")
    return basis.BasisOut(id=s.id, status=s.status, changes=basis.changes(db, s.basis), **s.basis)


@router.post("/schedules/{schedule_id}/publish")
def publish_schedule(schedule_id: int, db: Db, user: Lead) -> ScheduleOut:
    s = publish(db, user, schedule_id)
    out = show(db, sch.load_problem(db), s)
    db.commit()
    return out


class ShiftIn(BaseModel):
    start: time
    end: time
    absent: bool = False

    @model_validator(mode="after")
    def in_order(self) -> "ShiftIn":
        if self.start >= self.end:
            raise ValueError("離開的時間要比到的時間晚")
        if self.start.tzinfo or self.end.tzinfo:
            raise ValueError("時間不用帶時區")
        return self


@router.put("/shifts/{user_id}/{day}", status_code=204)
def set_shift(user_id: int, day: date, body: ShiftIn, db: Db, user: Lead) -> None:
    """改某位志工某天從幾點待到幾點，或標記沒來。原本沒排的日子就新增。不會自動重排；已開始的輪次不受影響。"""
    serialize(db)
    who = db.get(User, user_id)
    if who is None or who.role != "volunteer":
        raise HTTPException(404, "找不到這位志工")
    if db.scalar(select(Round.id).where(Round.date == day).limit(1)) is None:
        raise HTTPException(422, "這一天沒有放風")
    s = db.get(Shift, (user_id, day), populate_existing=True)
    before = s and ShiftOut.model_validate(s).model_dump(mode="json")
    if s is None:
        s = Shift(user_id=user_id, date=day)
        db.add(s)
    s.start, s.end, s.absent = body.start, body.end, body.absent
    db.flush()
    after = ShiftOut.model_validate(s).model_dump(mode="json")
    if after != before:
        audit(db, user, "shift.edit", f"shift:{user_id}:{day}", before, after)
    db.commit()


@router.post("/rounds/{round_id}/corridor-clear", status_code=204)
def clear_corridor(round_id: int, db: Db, user: Lead) -> None:
    """round_id 是剛走完的那一輪；按了以後，下一輪相剋的狗才能出籠。"""
    serialize(db)
    s = sch.published(db)
    if s is None or not any(c.round_id == round_id for c in sch.corridor_waits(sch.load_problem(db), sch.plan_of(db, s))):
        raise HTTPException(409, "這一輪不需要清走道")
    if db.get(CorridorClear, (s.id, round_id)) is None:
        db.add(CorridorClear(schedule_id=s.id, round_id=round_id, cleared_by=user.id, cleared_at=seed.demo_now()))
        audit(db, user, "round.corridor_clear", f"round:{round_id}", None, {"schedule_id": s.id})
    db.commit()
