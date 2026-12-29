"""傷口照片的部位和大小，全部查 mock/wound_form.json；以及案件裡的照片清單。"""
from fastapi import HTTPException
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.orm import Session, defer

from . import seed
from .models import HealthEventReport, User, WoundPhoto


def table() -> dict:
    return seed.load("wound_form")


def row(kind: str, code: str) -> dict:
    found = next((x for x in table()[kind] if x["code"] == code), None)
    if found is None:
        raise HTTPException(422, "沒有這個選項")
    return found


def words(part: str, size: str) -> str:
    return f"{row('parts', part)['label']}，{row('sizes', size)['label']}"


class WoundOut(BaseModel):
    id: int
    at: str
    user_name: str
    part: str  # 直接給中文
    size: str
    clear: bool


def count(db: Session, case_id: int) -> int:
    return db.scalar(select(func.count()).select_from(WoundPhoto).join(HealthEventReport, HealthEventReport.report_id == WoundPhoto.report_id)
                     .where(HealthEventReport.health_event_id == case_id))


def of_case(db: Session, case_id: int) -> list[WoundOut]:
    """這個案件的傷口照片，新的在前，獸醫才看得出有沒有變好。"""
    t, tz = table(), seed.demo_now().tzinfo
    label = {(k, x["code"]): x["label"] for k in ("parts", "sizes") for x in t[k]}
    found = db.execute(
        select(WoundPhoto, User.name).join(User, User.id == WoundPhoto.user_id)
        .join(HealthEventReport, HealthEventReport.report_id == WoundPhoto.report_id)
        .where(HealthEventReport.health_event_id == case_id).options(defer(WoundPhoto.jpeg)).order_by(WoundPhoto.id.desc())
    )
    return [WoundOut(id=p.id, at=p.taken_at.astimezone(tz).isoformat(), user_name=who, part=label["parts", p.part], size=label["sizes", p.size], clear=p.clear)
            for p, who in found]
