"""排班依據：把求解器當下看到的資料、限制和取捨存成快照，讓帶班者看得懂為什麼這樣排。

只整理事實，不參與排班，也不呼叫 AI。
"""
from datetime import date, time

import ortools
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import scheduling as sch
from .models import Animal, Round, Rule
from .pauses import pause_reasons
from .rule_text import RuleOut, show


class SolverOut(BaseModel):
    version: str
    choices: int
    limits: int
    seconds: float


class RoundOut(BaseModel):
    id: int
    date: date
    seq: int
    start: time
    end: time
    capacity: int
    people: list[str]
    locked: bool


class GoalOut(BaseModel):
    key: str
    title: str
    result: str
    proven: bool | None  # None 是這次沒有算


class CompareOut(BaseModel):
    """同樣的規則、人力和場地：一隻一隻排（等最久的先排）和求解器的差別。"""
    title: str
    by_hand: str
    solver: str
    better: bool


class CheckOut(BaseModel):
    title: str
    detail: str


class CellOut(BaseModel):
    round_id: int
    options: int  # 這一輪有幾個人可以帶牠（還沒考慮名額和其他狗）
    user_name: str | None  # 最後選了誰
    why_not: str | None  # 沒排在這一輪的原因；None 是排在這裡


class ShiftOut(BaseModel):
    model_config = {"from_attributes": True}
    user_id: int
    date: date
    start: time
    end: time
    absent: bool


class DogOut(BaseModel):
    animal_id: int
    name: str
    wait_days: int
    paused: bool
    senior_only: bool
    scheduled: bool
    reasons: list[str]
    cells: list[CellOut]


class Snapshot(BaseModel):
    solver: SolverOut
    goal_order: list[str]
    rounds: list[RoundOut]
    shifts: list[ShiftOut]
    rules: list[RuleOut]  # 包含還沒生效的，關係圖用虛線畫
    dogs: list[DogOut]  # 等最久的在前
    goals: list[GoalOut]
    checks: list[CheckOut]
    compare: list[CompareOut] = []


class BasisOut(Snapshot):
    id: int
    status: str
    changes: list[str]  # 排完之後才發生的事；重排才會算進來


def snapshot(db: Session, p: sch.Problem, got: sch.Solution, previous: int, order: tuple[str, ...]) -> dict:
    dogs = sorted((_dog(p, got, a) for a in p.animals.values()), key=lambda d: (-d.wait_days, d.animal_id))
    rules = show(db, list(db.scalars(select(Rule).where(Rule.status.in_((*sch.EFFECTIVE, "pending"))).order_by(Rule.id))))
    return Snapshot(
        solver=SolverOut(version=ortools.__version__, choices=sum(c.options for d in dogs for c in d.cells), limits=got.limits, seconds=round(got.seconds, 2)),
        goal_order=list(order),
        rounds=[
            RoundOut(id=r.id, date=r.date, seq=r.seq, start=r.start, end=r.end, capacity=r.capacity, locked=r.id in p.locked,
                     people=[p.users[u].name for u in sorted(p.present[r.id])])
            for r in p.rounds
        ],
        shifts=[ShiftOut.model_validate(s) for s in p.shifts],
        rules=rules,
        dogs=dogs,
        goals=_goals(p, got, previous, order),
        checks=_checks(p, got),
        compare=_compare(p, got, order),
    ).model_dump(mode="json")


def _dog(p: sch.Problem, got: sch.Solution, a: Animal) -> DogOut:
    mine = [r for r in p.rules if a.id in (r.animal_id, r.with_id)]
    senior_only = any(r.type == "handler" for r in mine)
    companion_paused = any(r.type == "needs" and r.animal_id == a.id and r.with_id in p.paused for r in mine)
    blocked = a.id in p.paused or companion_paused
    chosen = {t: u for t, u, x in got.plan if x == a.id}
    cells = [
        CellOut(
            round_id=r.id,
            options=0 if blocked or r.id in p.locked else sum(p.users[u].senior or not senior_only for u in p.present[r.id]),
            user_name=p.users[chosen[r.id]].name if r.id in chosen else None,
            why_not=None if r.id in chosen else _why_not(p, got, a, mine, r, senior_only),
        )
        for r in p.rounds
    ]
    return DogOut(animal_id=a.id, name=a.name, wait_days=p.wait_days(a.id), paused=a.id in p.paused, senior_only=senior_only,
                  scheduled=bool(chosen), reasons=_reasons(p, got, a, mine, chosen), cells=cells)


def _why_not(p: sch.Problem, got: sch.Solution, a: Animal, mine: list[Rule], r: Round, senior_only: bool) -> str:
    """這隻狗為什麼不在這一輪。只對照最後的班表說事實，越上面的原因越硬。"""
    if r.id in p.locked:
        return "這一輪已經開始"
    if a.id in p.paused:
        return "暫停出門"
    needs = [x.with_id for x in mine if x.type == "needs" and x.animal_id == a.id]
    if any(x in p.paused for x in needs):
        return "陪牠的狗暫停出門"
    able = {u for u in p.present[r.id] if p.users[u].senior or not senior_only}
    if not able:
        return "資深志工不在" if p.present[r.id] else "沒有志工"
    here = {x: u for t, u, x in got.plan if t == r.id}
    avoid = [x.with_id if x.animal_id == a.id else x.animal_id for x in mine if x.type == "conflict"]
    if met := [x for x in avoid if x in here]:
        return f"{p.animals[met[0]].name}在這一輪，不能碰面"
    day = {x.id for x in p.rounds if x.date == r.date}
    if any(t in day and x == a.id for t, _, x in got.plan):
        return next(f"一天出門一次，已排 {x.start:%H:%M}" for x in p.rounds if x.id in day and any(t == x.id and y == a.id for t, _, y in got.plan))
    if len(here) >= r.capacity:
        return "場地滿了"
    if not able - set(here.values()):
        busy = [f"{p.users[u].name}在帶{p.animals[x].name}" for x, u in here.items() if u in able]
        return "、".join(busy) if len(busy) <= 2 else "能帶牠的人都在帶別隻"
    if away := [x for x in needs if x not in here]:
        return f"陪牠的{p.animals[away[0]].name}不在這一輪"
    return "也可以排，程式選了別的時段" if any(x == a.id for _, _, x in got.plan) else "也可以排，但會讓前面的目標變差"


def _reasons(p: sch.Problem, got: sch.Solution, a: Animal, mine: list[Rule], chosen: dict[int, int]) -> list[str]:
    """只說查得到的事實，不猜求解器的想法。"""
    if not chosen:
        return [f"這次不出門：{sch.REASONS[got.unscheduled[a.id]]}"]
    out = {x: {t for t, _, y in got.plan if y == x} for x in p.animals}
    res = []
    for r in mine:
        other = r.with_id if r.animal_id == a.id else r.animal_id
        if r.type == "handler":
            res.append(f"只有資深志工能帶，{'、'.join(dict.fromkeys(p.users[u].name for u in chosen.values()))}是資深")
        elif r.type == "conflict":
            name = p.animals[other].name
            res.append(f"不能和{name}碰面，排在不同輪" if out[other] else f"不能和{name}碰面，{name}這次不出門")
        elif r.animal_id == a.id:
            res.append(f"要{p.animals[other].name}陪，兩隻排在同一輪")
        elif out[other] & set(chosen):
            res.append(f"陪{p.animals[other].name}一起出門")
    return res


def _goals(p: sch.Problem, got: sch.Solution, previous: int, order: tuple[str, ...]) -> list[GoalOut]:
    v = got.values
    free = len(p.animals) - len(p.paused)
    seq = {r.id: i for i, r in enumerate(p.rounds)}
    first = {}
    for rid, _, a in sorted(got.plan, key=lambda c: seq[c[0]]):
        first.setdefault(a, next(r for r in p.rounds if r.id == rid))
    longest = sorted(first, key=lambda a: (-p.wait_days(a), a))[:3]
    early = "、".join(f"{p.animals[a].name} {first[a].date.month}/{first[a].date.day} {first[a].start:%H:%M}" for a in longest)
    goals = [
        ("longest_wait_unwalked", "先排等太久的狗",
         f"沒排到的狗，最久會等到第 {v['longest_wait_unwalked']} 天" if v["longest_wait_unwalked"] else "可以出門的狗，全部都排到了"),
        ("dogs_out", "讓最多隻狗出門", f"{free} 隻可以出門，排到 {v['dogs_out']} 隻"),
        ("corridor_clears", "少為了讓路清走道", f"要清 {v['corridor_clears']} 次" if v["corridor_clears"] else "這次都不用清"),
        ("long_waiters_first", "等越久，排越早的日子", early or "這次沒有狗出門"),
    ]
    goals.append(("fewest_changes", "盡量不改原本的班表", "第一次排班，沒有原本的班表" if got.kept is None else f"原本 {previous} 格，保留 {got.kept} 格"))
    return sorted(
        (GoalOut(key=k, title=t, result=r, proven=got.proven.get(k)) for k, t, r in goals),
        key=lambda g: order.index(g.key),
    )


def _compare(p: sch.Problem, got: sch.Solution, order: tuple[str, ...]) -> list[CompareOut]:
    if order != sch.GOALS:  # 帶班者換過先後，目標不同就不能比
        return []
    a, b = sch.score(p, sch.one_by_one(p)), sch.score(p, got.plan)

    def left(days: int) -> str:
        return f"{days} 天" if days else "全部排到"

    return [
        CompareOut(title="出門的狗", by_hand=f"{a[0]} 隻", solver=f"{b[0]} 隻", better=b[0] > a[0]),
        CompareOut(title="沒排到的狗，最久會等", by_hand=left(a[1]), solver=left(b[1]), better=b[1] < a[1]),
        CompareOut(title="要清走道讓路", by_hand=f"{a[2]} 次", solver=f"{b[2]} 次", better=b[2] < a[2]),
    ]


def _brief(words: list[str], unit: str, joiner: str = "、") -> str:
    """狗多的時候只列前幾個。"""
    return joiner.join(words) if len(words) <= 8 else f"{joiner.join(words[:6])}…共 {len(words)} {unit}"


def _checks(p: sch.Problem, got: sch.Solution) -> list[CheckOut]:
    """violations() 檢查過的項目。有任何一項沒過，草稿根本不會建立。"""
    def names(ids) -> str:
        return _brief([p.animals[i].name for i in sorted(ids)], "隻")

    def pairs(kind: str, sep: str) -> list[str]:
        return [f"{p.animals[r.animal_id].name}{sep}{p.animals[r.with_id].name}" for r in p.rules if r.type == kind]

    used = [sum(t == r.id for t, _, _ in got.plan) for r in p.rounds]
    return [
        CheckOut(title="志工有到場，一次只帶一隻", detail=f"{len(got.plan)} 趟都符合"),
        CheckOut(title="同一輪的狗不超過場地上限", detail=f"每輪最多 {max((r.capacity for r in p.rounds), default=0)} 隻，目前最多 {max(used, default=0)} 隻"),
        CheckOut(title="一隻狗一天最多出門一次", detail=f"{len({a for _, _, a in got.plan})} 隻都符合"),
        CheckOut(title="暫停出門的狗沒排進來", detail=names(p.paused) or "目前沒有"),
        CheckOut(title="不能碰面的狗不同輪", detail=_brief(pairs("conflict", "／"), "對") or "目前沒有"),
        CheckOut(title="要陪的狗一起出門", detail=_brief(pairs("needs", "要"), "對") or "目前沒有"),
        CheckOut(title="指定的狗由資深志工帶", detail=names({r.animal_id for r in p.rules if r.type == "handler"}) or "目前沒有"),
    ]


def changes(db: Session, old: dict, p: sch.Problem | None = None) -> list[str]:
    """和現在的狀況比。規則看內容，不看有沒有確認，因為確認前後對班表的影響一樣。"""
    p = p or sch.load_problem(db)
    was = {r["id"]: r for r in old["rules"] if r["status"] in sch.EFFECTIVE}
    now = {r.id: r for r in show(db, p.rules)}
    res = [f"新的規則：{r.text}" for i, r in now.items() if i not in was or was[i]["text"] != r.text]
    res += [f"規則不再有效：{r['text']}" for i, r in was.items() if i not in now or now[i].text != r["text"]]
    paused = {d["animal_id"] for d in old["dogs"] if d["paused"]}
    why = pause_reasons(db)
    res += [f"{p.animals[i].name}暫停出門：{why[i]}" for i in sorted(p.paused - paused)]
    res += [f"{p.animals[i].name}可以出門了" for i in sorted(paused - p.paused)]
    # 時段有改、而且影響到哪幾輪能帶狗，才算有變
    came = {(r["date"], r["seq"]): set(r["people"]) for r in old["rounds"]}
    for s in p.shifts:
        name, when = p.users[s.user_id].name, f"{s.date.month}/{s.date.day}"
        if any((name in came[r.date.isoformat(), r.seq]) != (s.user_id in p.present[r.id]) for r in p.rounds if r.date == s.date):
            res.append(f"{when} {name}沒來" if s.absent else f"{when} {name}改成 {s.start:%H:%M}–{s.end:%H:%M}")
    return res
