from uuid import uuid4

from app.scheduling import GOALS
from tests.conftest import as_user

API, LEAD, JIE, VET = "/api/v1", as_user(1), as_user(3), as_user(7)


def basis(client, id_=1, who=LEAD):
    r = client.get(f"{API}/schedules/{id_}/basis", headers=who)
    r.raise_for_status()
    return r.json()


def replan(client):
    r = client.post(f"{API}/schedules", headers=LEAD)
    r.raise_for_status()
    return r.json()


def say(client, text):
    client.post(f"{API}/reports", headers=JIE, json={"client_id": str(uuid4()), "text": text}).raise_for_status()


def test_basis_matches_the_schedule(client):
    b, s = basis(client), client.get(f"{API}/schedules/1", headers=LEAD).json()
    picked = {(c["round_id"], c["user_name"], d["name"]) for d in b["dogs"] for c in d["cells"] if c["user_name"]}
    assert picked == {(a["round_id"], a["user_name"], a["animal_name"]) for a in s["assignments"]}
    for d in b["dogs"]:
        assert all(c["options"] > 0 for c in d["cells"] if c["user_name"]), d["name"]
        assert d["scheduled"] or d["reasons"], d["name"]
    assert b["solver"]["choices"] == sum(c["options"] for d in b["dogs"] for c in d["cells"])
    assert next(g for g in b["goals"] if g["key"] == "long_waiters_first")["result"].startswith("小黑 1/9 09:30")
    assert [g["key"] for g in b["goals"]] == ["longest_wait_unwalked", "dogs_out", "corridor_clears", "long_waiters_first", "fewest_changes"]
    assert [g["proven"] for g in b["goals"]] == [True] * 4 + [None] and len(b["checks"]) == 7
    assert b["changes"] == []


def test_every_empty_cell_says_why(client):
    dogs = {d["name"]: d for d in basis(client)["dogs"]}
    for d in dogs.values():
        assert all((c["why_not"] is None) == (c["user_name"] is not None) for c in d["cells"]), d["name"]
    assert {c["why_not"] for c in dogs["豆豆"]["cells"]} == {"暫停出門"}
    assert dogs["阿福"]["cells"][1]["why_not"] == "資深志工不在"
    kuro = next(i for i, c in enumerate(dogs["小黑"]["cells"]) if c["user_name"])
    assert dogs["小黑"]["cells"][kuro ^ 1]["why_not"] == "一天出門一次，已排 09:30"


def test_reasons_are_facts(client):
    dogs = {d["name"]: d for d in basis(client)["dogs"]}
    assert "要布丁陪，兩隻排在同一輪" in dogs["小黑"]["reasons"]
    assert dogs["豆豆"]["reasons"] == ["這次不出門：暫停出門"] and dogs["豆豆"]["paused"]
    assert dogs["黑妞"]["senior_only"]
    assert list(dogs)[0] == "小黑", "等最久的在前"


def test_changes_after_scheduling_are_listed_until_replanned(client):
    say(client, "旺財跟大雄剛剛差點打起來")
    say(client, "阿財今天有拉稀")
    client.put(f"{API}/shifts/2/2027-01-09", headers=LEAD, json={"start": "09:00", "end": "10:30", "absent": True}).raise_for_status()
    old = basis(client)
    assert {"新的規則：旺財和大雄不能碰面", "阿財暫停出門：拉稀，等獸醫看", "妞妞暫停出門：和阿財同籠，等獸醫看", "1/9 小美沒來"} == set(old["changes"])
    assert not any(r["text"] == "旺財和大雄不能碰面" for r in old["rules"]), "舊班表留著當時的資料"

    new = basis(client, replan(client)["id"])
    rule = next(r for r in new["rules"] if r["text"] == "旺財和大雄不能碰面")
    assert new["changes"] == [] and rule["sources"][0]["quote"] == "旺財跟大雄剛剛差點打起來"
    assert new["goals"][-1]["key"] == "fewest_changes"


def test_only_lead(client):
    assert client.get(f"{API}/schedules/1/basis", headers=VET).status_code == 403
    assert client.get(f"{API}/schedules/99/basis", headers=LEAD).status_code == 404


def test_lead_can_reorder_goals_but_not_drop_them(client):
    client.put(f"{API}/shifts/2/2027-01-09", headers=LEAD, json={"start": "09:00", "end": "10:30", "absent": True}).raise_for_status()
    first = list(GOALS)
    keep_first = ["fewest_changes", *first[:-1]]
    bad = [first[:-1], [*first, "dogs_out"], [*first[:-1], "ignore_health"]]
    assert [client.post(f"{API}/schedules", headers=LEAD, json={"goal_order": b}).status_code for b in bad] == [422] * 3

    normal = basis(client, replan(client)["id"])
    r = client.post(f"{API}/schedules", headers=LEAD, json={"goal_order": keep_first}).json()
    mine = basis(client, r["id"])
    assert r["status"] == "draft" and r["violations"] == [], "換順序也一定守規則，也不會自動發布"
    assert [g["key"] for g in mine["goals"]] == keep_first
    assert kept(mine) >= kept(normal)
    assert basis(client, replan(client)["id"])["goal_order"] == keep_first, "再重排時沿用"
    assert basis(client)["goal_order"] == first, "已發布的班表不受影響"


def kept(b):
    return int(next(g for g in b["goals"] if g["key"] == "fewest_changes")["result"].split("保留 ")[1].split()[0])
