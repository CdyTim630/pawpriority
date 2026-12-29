from collections import Counter
from contextlib import asynccontextmanager

from fastapi import APIRouter, Depends, FastAPI
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import cases, emergencies, profiles, questions, reports, rules, schedules, seed, stool, tasks, walk_records, wound
from .config import settings
from .db import Base, SessionLocal, engine
from .deps import CurrentUser, Db, demo_only
from .limit import LimitRequests
from .models import Animal, User
from .outputs import AnimalOut
from .scheduling import paused_ids
from .writes import serialize


def reset_demo(db: Session, size: seed.Size = "small") -> dict[str, int]:
    """還原 mock data，並發布第一版班表，讓示範一開始就有任務可看。"""
    serialize(db)  # 等正在寫的做完
    counts = seed.reset(db, size)
    lead = db.scalar(select(User).where(User.role == "lead").order_by(User.id).limit(1))
    schedules.publish(db, lead, schedules.create_draft(db, lead).id)
    db.commit()
    return counts


@asynccontextmanager
async def lifespan(_: FastAPI):
    Base.metadata.create_all(engine)
    with SessionLocal() as db:
        if db.scalar(select(Animal.id).limit(1)) is None:
            reset_demo(db)
        stool.give_up_unfinished(db)  # 要在 reports 之前，照片不用帶班者處理
        reports.give_up_unfinished(db)
    yield


app = FastAPI(title="PawPriority", lifespan=lifespan)
app.add_middleware(LimitRequests)
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"http://(localhost|127\.0\.0\.1)(:\d+)?",
    allow_methods=["*"],
    allow_headers=["*"],
)
api = APIRouter(prefix="/api/v1")


class UserOut(BaseModel):
    model_config = {"from_attributes": True}
    id: int
    name: str
    role: str
    senior: bool


class ShelterOut(BaseModel):
    name: str
    lat: float
    lng: float
    duty_phone: str


class HospitalOut(BaseModel):
    id: int
    name: str
    lat: float
    lng: float
    phone: str
    is_24h: bool
    open: str | None
    close: str | None
    closed_weekdays: list[int]


class BootstrapOut(BaseModel):
    demo_mode: bool
    ai_mode: str
    now: str
    user: UserOut
    shelter: ShelterOut
    hospitals: list[HospitalOut]
    animals: list[AnimalOut]


@app.get("/health")
def health(db: Db) -> dict[str, str]:
    db.execute(select(1))
    return {"status": "ok"}


@api.get("/demo/users", dependencies=[Depends(demo_only)])
def demo_users(db: Db) -> list[UserOut]:
    return list(db.scalars(select(User).order_by(User.id)))


@api.post("/demo/reset", dependencies=[Depends(demo_only)])
def demo_reset(db: Db, size: seed.Size = "small") -> dict[str, int]:
    return reset_demo(db, size)


class DemoShelterOut(BaseModel):
    size: seed.Size
    label: str
    dogs: int
    volunteers: int  # 登記的
    per_day: int  # 一天最多幾位到班
    current: bool


@api.get("/demo/shelters", dependencies=[Depends(demo_only)])
def demo_shelters(db: Db) -> list[DemoShelterOut]:
    now = seed.current(db)
    out = []
    for size, label in seed.SIZES.items():
        days = Counter(s["date"] for s in seed.load("shifts", size)["shifts"])
        out.append(DemoShelterOut(
            size=size, label=label, dogs=len(seed.load("animals", size)["animals"]), per_day=max(days.values()), current=size == now,
            volunteers=sum(u["role"] == "volunteer" for u in seed.load("users", size)["users"]),
        ))
    return out


@api.get("/demo/utterances", dependencies=[Depends(demo_only)])
def demo_utterances() -> list[str]:
    """沒有金鑰時，App 用這些句子代替錄音。"""
    said = [*seed.load("walk_utterances")["utterances"], *seed.load("utterances")["utterances"]]
    return list(dict.fromkeys(u["text"] for u in said))


@api.get("/bootstrap")
def bootstrap(db: Db, user: CurrentUser) -> BootstrapOut:
    now = seed.demo_now()
    places = seed.load("hospitals")
    paused = paused_ids(db)
    today = now.date() if user.role != "volunteer" else None
    animals = [AnimalOut.of(a, paused, today) for a in db.scalars(select(Animal).order_by(Animal.id))]
    return BootstrapOut(
        demo_mode=settings.demo_mode, ai_mode=settings.ai_mode, now=now.isoformat(), user=UserOut.model_validate(user),
        shelter=places["shelter"], hospitals=places["hospitals"], animals=animals,
    )


api.include_router(schedules.router)
api.include_router(tasks.router)
api.include_router(walk_records.router)
api.include_router(reports.router)
api.include_router(questions.router)
api.include_router(emergencies.router)
api.include_router(cases.router)
api.include_router(rules.router)
api.include_router(profiles.router)
api.include_router(stool.router)
api.include_router(wound.router)
app.include_router(api)
