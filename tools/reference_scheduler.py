"""參考用排班程式：從 mock/ 排出「哪一輪、誰、帶哪隻狗」。移植到 backend/ 時，行為以這支為準。
執行：uv run --with ortools python tools/reference_scheduler.py"""
import json
from datetime import date
from pathlib import Path
from ortools.sat.python import cp_model

MOCK = Path(__file__).resolve().parent.parent / "mock"
EFFECTIVE = {"active", "held"}  # pending 不影響班表


def load(name):
    return json.loads((MOCK / f"{name}.json").read_text(encoding="utf-8"))


def load_all():
    s = load("shifts")
    return {
        "animals": {a["id"]: a for a in load("animals")["animals"]},
        "users": {u["id"]: u for u in load("users")["users"]},
        "rounds": sorted(s["rounds"], key=lambda r: (r["date"], r["seq"])),
        # 整輪都在到班時段內，才排得進去
        "avail": {r["id"]: {x["user_id"] for x in s["shifts"] if x["date"] == r["date"] and x["start"] <= r["start"] and x["end"] >= r["end"]}
                  for r in s["rounds"]},
        "today": date.fromisoformat(s["demo_now"][:10]),
        "rules": load("rules")["rules"],
        "paused": {h["animal_id"] for h in load("health_events")["health_events"] if h["released_at"] is None},
    }


def minutes(hhmm):
    return int(hhmm[:2]) * 60 + int(hhmm[3:5])


def adjacent(d):
    """接著走的兩輪：同一天，中間最多隔 30 分鐘。上午和下午隔得久，走道早就空了。"""
    return [(a["id"], b["id"]) for a, b in zip(d["rounds"], d["rounds"][1:])
            if a["date"] == b["date"] and minutes(b["start"]) - minutes(a["end"]) <= 30]


def solve(d, time_limit_s=10):
    dogs = [a for a in d["animals"] if a not in d["paused"]]
    rounds = [r["id"] for r in d["rounds"]]
    day = {r["id"]: (date.fromisoformat(r["date"]) - d["today"]).days for r in d["rounds"]}
    horizon = max(day.values()) + 1
    rules = [r for r in d["rules"] if r["status"] in EFFECTIVE]
    wait = {a: (d["today"] - date.fromisoformat(d["animals"][a]["last_walk"])).days for a in dogs}

    m = cp_model.CpModel()
    x = {(u, a, t): m.new_bool_var(f"x_{u}_{a}_{t}") for t in rounds for u in d["avail"][t] for a in dogs}
    out = {(a, t): sum(x[u, a, t] for u in d["avail"][t]) for a in dogs for t in rounds}

    # --- 硬規則 ---
    for t in rounds:
        for u in d["avail"][t]:
            m.add(sum(x[u, a, t] for a in dogs) <= 1)              # 一人一輪最多帶一隻
        for a in dogs:
            m.add(out[a, t] <= 1)                                   # 一隻狗一輪一個人帶
        m.add(sum(out[a, t] for a in dogs) <= next(r["capacity"] for r in d["rounds"] if r["id"] == t))
    for a in dogs:
        for k in set(day.values()):
            m.add(sum(out[a, t] for t in rounds if day[t] == k) <= 1)  # 一天最多出門一次
    clears = []
    for r in rules:
        a, b = r["animal_id"], r["with_id"]
        if a not in dogs:
            continue
        for t in rounds:
            if r["type"] == "needs":                                # b 暫停時，a 也不能出門
                m.add(out[a, t] <= (out[b, t] if b in dogs else 0))
            elif r["type"] == "conflict" and b in dogs:
                m.add(out[a, t] + out[b, t] <= 1)
            elif r["type"] == "handler" and r["handler"] == "senior":
                for u in d["avail"][t]:
                    if not d["users"][u]["senior"]:
                        m.add(x[u, a, t] == 0)
        if r["type"] == "conflict" and b in dogs:                   # 前後輪接著走，要先清走道
            for t1, t2 in adjacent(d):
                for p, q in ((a, b), (b, a)):
                    y = m.new_bool_var("")
                    m.add(out[p, t1] + out[q, t2] <= 1 + y)
                    clears.append(y)

    # --- 目標，依序最佳化 ---
    longest = m.new_int_var(0, 1000, "longest")
    walked = {a: m.new_bool_var(f"w_{a}") for a in dogs}
    for a in dogs:
        m.add(walked[a] <= sum(out[a, t] for t in rounds))
        m.add(longest >= (wait[a] + horizon) * (1 - walked[a]))     # 整份班表都沒出門的狗，到期末等了幾天
    goals = [
        ("longest_wait_unwalked", longest, "min"),
        ("dogs_out", sum(walked.values()), "max"),
        ("corridor_clears", sum(clears) if clears else 0, "min"),
        ("long_waiters_first", sum(wait[a] * (horizon - day[t]) * out[a, t] for a in dogs for t in rounds), "max"),
    ]
    s = cp_model.CpSolver()
    s.parameters.max_time_in_seconds = time_limit_s
    s.parameters.num_workers = 1
    s.parameters.random_seed = 1
    values = {}
    for name, expr, sense in goals:
        (m.minimize if sense == "min" else m.maximize)(expr)
        if s.solve(m) not in (cp_model.OPTIMAL, cp_model.FEASIBLE):
            return None
        values[name] = round(s.objective_value)
        m.add(expr <= values[name] if sense == "min" else expr >= values[name])
    plan = sorted((t, u, a) for (u, a, t), v in x.items() if s.value(v))
    return {"plan": plan, "values": values, "unscheduled": explain(d, plan)}


def explain(d, plan):
    """沒排到的狗與原因代碼，給管理端顯示。"""
    done = {a for _, _, a in plan}
    senior_here = any(d["users"][u]["senior"] for us in d["avail"].values() for u in us)
    res = {}
    for a in d["animals"]:
        if a in done:
            continue
        mine = [r for r in d["rules"] if r["animal_id"] == a and r["status"] in EFFECTIVE]
        if a in d["paused"]:
            res[a] = "health_paused"
        elif any(r["type"] == "needs" and r["with_id"] in d["paused"] for r in mine):
            res[a] = "companion_paused"
        elif any(r["type"] == "handler" for r in mine) and not senior_here:
            res[a] = "no_senior"
        else:
            res[a] = "not_enough_slots"
    return res


def best_question(d):
    """逐條假裝規則不存在、重排一次，回傳改善最多的規則 id；都沒改善就回 None。"""
    base = solve(d)["values"]
    best = None
    for r in d["rules"]:
        if r["status"] not in EFFECTIVE or r["type"] == "conflict":
            continue
        v = solve({**d, "rules": [q for q in d["rules"] if q is not r]})["values"]
        gain = (base["longest_wait_unwalked"] - v["longest_wait_unwalked"], v["dogs_out"] - base["dogs_out"])
        if gain > (0, 0) and (best is None or gain > best[0]):
            best = (gain, r["id"])
    return best and best[1]


def violations(d, plan):
    """獨立檢查，不共用 solve() 的任何式子。發布班表前必須回傳空清單。"""
    bad, at = [], {}
    cap = {r["id"]: r["capacity"] for r in d["rounds"]}
    date_of = {r["id"]: r["date"] for r in d["rounds"]}
    for t, u, a in plan:
        at.setdefault(t, {})
        if u not in d["avail"][t]:
            bad.append(f"輪 {t}：人 {u} 沒有到場")
        if u in at[t].values():
            bad.append(f"輪 {t}：人 {u} 帶兩隻")
        if a in at[t]:
            bad.append(f"輪 {t}：狗 {a} 重複")
        if a in d["paused"]:
            bad.append(f"輪 {t}：狗 {a} 傷病暫停")
        at[t][a] = u
    for t, m in at.items():
        if len(m) > cap[t]:
            bad.append(f"輪 {t}：超過場地上限")
    seen = set()
    for t, _, a in plan:
        if (date_of[t], a) in seen:
            bad.append(f"狗 {a} 同一天出門兩次")
        seen.add((date_of[t], a))
    for r in d["rules"]:
        if r["status"] not in EFFECTIVE:
            continue
        for t, m in at.items():
            if r["animal_id"] in m:
                if r["type"] == "needs" and r["with_id"] not in m:
                    bad.append(f"輪 {t}：規則 {r['id']} 沒有同伴")
                if r["type"] == "conflict" and r["with_id"] in m:
                    bad.append(f"輪 {t}：規則 {r['id']} 相剋同輪")
                if r["type"] == "handler" and r["handler"] == "senior" and not d["users"][m[r["animal_id"]]]["senior"]:
                    bad.append(f"輪 {t}：規則 {r['id']} 需要資深")
    return bad


def scenario(name):
    d = load_all()
    if name == "no_mei":          # 小美（資深）沒來
        d["avail"] = {t: us - {2} for t, us in d["avail"].items()}
    elif name == "no_seniors":    # 兩位資深都沒來，用來測提問
        d["avail"] = {t: us - {2, 5} for t, us in d["avail"].items()}
    elif name == "acai_sick":     # 阿財拉稀：疑似傳染，同籠的妞妞一起暫停
        d["paused"] |= {9, 10}
    return d


if __name__ == "__main__":
    for name in ("base", "no_mei", "no_seniors", "acai_sick"):
        d = scenario(name)
        r = solve(d)
        print(f"\n== {name}  {r['values']}  違規 {len(violations(d, r['plan']))}")
        for rd in d["rounds"]:
            print(f"  {rd['date']} 第 {rd['seq']} 輪：" + "、".join(f"{d['users'][u]['name']}→{d['animals'][a]['name']}" for t, u, a in r["plan"] if t == rd["id"]))
        print("  沒排到：", {d["animals"][a]["name"]: why for a, why in r["unscheduled"].items()}, " 最值得問的規則：", best_question(d))
