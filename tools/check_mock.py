"""檢查 mock 資料互相對得上，並核對四個情境的標準答案。
執行：uv run --with ortools python tools/check_mock.py        （加 --write 會重寫 mock/expected.json）"""
import json
import math
import sys
from datetime import datetime
from reference_scheduler import MOCK, best_question, load, load_all, scenario, solve, violations

TYPES = {"needs", "conflict", "ok", "behavior", "handler", "health"}
BASIS = {"seen", "seen_no", "not_observed", "hearsay"}


def check_refs():
    d = load_all()
    codes = {s["code"] for s in load("triage")["symptoms"]}
    levels = {x["level"] for x in load("triage")["levels"]}
    names = [a["name"] for a in d["animals"].values()]
    assert len(names) == len(set(names)), "狗名重複"
    came = [(a["intake_date"], a["intake_seq"]) for a in d["animals"].values()]
    assert len(came) == len(set(came)) and all(n >= 1 for _, n in came), "同一天的第幾隻重複，收容編號會撞號"
    for a in load("animals")["animals"]:
        assert a["intake_date"] <= a["last_walk"] and a["birth_year"] <= int(a["intake_date"][:4]) and a["weight_kg"] > 0, (a["name"], "身分資料不合理")
    assert all(s["level"] in levels for s in load("triage")["symptoms"])
    for r in d["rules"]:
        assert r["animal_id"] in d["animals"] and (r["with_id"] is None or r["with_id"] in d["animals"]), r
        assert (r["type"] in {"needs", "conflict"}) == (r["with_id"] is not None), r
    for t, us in d["avail"].items():
        assert all(d["users"][u]["role"] == "volunteer" for u in us), t
    for h in load("health_events")["health_events"]:
        assert h["animal_id"] in d["animals"] and set(h["symptoms"]) <= codes, h
    for f in load("triage")["follow_ups"]:
        assert f["symptom"] in codes and all(o["set_symptom"] in codes | {None} for o in f["options"]), f
    us = load("utterances")["utterances"]
    for u in us:
        for f in u["facts"]:
            assert f["quote"] in u["text"], (u["id"], "原句不在回報裡")
            assert f["type"] in TYPES and f["basis"] in BASIS, u["id"]
            assert (f["type"] == "health") == (f["symptom"] is not None), u["id"]
            assert (f["type"] == "handler") == (f["handler"] is not None), u["id"]
            assert f["symptom"] in codes | {None}, u["id"]
            assert f["animal_id"] is None or f["animal_id"] in d["animals"], u["id"]
    print(f"資料對得上：{len(names)} 隻狗、{len(d['rules'])} 條規則、{len(us)} 句回報")


def nearest(now):
    """營業中的排前面，再看直線距離。"""
    h = load("hospitals")
    s = h["shelter"]

    def km(x):
        dx = (x["lng"] - s["lng"]) * 111.32 * math.cos(math.radians(s["lat"]))
        return math.hypot(dx, (x["lat"] - s["lat"]) * 110.57)

    def is_open(x):
        return x["is_24h"] or (now.weekday() not in x["closed_weekdays"] and x["open"] <= now.strftime("%H:%M") < x["close"])

    return [{"id": x["id"], "open_now": is_open(x), "km": round(km(x), 1)} for x in sorted(h["hospitals"], key=lambda x: (not is_open(x), km(x)))]


def check_checker():
    """故意弄壞班表，確認 violations() 真的抓得到。"""
    d = scenario("base")
    good = solve(d)["plan"]
    broken = {
        "相剋同輪": [(1, 2, 3), (1, 3, 1), (1, 4, 2)],
        "沒有同伴": [(1, 3, 1)],
        "需要資深": [(1, 3, 3)],
        "傷病暫停": [(1, 3, 8)],
        "沒有到場": [(2, 2, 4)],
        "帶兩隻": [(1, 3, 4), (1, 3, 9)],
        "同一天出門兩次": [(1, 3, 4), (2, 3, 4)],
    }
    assert violations(d, good) == []
    for why, plan in broken.items():
        assert any(why in v for v in violations(d, plan)), why
    print(f"規則檢查有效：{len(broken)} 種壞班表都抓到")


if __name__ == "__main__":
    check_refs()
    check_checker()
    got = {"_note": "標準答案。班表可以有多種排法，所以只比 values、unscheduled 和違規數 0，不比誰帶誰。", "schedules": {}, "hospitals": {}}
    for name in ("base", "no_mei", "no_seniors", "acai_sick"):
        d = scenario(name)
        r = solve(d)
        assert violations(d, r["plan"]) == [], name
        got["schedules"][name] = {"values": r["values"], "unscheduled": {str(k): v for k, v in r["unscheduled"].items()}, "best_question_rule_id": best_question(d)}
    for t in ("2027-01-09T09:45:00+08:00", "2027-01-08T11:00:00+08:00"):
        got["hospitals"][t] = nearest(datetime.fromisoformat(t))
    path = MOCK / "expected.json"
    if "--write" in sys.argv:
        path.write_text(json.dumps(got, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print("已寫入 expected.json")
    assert json.loads(path.read_text(encoding="utf-8")) == got, "和 expected.json 不同"
    print("四個情境和醫院排序都符合 expected.json")
