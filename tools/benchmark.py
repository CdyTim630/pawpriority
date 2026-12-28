"""求解器和「一隻一隻排」比：同樣的規則、人力、場地，差多少？全部是隨機產生的虛構資料。

用法：(cd backend && uv run python ../tools/benchmark.py)
"""
import random
import sys
import time as clock
from concurrent.futures import ProcessPoolExecutor
from datetime import date, time, timedelta
from pathlib import Path
from statistics import mean

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))
from app import scheduling as sch  # noqa: E402
from app.models import Animal, Round, Rule, Shift, User  # noqa: E402

TODAY = date(2027, 1, 9)
SIZES = [(12, 5, 4), (40, 12, 10), (100, 25, 20)]  # 狗、志工、每輪場地上限
SEEDS = range(8)


def make(dogs: int, people: int, capacity: int, seed: int) -> sch.Problem:
    """兩天四輪。四分之一是資深志工；比例參考示範資料。"""
    rnd = random.Random(seed)
    animals = {i: Animal(id=i, name=f"狗{i}", cage=f"A{(i + 1) // 2}", last_walk=TODAY - timedelta(days=rnd.randint(1, 14))) for i in range(1, dogs + 1)}
    users = {i: User(id=i, name=f"志工{i}", senior=i <= max(1, people // 4)) for i in range(1, people + 1)}
    slots = [(time(9, 30), time(10, 15)), (time(10, 30), time(11, 15))]
    rounds = [Round(id=d * 2 + s + 1, date=TODAY + timedelta(days=d), seq=s + 1, start=a, end=b, capacity=capacity) for d in (0, 1) for s, (a, b) in enumerate(slots)]
    shifts = [
        Shift(user_id=u, date=TODAY + timedelta(days=d), start=rnd.choice([time(9), time(9), time(10, 20)]), end=rnd.choice([time(10, 20), time(12), time(12)]), absent=False)
        for u in users for d in (0, 1) if rnd.random() < 0.7
    ]
    rules: list[Rule] = []
    ids = list(animals)
    for kind, n in (("handler", dogs // 6), ("conflict", dogs // 4), ("needs", dogs // 8)):
        for _ in range(n):
            a, b = rnd.sample(ids, 2)
            if kind == "needs" and any({r.animal_id, r.with_id} == {a, b} for r in rules):
                continue
            rules.append(Rule(id=len(rules) + 1, type=kind, animal_id=a, with_id=None if kind == "handler" else b, handler="senior" if kind == "handler" else None, status="active"))
    return sch.Problem(
        animals=animals, users=users, rounds=rounds, today=TODAY, rules=rules, shifts=shifts, paused=set(rnd.sample(ids, dogs // 12)),
        present={r.id: {s.user_id for s in shifts if sch.covers(s, r)} for r in rounds},
    )


def one(job: tuple[int, int, int, int]) -> dict:
    p = make(*job)
    hand = sch.one_by_one(p)
    began = clock.monotonic()
    got = sch.solve(p)
    if got is None:
        return {"none": True}
    assert not sch.violations(p, hand) and not sch.violations(p, got.plan)
    a, b = sch.score(p, hand), sch.score(p, got.plan)
    return {"none": False, "seconds": clock.monotonic() - began, "proven": all(got.proven.values()), "hand": a, "solver": b}


if __name__ == "__main__":
    for size in SIZES:
        with ProcessPoolExecutor(4) as pool:
            rows = list(pool.map(one, [(*size, s) for s in SEEDS]))
        ok = [r for r in rows if not r["none"]]
        if not ok:
            print(f"{size[0]} 隻狗、{size[1]} 位志工：時間內都排不出來")
            continue
        def avg(who: str, i: int) -> float:
            return mean(r[who][i] for r in ok)
        print(f"{size[0]} 隻狗、{size[1]} 位志工，{len(ok)}/{len(rows)} 組有解，全部違規 0")
        for i, name in enumerate(("出門的狗", "沒排到的最久等幾天", "清走道次數")):
            print(f"  {name}：一隻一隻排 {avg('hand', i):.1f} → 求解器 {avg('solver', i):.1f}")
        print(f"  時間：平均 {mean(r['seconds'] for r in ok):.2f} 秒，最久 {max(r['seconds'] for r in ok):.2f} 秒；{sum(r['proven'] for r in ok)}/{len(ok)} 組證明沒有更好的")
