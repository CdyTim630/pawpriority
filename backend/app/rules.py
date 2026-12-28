"""管理端待確認：AI 聽到的規則、評估需求、沒聽懂的回報。只有帶班者能用。

這裡不提供放寬（lifted）。放寬要資深志工在不同天評估通過兩次，還沒做。
"""
from typing import Annotated, Literal

from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .deps import Db, Lead
from .models import Animal, EvaluationRequest, Question, Report, Rule, User
from .reports import same_rule
from .rule_text import RuleOut, Status, say, show
from .writes import audit, serialize

router = APIRouter()
UNCONFIRMED = ("held", "pending")


class EvaluationOut(BaseModel):
    id: int
    animal_id: int
    text: str
    user_name: str
    quote: str


class UnclearOut(BaseModel):
    report_id: int
    user_name: str
    text: str
    hint_name: str | None
    results: list[str]
    disputed: bool  # 志工說 AI 聽錯了


class InboxOut(BaseModel):
    rules: list[RuleOut]
    evaluations: list[EvaluationOut]
    unclear: list[UnclearOut]


@router.get("/rules")
def list_rules(db: Db, _: Lead, status: Annotated[list[Status] | None, Query()] = None) -> list[RuleOut]:
    q = select(Rule).order_by(Rule.id)
    return show(db, list(db.scalars(q.where(Rule.status.in_(status)) if status else q)))


@router.get("/inbox")
def inbox(db: Db, _: Lead) -> InboxOut:
    # held 已經在影響班表，排最上面
    rules = sorted(db.scalars(select(Rule).where(Rule.status.in_(UNCONFIRMED))), key=lambda r: (r.status != "held", r.source == "system_default", -r.id))
    dog = dict(db.execute(select(Animal.id, Animal.name)).all())
    who = dict(db.execute(select(User.id, User.name)).all())
    asks = db.execute(
        select(EvaluationRequest, Rule, func.coalesce(Report.user_id, Question.asked_to))
        .join(Rule, Rule.id == EvaluationRequest.rule_id)
        .outerjoin(Report, Report.id == EvaluationRequest.report_id).outerjoin(Question, Question.id == EvaluationRequest.question_id)
        .where(Rule.status.in_(("held", "active"))).order_by(EvaluationRequest.id)
    )
    unclear = db.scalars(select(Report).where(Report.ai_status == "needs_human", Report.resolved_by.is_(None)).order_by(Report.id.desc()))
    return InboxOut(
        rules=show(db, rules),
        evaluations=[EvaluationOut(id=e.id, animal_id=r.animal_id, text=say(r, dog), user_name=who[u], quote=e.quote) for e, r, u in asks],
        unclear=[
            UnclearOut(report_id=r.id, user_name=who[r.user_id], text=r.text, hint_name=dog.get(r.animal_hint_id), results=[x["text"] for x in r.results], disputed=r.disputed)
            for r in unclear
        ],
    )


def unconfirmed(db: Session, rule_id: int) -> Rule:
    serialize(db)
    r = db.get(Rule, rule_id, populate_existing=True)
    if r is None:
        raise HTTPException(404, "找不到這條規則")
    if r.status not in UNCONFIRMED:
        raise HTTPException(409, "這條規則已經處理過了，請重新整理")
    return r


def state(r: Rule) -> dict:
    return {k: getattr(r, k) for k in ("type", "animal_id", "with_id", "handler", "status")}


@router.post("/rules/{rule_id}/confirm", status_code=204)
def confirm(rule_id: int, db: Db, user: Lead) -> None:
    r = unconfirmed(db, rule_id)
    before = state(r)
    r.status, r.confirmed_by = "active", user.id
    audit(db, user, "rule.confirm", f"rule:{r.id}", before, state(r))
    db.commit()


def may_loosen(r: Rule) -> None:
    if r.source == "system_default":  # 沒有原句可以對照；拿掉等於放寬
        raise HTTPException(409, "新狗的預設限制要評估過才能放寬，不能直接退回或修改")


@router.post("/rules/{rule_id}/reject", status_code=204)
def reject(rule_id: int, db: Db, user: Lead) -> None:
    """對照原句後，發現是 AI 聽錯。"""
    r = unconfirmed(db, rule_id)
    may_loosen(r)
    before = state(r)
    r.status, r.confirmed_by = "rejected", user.id
    audit(db, user, "rule.reject", f"rule:{r.id}", before, state(r))
    db.commit()


class RuleIn(BaseModel):
    type: Literal["needs", "conflict", "handler"]
    animal_id: int
    with_id: int | None = None


@router.patch("/rules/{rule_id}", status_code=204)
def edit(rule_id: int, body: RuleIn, db: Db, user: Lead) -> None:
    """改成對的內容。狀態不變，改完還是要按確認。"""
    r = unconfirmed(db, rule_id)
    may_loosen(r)
    pair = body.type != "handler"
    if (body.with_id is not None) != pair or body.with_id == body.animal_id:
        raise HTTPException(422, "這種規則要選兩隻不同的狗" if pair else "這種規則只選一隻狗")
    if any(i is not None and db.get(Animal, i) is None for i in (body.animal_id, body.with_id)):
        raise HTTPException(422, "找不到這隻狗")
    other = same_rule(db, body.type, body.animal_id, body.with_id)
    if other is not None and other.id != r.id:
        raise HTTPException(409, "已經有一樣的規則了")
    before = state(r)
    r.type, r.animal_id, r.with_id, r.handler = body.type, body.animal_id, body.with_id, None if pair else "senior"
    audit(db, user, "rule.edit", f"rule:{r.id}", before, state(r))
    db.commit()
