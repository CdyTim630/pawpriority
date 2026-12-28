"""提問：一次一題，用按鈕回答。

回報後的追問（triage）排在前面，答案只會讓案件變急。規則的題目（rule）答案不改規則，最多留下一筆評估需求。
"""
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from . import asking
from .deps import Db, Volunteer, only
from .models import EvaluationRequest, HealthEvent, Question, Rule, User
from .reports import OPEN_CASE, ReportOut, answer_triage
from .writes import serialize

router = APIRouter()
Answerer = Annotated[User, Depends(only("volunteer", "lead"))]


class MyQuestionOut(BaseModel):
    id: int
    text: str
    options: list[str]
    note: str | None  # 這條規則原本怎麼來的
    animal_ids: list[int]


class ThanksOut(BaseModel):
    message: str


class AnswerIn(BaseModel):
    answer: str


def origin(r: Rule) -> str | None:
    if r.quote:
        return f"原本的紀錄：「{r.quote}」"
    return "剛入所時先從嚴，還沒有人評估過" if r.source == "system_default" else None


def show(db: Session, q: Question) -> MyQuestionOut:
    if q.kind == "triage":
        note, dogs = None, [db.get(HealthEvent, q.health_event_id).animal_id]
    else:
        r = db.get(Rule, q.rule_id)
        note, dogs = origin(r), [r.animal_id, r.with_id]
    return MyQuestionOut(id=q.id, text=q.text, options=q.options, note=note, animal_ids=[i for i in dogs if i is not None])


@router.get("/me/question")
def my_question(db: Db, user: Volunteer) -> MyQuestionOut | None:
    """傷病的追問優先；都答完了才問規則。"""
    q = db.scalar(
        select(Question).join(HealthEvent, HealthEvent.id == Question.health_event_id)
        .where(Question.kind == "triage", Question.asked_to == user.id, Question.answer.is_(None), HealthEvent.status.in_(OPEN_CASE))
        .order_by(Question.id).limit(1)
    )
    if q is None:
        q = asking.current(db)
        if q is None or q.asked_to != user.id or q.answer is not None:
            return None
    return show(db, q)


@router.post("/questions/{question_id}/answer")
def answer(question_id: int, body: AnswerIn, db: Db, user: Answerer) -> ReportOut | ThanksOut:
    serialize(db)
    q = db.get(Question, question_id, populate_existing=True)
    if q is None or q.asked_to != user.id:
        raise HTTPException(404, "找不到這一題")
    if q.answer is not None and q.answer != body.answer:
        raise HTTPException(409, "這一題已經回答過了")
    out = answer_triage(db, user, q, body.answer) if q.kind == "triage" else answer_rule(db, q, body.answer)
    db.commit()
    return out


def answer_rule(db: Session, q: Question, choice: str) -> ThanksOut:
    """放寬不能自動。規則不變，只留下評估需求。"""
    if choice not in q.options:
        raise HTTPException(422, "沒有這個選項")
    loosen = choice.startswith(asking.LOOSEN)
    if q.answer is None:
        now = asking.current(db)
        if now is None or now.id != q.id:
            raise HTTPException(409, "狀況已經變了，這一題不用回答了")
        q.answer = choice
        if loosen:
            db.execute(insert(EvaluationRequest).values(rule_id=q.rule_id, question_id=q.id, quote=choice).on_conflict_do_nothing())
    if loosen:
        return ThanksOut(message="已記下，帶班者會看到。評估過才會改，現在先照原本的規則。")
    return ThanksOut(message="沒關係，先照原本的規則。" if choice == "不確定" else "知道了，照原本的規則。")
