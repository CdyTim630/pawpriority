"""規則怎麼說給人聽，附上是誰說的、原句是什麼。"""
from typing import Literal

from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from .models import Animal, Report, Rule, RuleSource, User

Status = Literal["held", "pending", "active", "rejected", "lifted"]


class SourceOut(BaseModel):
    user_name: str
    quote: str
    hearsay: bool


class RuleOut(BaseModel):
    id: int
    type: Literal["needs", "conflict", "handler"]
    animal_id: int
    with_id: int | None
    status: Status
    source: str
    text: str
    sources: list[SourceOut]


def say(r: Rule, dog: dict[int, str]) -> str:
    return {
        "needs": lambda: f"{dog[r.animal_id]}要{dog[r.with_id]}陪",
        "conflict": lambda: f"{dog[r.animal_id]}和{dog[r.with_id]}不能碰面",
        "handler": lambda: f"{dog[r.animal_id]}只有資深志工能帶",
    }[r.type]()


def show(db: Session, rules: list[Rule]) -> list[RuleOut]:
    dog = dict(db.execute(select(Animal.id, Animal.name)).all())
    said: dict[int, list[SourceOut]] = {r.id: [] for r in rules}
    q = select(RuleSource, User.name).join(Report, Report.id == RuleSource.report_id).join(User, User.id == Report.user_id)
    for s, name in db.execute(q.where(RuleSource.rule_id.in_(said)).order_by(RuleSource.report_id)):
        said[s.rule_id].append(SourceOut(user_name=name, quote=s.quote, hearsay=s.basis == "hearsay"))
    for r in rules:
        if r.quote and not said[r.id]:  # mock/rules.json 匯入的規則沒有回報紀錄
            said[r.id].append(SourceOut(user_name="先前的紀錄", quote=r.quote, hearsay=False))
    return [
        RuleOut(id=r.id, type=r.type, animal_id=r.animal_id, with_id=r.with_id, status=r.status, source=r.source, text=say(r, dog), sources=said[r.id])
        for r in rules
    ]
