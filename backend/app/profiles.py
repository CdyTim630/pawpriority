"""動物名冊的身分卡：基本資料、和其他狗的關係、時間軸。帶班者和獸醫能看。"""
from datetime import date, time
from typing import Literal

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel
from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from . import scheduling as sch
from . import seed, shelter_no, triage
from .deps import CurrentUser, Db, Staff
from .models import Animal, Assignment, HealthEvent, Report, Round, Rule, User
from .outputs import AnimalOut
from .pauses import pause_reasons
from .tasks import NoteOut

router = APIRouter()


class NextWalkOut(BaseModel):
    date: date
    seq: int
    start: time
    user_name: str


class TieOut(BaseModel):
    kind: Literal["avoid", "together", "cage"]
    text: str
    confirmed: bool


class LinkOut(BaseModel):
    animal_id: int
    name: str
    ties: list[TieOut]


class EventOut(BaseModel):
    date: date
    kind: Literal["intake", "walk", "pause", "release", "said"]
    title: str
    detail: str | None


class NumberPart(BaseModel):
    text: str
    means: str


class ProfileOut(BaseModel):
    animal: AnimalOut
    number: list[NumberPart]  # 收容編號拆開來看
    breed: str
    coat: str
    age: int
    birth_year: int
    weight_kg: float
    size: str
    neutered: bool
    intake_date: date
    intake_from: str
    days_here: int
    senior_only: bool
    next_walk: NextWalkOut | None
    links: list[LinkOut]
    timeline: list[EventOut]  # 新的在前


def size_of(kg: float) -> str:
    return "小型" if kg < 10 else "中型" if kg < 25 else "大型"


def next_walk(db: Session, animal_id: int) -> NextWalkOut | None:
    """已發布的班表裡，還沒開始的第一輪。暫停中的狗不算。"""
    s = sch.published(db)
    if s is None or animal_id in sch.paused_ids(db):
        return None
    rows = db.execute(
        select(Round, User.name).join(Assignment, Assignment.round_id == Round.id).join(User, User.id == Assignment.user_id)
        .where(Assignment.schedule_id == s.id, Assignment.animal_id == animal_id).order_by(Round.date, Round.seq)
    )
    now = seed.demo_now()
    return next((NextWalkOut(date=r.date, seq=r.seq, start=r.start, user_name=n) for r, n in rows if not sch.has_started(r, now)), None)


def links(db: Session, me: Animal) -> list[LinkOut]:
    """每隻有關係的狗一筆，要避開的排前面。"""
    dogs = {a.id: a for a in db.scalars(select(Animal).order_by(Animal.id))}
    ties: dict[int, list[TieOut]] = {}
    q = select(Rule).where(Rule.type.in_(("needs", "conflict")), Rule.status.in_((*sch.EFFECTIVE, "pending")))
    for r in db.scalars(q.where(or_(Rule.animal_id == me.id, Rule.with_id == me.id)).order_by(Rule.id)):
        mine = r.animal_id == me.id
        other = dogs[r.with_id if mine else r.animal_id]
        if r.type == "conflict":
            kind, text = "avoid", "不能碰面"
        else:
            kind, text = "together", f"{me.name}要{other.name}陪" if mine else f"{other.name}要{me.name}陪"
        ties.setdefault(other.id, []).append(TieOut(kind=kind, text=text, confirmed=r.status == "active"))
    for a in dogs.values():
        if a.cage == me.cage and a.id != me.id:
            ties.setdefault(a.id, []).append(TieOut(kind="cage", text="同籠", confirmed=True))
    rank = ("avoid", "together", "cage")
    order = sorted(ties, key=lambda i: (min(rank.index(t.kind) for t in ties[i]), i))
    return [LinkOut(animal_id=i, name=dogs[i].name, ties=ties[i]) for i in order]


def timeline(db: Session, me: Animal) -> list[EventOut]:
    now = seed.demo_now()
    label = {code: s["label"] for code, s in triage.symptoms().items()}
    out = [EventOut(date=me.intake_date, kind="intake", title="來到這裡", detail=me.intake_from)]
    if me.last_walk:
        out.append(EventOut(date=me.last_walk, kind="walk", title="最近一次出門", detail=None))
    q = select(Report, User.name).join(User, User.id == Report.user_id).where(Report.results.contains([{"animal_ids": [me.id]}]))
    for r, name in db.execute(q.order_by(Report.id)):
        # 傷病的原句已經在案件裡，不重複列
        quotes = dict.fromkeys(x["quote"] for x in r.results if x["kind"] != "health" and me.id in x.get("animal_ids", []))
        if quotes:
            out.append(EventOut(date=r.created_at.astimezone(now.tzinfo).date(), kind="said", title=f"{name}回報", detail="、".join(f"「{x}」" for x in quotes)))
    for e in db.scalars(select(HealthEvent).where(HealthEvent.animal_id == me.id).order_by(HealthEvent.id)):
        what = "、".join(label[s] for s in e.symptoms) or ("急件，還沒說明" if e.level in triage.URGENT else "同籠觀察")
        quotes = "、".join(f"「{x}」" for x in e.report_quotes) or None
        out.append(EventOut(date=e.opened_at.astimezone(now.tzinfo).date(), kind="pause", title=f"暫停出門：{what}", detail=quotes))
        if e.released_at:
            out.append(EventOut(date=e.released_at.astimezone(now.tzinfo).date(), kind="release", title="獸醫看過，可以出門了", detail=None))
    return [e for _, e in sorted(enumerate(out), key=lambda x: (x[1].date, x[0]), reverse=True)]


class CareOut(BaseModel):
    paused: str | None  # 為什麼暫停
    notes: list[NoteOut]


def care_notes(db: Session, animal_id: int) -> list[NoteOut]:
    """已經生效的規則，寫成帶牠時要注意的事。"""
    name = dict(db.execute(select(Animal.id, Animal.name)).all())
    notes = []
    q = select(Rule).where(Rule.status.in_(sch.EFFECTIVE), or_(Rule.animal_id == animal_id, Rule.with_id == animal_id)).order_by(Rule.id)
    for r in db.scalars(q):
        mine = r.animal_id == animal_id
        if r.type == "handler":
            notes.append(NoteOut(kind="handler", text="只有資深志工能帶，不要換手"))
        elif r.type == "conflict":
            notes.append(NoteOut(kind="avoid", text=f"不能和{name[r.with_id if mine else r.animal_id]}碰面"))
        else:
            notes.append(NoteOut(kind="together", text=f"要等{name[r.with_id]}先走，牠才肯跟上" if mine else f"要先走，讓{name[r.animal_id]}跟上"))
    return notes


@router.get("/animals/{animal_id}/care")
def care(animal_id: int, db: Db, _: CurrentUser) -> CareOut:
    """帶這隻狗出門前要知道的事，只列已經生效的規則。所有人都能看。"""
    if db.get(Animal, animal_id) is None:
        raise HTTPException(404, "找不到這隻狗")
    return CareOut(paused=pause_reasons(db).get(animal_id), notes=care_notes(db, animal_id))


@router.get("/animals/{animal_id}")
def profile(animal_id: int, db: Db, _: Staff) -> ProfileOut:
    a = db.get(Animal, animal_id)
    if a is None:
        raise HTTPException(404, "找不到這隻狗")
    today = seed.demo_now().date()
    senior = select(Rule.id).where(Rule.type == "handler", Rule.animal_id == a.id, Rule.status.in_(sch.EFFECTIVE))
    return ProfileOut(
        animal=AnimalOut.of(a, sch.paused_ids(db), today),
        number=[NumberPart(text=t, means=m) for t, m in shelter_no.parts(a.shelter_no)], breed=a.breed, coat=a.coat, age=today.year - a.birth_year, birth_year=a.birth_year,
        weight_kg=a.weight_kg, size=size_of(a.weight_kg), neutered=a.neutered, intake_date=a.intake_date, intake_from=a.intake_from,
        days_here=(today - a.intake_date).days, senior_only=db.scalar(senior.limit(1)) is not None,
        next_walk=next_walk(db, a.id), links=links(db, a), timeline=timeline(db, a),
    )
