"""急件：志工一按就建立，不呼叫 AI。

同一個 client_id 重送只有一筆；原本還沒選狗的，重送時補上狗。
"""
from uuid import UUID, uuid4

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import seed, triage
from .deps import CurrentUser, Db, Lead, Volunteer
from .models import Animal, EmergencyAlert, HealthEvent, User
from .reports import OPEN_CASE, assign_dog, case_state, raise_alert, worsen
from .writes import audit, serialize

router = APIRouter()


class EmergencyIn(BaseModel):
    client_id: UUID
    animal_id: int | None = None
    note: str | None = Field(default=None, max_length=500)


class DogOut(BaseModel):
    model_config = {"from_attributes": True}
    id: int
    shelter_no: str
    name: str
    cage: str


class EmergencyOut(BaseModel):
    id: int
    client_id: UUID
    animal: DogOut | None  # null 是還不確定哪一隻
    user_names: list[str]  # 同一個案件可能有好幾個人通報
    created_at: str
    symptoms: list[str]  # AI 從回報聽到的；空的是還沒說明
    quotes: list[str]
    acked_at: str | None
    acked_by_name: str | None
    withdrawn: bool  # 志工說按錯了
    case_status: str  # 獸醫處理到哪裡
    see_within_min: int | None  # 分級表寫的時間；0 是馬上，null 是排進下次看診
    see_by: str | None  # 最晚幾點要看
    next_visit: str | None  # 獸醫調成綠級後：排進哪天看診


def show(db: Session, alert: EmergencyAlert, same_case: list[EmergencyAlert] | None = None) -> EmergencyOut:
    e = db.get(HealthEvent, alert.health_event_id)
    label = {code: s["label"] for code, s in triage.symptoms().items()}
    tz = seed.demo_now().tzinfo
    names = dict.fromkeys(db.get(User, a.user_id).name for a in same_case or [alert])
    return EmergencyOut(
        id=alert.id, client_id=alert.client_id, animal=e.animal_id and DogOut.model_validate(db.get(Animal, e.animal_id)),
        user_names=list(names), created_at=alert.created_at.astimezone(tz).isoformat(), symptoms=[label[s] for s in e.symptoms],
        quotes=e.report_quotes, acked_at=alert.acked_at and alert.acked_at.astimezone(tz).isoformat(),
        acked_by_name=alert.acked_by and db.get(User, alert.acked_by).name, withdrawn=e.status == "withdrawn", case_status=e.status,
        see_within_min=triage.see_within(e.level), see_by=triage.see_by(e.level, e.opened_at),
        next_visit=triage.next_visit(e.level),
    )


@router.post("/emergencies", status_code=201)
def raise_emergency(body: EmergencyIn, db: Db, user: Volunteer) -> EmergencyOut:
    serialize(db)
    # 狗的編號不對也要收下，當作還不確定哪一隻；急件不能因為這樣送不出去
    dog = db.get(Animal, body.animal_id) if body.animal_id is not None else None
    alert = db.scalar(select(EmergencyAlert).where(EmergencyAlert.client_id == body.client_id))
    if alert is None:
        event = open_case(db, user, dog, body.note)
        alert = EmergencyAlert(client_id=body.client_id, health_event_id=event.id, user_id=user.id, created_at=seed.demo_now())
        db.add(alert)
        db.flush()
    elif alert.user_id != user.id:
        raise HTTPException(409, "這筆急件的編號已經用過")
    elif dog:
        event = db.get(HealthEvent, alert.health_event_id, populate_existing=True)
        if event.animal_id is None and event.status in OPEN_CASE:
            event = assign_dog(db, user, event, dog.id)
            raise_alert(db, user, event, uuid4())  # 帶班者先前已經按過「我知道了」的話，要再通知是哪一隻
            db.refresh(alert)
    out = show(db, alert)
    db.commit()
    return out


def open_case(db: Session, user: User, dog: Animal | None, note: str | None) -> HealthEvent:
    """按急件但還沒說症狀，先當 red。這隻狗已有未結案的案件就併進去。"""
    quotes = [note.strip()] if note and note.strip() else []
    event = dog and db.scalar(
        select(HealthEvent).where(HealthEvent.animal_id == dog.id, HealthEvent.status.in_(OPEN_CASE)).order_by(HealthEvent.id).limit(1)
    )
    if event:
        worsen(db, user, event, [], "red", False)
        event.report_quotes = [*event.report_quotes, *quotes]
        return event
    event = HealthEvent(animal_id=dog and dog.id, symptoms=[], level="red", infectious=False, status="waiting",
                        opened_at=seed.demo_now(), report_quotes=quotes)
    db.add(event)
    db.flush()
    audit(db, user, "case.open", f"case:{event.id}", None, case_state(event))
    return event


@router.get("/emergencies")
def list_emergencies(db: Db, _: Lead, acked: bool = False) -> list[EmergencyOut]:
    """一個案件一列。"""
    seen = EmergencyAlert.acked_at.is_not(None) if acked else EmergencyAlert.acked_at.is_(None)
    cases: dict[int, list[EmergencyAlert]] = {}
    for a in db.scalars(select(EmergencyAlert).where(seen).order_by(EmergencyAlert.id)):
        cases.setdefault(a.health_event_id, []).append(a)
    return [show(db, alerts[0], alerts) for alerts in cases.values()]


@router.get("/emergencies/{alert_id}")
def get_emergency(alert_id: int, db: Db, _: CurrentUser) -> EmergencyOut:
    alert = db.get(EmergencyAlert, alert_id)
    if alert is None:
        raise HTTPException(404, "找不到這筆急件")
    return show(db, alert)


@router.post("/emergencies/{alert_id}/withdraw")
def withdraw(alert_id: int, db: Db, user: Volunteer) -> EmergencyOut:
    """「按錯了」。已經選了狗或補充過狀況就不能收回：那隻狗已經暫停，只有獸醫能解除。"""
    serialize(db)
    alert = db.get(EmergencyAlert, alert_id, populate_existing=True)
    if alert is None:
        raise HTTPException(404, "找不到這筆急件")
    if alert.user_id != user.id:
        raise HTTPException(403, "只有按的人可以收回")
    e = db.get(HealthEvent, alert.health_event_id, populate_existing=True)
    if e.status != "withdrawn":
        if e.status != "waiting" or e.animal_id is not None or e.symptoms or e.report_quotes:
            raise HTTPException(409, "已經選了狗或說明過狀況，要請獸醫看過")
        before = case_state(e)
        e.status = "withdrawn"
        alert.acked_at = alert.acked_by = None  # 帶班者可能已經去找人了，要再讓他看到是按錯
        audit(db, user, "emergency.withdraw", f"case:{e.id}", before, case_state(e))
        db.flush()
    out = show(db, alert)
    db.commit()
    return out


@router.post("/emergencies/{alert_id}/ack")
def ack(alert_id: int, db: Db, user: Lead) -> EmergencyOut:
    """「我知道了」。同一個案件的通報一起算收到。"""
    serialize(db)
    alert = db.get(EmergencyAlert, alert_id, populate_existing=True)
    if alert is None:
        raise HTTPException(404, "找不到這筆急件")
    waiting = select(EmergencyAlert).where(EmergencyAlert.health_event_id == alert.health_event_id, EmergencyAlert.acked_at.is_(None))
    for a in db.scalars(waiting):
        a.acked_at, a.acked_by = seed.demo_now(), user.id
        audit(db, user, "emergency.ack", f"emergency:{a.id}", None, {"case_id": a.health_event_id})
    db.flush()
    out = show(db, alert)
    db.commit()
    return out
