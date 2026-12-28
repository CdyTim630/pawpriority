"""提問：放寬哪一條規則，班表會變好？只挑改善最多的一條，問一個人一題。

這裡只決定問什麼、問誰。回答不會改規則，見 questions.py。
"""
import logging
import time as clock
from dataclasses import dataclass, replace
from datetime import datetime

from sqlalchemy import select
from sqlalchemy.orm import Session

from . import ai, seed
from . import scheduling as sch
from .db import SessionLocal
from .models import Animal, EvaluationRequest, Question, Report, Rule, Schedule, User
from .writes import serialize

log = logging.getLogger("uvicorn.error")
ASKABLE = ("needs", "handler")  # 不能碰面的不問
BETTER = ("longest_wait_unwalked", "dogs_out")
TIME_LIMIT_S = 20  # 每條規則都要重排一次，太久就不問
LOOSEN = "可能不用了"  # 只會留下評估需求，按鈕不能寫得像馬上生效


@dataclass(frozen=True)
class Pick:
    rule: Rule
    more_dogs: int  # 放寬的話，多幾隻狗出門


# --- 問哪一條 ---
def bitten(db: Session) -> set[int]:
    """紀錄裡和「咬」一起出現過的狗。寧可少問，不細分是誰咬誰。"""
    dogs = db.execute(select(Animal.id, Animal.name, Animal.note)).all()
    ids = {i for i, _, note in dogs if "咬" in (note or "")}
    ids |= set(db.scalars(select(Rule.animal_id).where(Rule.quote.contains("咬"))))
    for text, hint in db.execute(select(Report.text, Report.animal_hint_id).where(Report.text.contains("咬"))):
        ids |= {i for i, name, _ in dogs if name in text or i == hint}
    return ids


def askable(db: Session, rules: list[Rule]) -> list[Rule]:
    """回答過的、已經有人覺得可以放寬的，不再問。"""
    done = set(db.scalars(select(Question.rule_id).where(Question.kind == "rule", Question.answer.is_not(None))))
    done |= set(db.scalars(select(EvaluationRequest.rule_id)))
    bite = bitten(db)
    return [r for r in rules if r.type in ASKABLE and r.id not in done and not {r.animal_id, r.with_id} & bite]


def best(p: sch.Problem, order: tuple[str, ...], rules: list[Rule]) -> Pick | None:
    """逐條假裝規則不存在、重排一次，挑改善最多的；都沒改善就不問。"""
    last = max(order.index(g) for g in BETTER)
    order = order[: last + 1]  # 後面的目標不影響這兩項，不用算
    first, second = sorted(BETTER, key=order.index)
    sign = {"longest_wait_unwalked": -1, "dogs_out": 1}

    def values(q: sch.Problem) -> dict[str, int] | None:
        got = sch.solve(q, (), order)
        return got.values if got and all(got.proven.values()) else None  # 沒算到底的不能拿來比

    deadline = clock.monotonic() + TIME_LIMIT_S
    base = values(p)
    found: tuple[tuple[int, int], Pick] | None = None
    for r in rules:
        if base is None or clock.monotonic() > deadline:
            return None
        v = values(replace(p, rules=[q for q in p.rules if q.id != r.id]))
        if v is None:
            continue
        gain = tuple(sign[g] * (v[g] - base[g]) for g in (first, second))
        if gain > (0, 0) and (found is None or gain > found[0]):
            found = gain, Pick(r, max(0, v["dogs_out"] - base["dogs_out"]))
    return found and found[1]


# --- 問誰、怎麼問 ---
def whom(db: Session, p: sch.Problem) -> User:
    """最早到場的資深志工；今天和之後都沒有資深在場，就給帶班者。"""
    now = seed.demo_now()
    for r in p.rounds:
        if datetime.combine(r.date, r.end, now.tzinfo) > now:
            for u in sorted(p.present[r.id]):
                if p.users[u].senior:
                    return p.users[u]
    return db.scalars(select(User).where(User.role == "lead").order_by(User.id).limit(1)).one()


def words(r: Rule, dog: dict[int, str]) -> tuple[str, str, list[str]]:
    """（樣板題目, 改寫後一定要保留的意思, 按鈕）。按鈕自己說得清楚，不靠題目怎麼問。"""
    me = dog[r.animal_id]
    if r.type == "needs":
        other = dog[r.with_id]
        return f"{me}現在還是要{other}陪才肯走嗎？", f"^(?!.*[帶牽]).*{me}.*{other}.{{0,3}}陪", [f"還是要{other}陪", f"{LOOSEN}，請資深評估", "不確定"]
    return f"{me}現在還是只有資深志工能帶嗎？", f"^(?!.*陪).*{me}.*資深.*[帶牽]", ["還是只有資深能帶", f"{LOOSEN}，請資深評估", "不確定"]


def latest(db: Session) -> Schedule | None:
    """最新的那份班表；草稿優先於已發布。"""
    return db.scalar(select(Schedule).where(Schedule.status.in_(("draft", "published"))).order_by(Schedule.id.desc()).limit(1))


def current(db: Session) -> Question | None:
    """現在這一題。重排過，或規則、狀況已經變了，舊的題目就不算。回答過的也會回傳。"""
    s = latest(db)
    q = s and db.scalar(select(Question).where(Question.kind == "rule", Question.schedule_id == s.id))
    if q and q.answer is None and not askable(db, [r for r in [db.get(Rule, q.rule_id)] if r.status in sch.EFFECTIVE]):
        return None
    return q


def ask(schedule_id: int) -> None:
    """背景執行：重排之後，看有沒有值得問的一題。出錯就不問，不影響班表。"""
    try:
        with SessionLocal() as db:
            _ask(db, schedule_id)
    except Exception as e:
        log.error("提問失敗：%s", type(e).__name__)


def _ask(db: Session, schedule_id: int) -> None:
    s = latest(db)
    if s is None or s.id != schedule_id:
        return
    p, plan, order = sch.load_problem(db), sch.plan_of(db, s), tuple(s.basis["goal_order"])
    rules, person = askable(db, p.rules), whom(db, p).id
    dog = {i: a.name for i, a in p.animals.items()}
    db.expunge_all()
    db.rollback()  # 計算和等 AI 的時候不佔用資料庫連線
    pick = best(p, order, rules)
    if pick is None:
        return
    r = pick.rule
    text, pattern, options = words(r, dog)
    try:
        text = ai.reword(text, pattern, [n for i, n in dog.items() if i not in (r.animal_id, r.with_id)])
    except ai.AiFailed:
        pass  # 用樣板
    serialize(db)
    s = latest(db)
    if s is None or s.id != schedule_id or sch.plan_of(db, s) != plan:  # 又重排了，或示範資料被還原
        return
    now = db.get(Rule, r.id)
    if now is None or now.status not in sch.EFFECTIVE or not askable(db, [now]) or db.scalar(select(Question.id).where(Question.schedule_id == s.id)):
        return
    db.add(Question(kind="rule", asked_to=person, rule_id=r.id, schedule_id=s.id, more_dogs=pick.more_dogs, text=text, options=options))
    db.commit()
