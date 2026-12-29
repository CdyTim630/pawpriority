"""排班。行為以 tools/reference_scheduler.py 為準，多了「鎖住已開始的輪次」。

solve() 產生班表，violations() 獨立檢查。兩者不可以共用規則判斷，否則一起錯時抓不到。
"""
import time as clock
from dataclasses import dataclass, field
from datetime import date, datetime, time

from ortools.sat.python import cp_model
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import seed
from .models import Animal, Assignment, HealthEvent, Round, Rule, Schedule, Shift, User, Walk

EFFECTIVE = ("active", "held")  # pending 不影響班表
NEVER_WALKED_DAYS = 365  # 沒有放風紀錄的狗，當作等很久
TIME_LIMIT_S = 10
BACK_TO_BACK_MIN = 30

REASONS = {
    "health_paused": "暫停出門",
    "companion_paused": "同伴暫停",
    "no_senior": "沒有資深志工",
    "not_enough_slots": "這次排不下",
}

# 目標的預設先後。帶班者可以調整先後，不能拿掉；一定要守的規則不在這裡，不能調。
GOALS = ("longest_wait_unwalked", "dogs_out", "corridor_clears", "long_waiters_first", "fewest_changes")

# 目標都一樣好時，同一天裡等越久的排越早的輪次。不列在目標裡，因為永遠排最後，不能調
TIE = "same_day_order"

Plan = list[tuple[int, int, int]]  # (輪次, 人, 狗)


@dataclass
class Problem:
    animals: dict[int, Animal]
    users: dict[int, User]
    rounds: list[Round]  # 依時間排序
    present: dict[int, set[int]]  # 輪次 → 整輪都在的人
    today: date
    rules: list[Rule]  # 只有 active 和 held
    paused: set[int]
    shifts: list[Shift] = field(default_factory=list)
    locked: dict[int, dict[int, int]] = field(default_factory=dict)  # 已開始的輪次 → {狗: 人}，不能更動

    def wait_days(self, animal_id: int) -> int:
        last = self.animals[animal_id].last_walk
        return (self.today - last).days if last else NEVER_WALKED_DAYS


@dataclass
class Solution:
    plan: Plan
    values: dict[str, int]
    unscheduled: dict[int, str]
    proven: dict[str, bool] = field(default_factory=dict)  # 目標 → 是否已證明沒有更好的；否則是時間內找到最好的
    kept: int | None = None  # 和上一版相同的格數；第一次排班是 None
    limits: int = 0  # 送進求解器的限制式
    seconds: float = 0.0


@dataclass(frozen=True)
class Violation:
    code: str
    round_id: int
    animal_id: int | None
    message: str


def paused_ids(db: Session) -> set[int]:
    """是否暫停只看一件事：有沒有 released_at 為空的案件。"""
    q = select(HealthEvent.animal_id).where(HealthEvent.released_at.is_(None), HealthEvent.animal_id.is_not(None))
    return set(db.scalars(q))


def covers(s: Shift, r: Round) -> bool:
    """整輪都在到班時段內。只待到一半的不算，狗不能帶到一半換人。"""
    return s.date == r.date and s.start <= r.start and r.end <= s.end


def has_started(r: Round, now: datetime) -> bool:
    return datetime.combine(r.date, r.start, now.tzinfo) <= now


def plan_of(db: Session, schedule: Schedule | None) -> Plan:
    if schedule is None:
        return []
    rows = db.scalars(select(Assignment).where(Assignment.schedule_id == schedule.id))
    return sorted((a.round_id, a.user_id, a.animal_id) for a in rows)


def published(db: Session) -> Schedule | None:
    return db.scalar(select(Schedule).where(Schedule.status == "published"))


def load_problem(db: Session) -> Problem:
    now = seed.demo_now()
    rounds = list(db.scalars(select(Round).order_by(Round.date, Round.seq)))
    shifts = list(db.scalars(select(Shift).order_by(Shift.date, Shift.user_id)))
    current = plan_of(db, published(db))
    walked = set(db.scalars(select(Walk.round_id)))  # 有狗出門了，這一輪就算開始
    return Problem(
        animals={a.id: a for a in db.scalars(select(Animal).order_by(Animal.id))},
        users={u.id: u for u in db.scalars(select(User))},
        rounds=rounds,
        present={r.id: {s.user_id for s in shifts if covers(s, r) and not s.absent} for r in rounds},
        shifts=shifts,
        today=now.date(),
        rules=list(db.scalars(select(Rule).where(Rule.status.in_(EFFECTIVE)).order_by(Rule.id))),
        paused=paused_ids(db),
        locked={r.id: {a: u for t, u, a in current if t == r.id} for r in rounds if r.id in walked or has_started(r, now)},
    )


def adjacent(rounds: list[Round]) -> list[tuple[int, int]]:
    """接著走的兩輪：同一天，中間最多隔 BACK_TO_BACK_MIN 分鐘。上午和下午隔得久，走道早就空了。"""
    def minutes(t: time) -> int:
        return t.hour * 60 + t.minute

    return [(a.id, b.id) for a, b in zip(rounds, rounds[1:]) if a.date == b.date and minutes(b.start) - minutes(a.end) <= BACK_TO_BACK_MIN]


def solve(p: Problem, previous: Plan = (), order: tuple[str, ...] = GOALS) -> Solution | None:
    """依 order 的先後最佳化：前一項算出最好的值就固定住，再算下一項。

    變數只有「哪隻狗、哪一輪」，志工用人數限制，最後才分派是誰（assign）。同一輪的志工只分資深和一般，
    人數夠就一定分得出來，所以不會漏掉更好的班表；狗和志工變多時也算得動。
    """
    began = clock.monotonic()
    deadline = began + TIME_LIMIT_S
    dogs = [a for a in p.animals if a not in p.paused]
    every = [r.id for r in p.rounds]
    todo = [t for t in every if t not in p.locked]
    day = {r.id: (r.date - p.today).days for r in p.rounds}
    horizon = max(day.values(), default=0) + 1
    picky = senior_only(p)
    seniors = {t: sum(p.users[u].senior for u in p.present[t]) for t in todo}

    m = cp_model.CpModel()
    x = {(a, t): m.new_bool_var(f"x_{a}_{t}") for t in todo for a in dogs}
    # 鎖住的輪次是常數；暫停的狗在還沒開始的輪次一定是 0
    out = {(a, t): int(a in p.locked[t]) if t in p.locked else x.get((a, t), 0) for a in p.animals for t in every}
    # 上一版的格子有沒有保留。一個人在一輪只有一格，所以保留的格子不會搶人
    keep = {(t, u, a): m.new_bool_var(f"k_{t}_{u}_{a}") for t, u, a in previous
            if (a, t) in x and u in p.present[t] and (p.users[u].senior or a not in picky)}

    # --- 一定要守 ---
    for r in p.rounds:
        t = r.id
        if t not in todo:
            continue
        m.add(sum(x[a, t] for a in dogs) <= min(r.capacity, len(p.present[t])))
        # 資深志工要夠：要資深帶的狗，加上資深志工保留下來帶的一般狗
        held = [k for (s, u, a), k in keep.items() if s == t and p.users[u].senior and a not in picky]
        m.add(sum(x[a, t] for a in dogs if a in picky) + sum(held) <= seniors[t])
    for (t, _, a), k in keep.items():
        m.add(k <= x[a, t])
    for a in dogs:
        for d in {day[t] for t in todo}:
            m.add(sum(out[a, s] for s in every if day[s] == d) <= 1)  # 一天最多出門一次
    clears = []
    for r in p.rules:
        a, b = r.animal_id, r.with_id
        for t in todo:
            if r.type == "needs" and a in dogs:
                m.add(out[a, t] <= out[b, t])
            elif r.type == "conflict" and a in dogs and b in dogs:
                m.add(out[a, t] + out[b, t] <= 1)
        if r.type == "conflict":
            for t1, t2 in adjacent(p.rounds):
                if t2 not in todo:
                    continue
                for first, second in ((a, b), (b, a)):
                    if second in dogs and (first in dogs or t1 in p.locked):
                        y = m.new_bool_var("")
                        m.add(out[first, t1] + out[second, t2] <= 1 + y)
                        clears.append(y)

    limits = len(m.proto.constraints)

    # --- 依序最佳化 ---
    longest = m.new_int_var(0, 10_000, "longest")
    walked = {a: m.new_bool_var(f"w_{a}") for a in dogs}
    for a in dogs:
        m.add(walked[a] <= sum(out[a, t] for t in every))
        m.add(longest >= (p.wait_days(a) + horizon) * (1 - walked[a]))
    extra = 1 + len(every) * sum(p.wait_days(a) for a in dogs) * len(every) if previous else 0
    goals = {
        "longest_wait_unwalked": (longest, "min"),
        "dogs_out": (sum(walked.values()), "max"),
        "corridor_clears": (sum(clears), "min"),
        "long_waiters_first": (sum(p.wait_days(a) * (horizon - day[t]) * out[a, t] for a in dogs for t in every), "max"),
        "fewest_changes": (sum(keep.values()), "max"),
        # 重排時先求新增的格子最少，再看先後
        TIE: (sum((p.wait_days(a) * (len(every) - i) - extra) * out[a, t] for a in dogs for i, t in enumerate(every)), "max"),
    }

    s = cp_model.CpSolver()
    s.parameters.num_workers = 8  # 八種找法輪流試；單一執行緒交錯，同樣的輸入結果一定相同
    s.parameters.interleave_search = True
    s.parameters.random_seed = 1
    values: dict[str, int] = {}
    proven: dict[str, bool] = {}
    left = [*(g for g in order if g != "fewest_changes" or previous), TIE]
    found: tuple[set, set] | None = None
    while left:
        name = left[0]
        expr, sense = goals[name]
        (m.minimize if sense == "min" else m.maximize)(expr)
        # 剩下的時間平分，前面的目標算不完也不會把後面的時間用光
        s.parameters.max_time_in_seconds = max(0.1, (deadline - clock.monotonic()) / len(left))
        status = s.solve(m)
        if status not in (cp_model.OPTIMAL, cp_model.FEASIBLE):
            if found is None:
                return None
            break  # 前面的目標都算好了，來不及就用手上的
        left.pop(0)
        value = round(s.objective_value)
        if name != TIE:
            proven[name] = status == cp_model.OPTIMAL
        if name not in (TIE, "fewest_changes"):
            values[name] = value
        m.add(expr <= value if sense == "min" else expr >= value)
        found = {k for k, v in x.items() if s.value(v)}, {k for k, v in keep.items() if s.value(v)}
        m.clear_hints()  # 下一項從手上的班表開始找
        for v in (*x.values(), *keep.values(), *walked.values(), *clears, longest):
            m.add_hint(v, s.value(v))
    if found is None:
        return None
    plan = sorted(assign(p, *found) + [(t, u, a) for t, pairs in p.locked.items() for a, u in pairs.items()])
    return Solution(
        plan, values, explain(p, plan), proven, kept=len(set(plan) & set(previous)) if previous else None,
        limits=limits, seconds=clock.monotonic() - began,
    )


def senior_only(p: Problem) -> set[int]:
    return {r.animal_id for r in p.rules if r.type == "handler" and r.handler == "senior"}


def assign(p: Problem, chosen: set[tuple[int, int]], kept: set[tuple[int, int, int]]) -> Plan:
    """哪隻狗哪一輪已經決定，分派是誰帶：先留住原本的人，再給要資深帶的狗，其他的先用一般志工。"""
    plan = sorted(kept)
    picky = senior_only(p)
    done = {(a, t) for t, _, a in plan}
    leads = {r.with_id for r in p.rules if r.type == "needs"}  # 要先走、帶路的狗先分派
    for a, t in sorted(chosen - done, key=lambda c: (c[1], c[0] not in picky, c[0] not in leads, c[0])):
        free = p.present[t] - {u for s, u, _ in plan if s == t}
        if a in picky:
            free = {u for u in free if p.users[u].senior}
        plan.append((t, min(free, key=lambda u: (p.users[u].senior, u)), a))
    return plan


def explain(p: Problem, plan: Plan) -> dict[int, str]:
    """沒排到的狗與原因代碼。"""
    done = {a for _, _, a in plan}
    senior_here = any(p.users[u].senior for t, us in p.present.items() if t not in p.locked for u in us)
    res = {}
    for a in p.animals:
        if a in done:
            continue
        mine = [r for r in p.rules if r.animal_id == a]
        if a in p.paused:
            res[a] = "health_paused"
        elif any(r.type == "needs" and r.with_id in p.paused for r in mine):
            res[a] = "companion_paused"
        elif any(r.type == "handler" for r in mine) and not senior_here:
            res[a] = "no_senior"
        else:
            res[a] = "not_enough_slots"
    return res


def messages(bad: list[Violation]) -> list[str]:
    """給人看的清單，同一件事只列一次。"""
    return list(dict.fromkeys(v.message for v in bad))


def violations(p: Problem, plan: Plan) -> list[Violation]:
    """獨立檢查。鎖住的輪次已經發生，只檢查有沒有被改動。發布前必須回傳空清單。"""
    bad: list[Violation] = []
    rounds = {r.id: r for r in p.rounds}
    by_round: dict[int, list[tuple[int, int]]] = {t: [] for t in rounds}
    for t, u, a in plan:
        by_round[t].append((u, a))

    def add(code: str, t: int, a: int | None, text: str) -> None:
        r = rounds[t]
        bad.append(Violation(code, t, a, f"{r.date.month}/{r.date.day} 第 {r.seq} 輪 {r.start:%H:%M}：{text}"))

    def dog(a: int) -> str:
        return p.animals[a].name

    hours: dict[tuple[int, date], tuple[time, time]] = {(s.user_id, s.date): (s.start, s.end) for s in p.shifts if not s.absent}

    for t, pairs in by_round.items():
        if t in p.locked:
            if sorted(pairs) != sorted((u, a) for a, u in p.locked[t].items()):
                add("locked_changed", t, None, "已經開始，不能更動")
            continue
        people, dogs = [u for u, _ in pairs], [a for _, a in pairs]
        if len(pairs) > rounds[t].capacity:
            add("over_capacity", t, None, "超過場地上限")
        for u in sorted({u for u in people if people.count(u) > 1}):
            add("two_dogs", t, None, f"{p.users[u].name}一次帶兩隻")
        for a in sorted({a for a in dogs if dogs.count(a) > 1}):
            add("same_dog_twice", t, a, f"{dog(a)}重複")
        for u, a in pairs:
            here = hours.get((u, rounds[t].date))
            if here is None:
                add("absent", t, a, f"{p.users[u].name}沒有到場（原本帶{dog(a)}）")
            elif rounds[t].start < here[0] or rounds[t].end > here[1]:
                add("absent", t, a, f"{p.users[u].name}只在 {here[0]:%H:%M}–{here[1]:%H:%M}（原本帶{dog(a)}）")
            if a in p.paused:
                add("paused", t, a, f"{dog(a)}暫停出門")
        for r in p.rules:
            if r.animal_id not in dogs:
                continue
            a, b = r.animal_id, r.with_id
            if r.type == "needs" and b not in dogs:
                add("no_companion", t, a, f"{dog(a)}沒有{dog(b)}陪")
            elif r.type == "needs" and b in p.paused:
                add("companion_paused", t, a, f"陪{dog(a)}的{dog(b)}暫停出門")
            elif r.type == "conflict" and b in dogs:
                add("conflict", t, a, f"{dog(a)}和{dog(b)}不能碰面")
                add("conflict", t, b, f"{dog(a)}和{dog(b)}不能碰面")  # 兩張卡片都要擋，訊息相同
            elif r.type == "handler" and r.handler == "senior":
                if any(x == a and not p.users[u].senior for u, x in pairs):
                    add("needs_senior", t, a, f"{dog(a)}只有資深志工能帶")
    days: dict[tuple[date, int], int] = {}
    for t, _, a in plan:
        key = (rounds[t].date, a)
        days[key] = days.get(key, 0) + 1
        if days[key] == 2:
            add("twice_a_day", t, a, f"{dog(a)}同一天出門兩次")
    return bad


def one_by_one(p: Problem) -> Plan:
    """對照用：等最久的先排，一隻一隻放進最早排得下的位置，排好就不再動。遵守一樣的規則。"""
    plan = [(t, u, a) for t, pairs in p.locked.items() for a, u in pairs.items()]
    company = {a: [r.with_id for r in p.rules if r.type == "needs" and r.animal_id == a] for a in p.animals}
    todo = [r.id for r in p.rounds if r.id not in p.locked]

    def place(plan: Plan, dogs: list[int], t: int) -> Plan | None:
        """這幾隻要一起排進這一輪；一般志工先用，資深的留著。"""
        if not dogs:
            return plan if not violations(p, plan) else None
        busy = {u for s, u, _ in plan if s == t}
        for u in sorted(p.present[t] - busy, key=lambda u: (p.users[u].senior, u)):
            one = (t, u, dogs[0])
            senior_only = any(r.type == "handler" and r.animal_id == dogs[0] for r in p.rules)
            if senior_only and not p.users[u].senior:
                continue
            if got := place([*plan, one], dogs[1:], t):
                return got
            if not senior_only:
                break  # 換另一個一般志工結果一樣
        return None

    for a in sorted(p.animals, key=lambda a: (-p.wait_days(a), a)):
        if a in p.paused or any(x == a for _, _, x in plan):
            continue
        for t in todo:
            here = {x for s, _, x in plan if s == t}
            if got := place(plan, [a, *(b for b in company[a] if b not in here)], t):
                plan = got
                break
    return sorted(plan)


def score(p: Problem, plan: Plan) -> tuple[int, int, int]:
    """（出門幾隻、沒排到的最久會等幾天、清走道幾次）。不分是誰排的，算法都一樣。"""
    done = {a for _, _, a in plan}
    horizon = max(((r.date - p.today).days for r in p.rounds), default=0) + 1
    left = [p.wait_days(a) + horizon for a in p.animals if a not in done and a not in p.paused]
    return len(done), max(left, default=0), len(corridor_waits(p, plan))


@dataclass(frozen=True)
class CorridorWait:
    """first 回籠、走道清空後，second 才能出籠。"""
    round_id: int
    next_round_id: int
    first: int
    second: int


def corridor_waits(p: Problem, plan: Plan) -> list[CorridorWait]:
    out = {(t, a) for t, _, a in plan}
    return [
        CorridorWait(t1, t2, first, second)
        for t1, t2 in adjacent(p.rounds)
        for r in p.rules if r.type == "conflict"
        for first, second in ((r.animal_id, r.with_id), (r.with_id, r.animal_id))
        if (t1, first) in out and (t2, second) in out
    ]
