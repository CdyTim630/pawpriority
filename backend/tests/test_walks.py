"""一週班表、放風單、出門和回籠。"""
import pytest

from app.db import SessionLocal
from app.models import Animal
from tests.conftest import as_user
from tests.test_schedule import AN, API, JIE, LEAD, MEI, VET, YU, add_rule, board, db, my_tasks, pause, publish, replan  # noqa: F401


def sheet(client, who=MEI):
    r = client.get(f"{API}/walk-sheet", headers=who)
    assert r.status_code == 200, r.text
    return r.json()


def rows(client, who=MEI):
    return {(r["round_id"], x["task"]["animal"]["id"]): x for r in sheet(client, who)["rounds"] for x in r["rows"]}


def tick(client, who, round_id, animal_id, state):
    return client.put(f"{API}/me/walks/{round_id}", headers=who, json={"animal_id": animal_id, "state": state})


def first(client, who):
    """我今天第一隻可以出門的狗。"""
    return next((t, k["animal"]["id"]) for t, k in my_tasks(client, who).items() if k and k["out_status"] == "ready")


def last_walk(animal_id):
    with SessionLocal() as s:
        return str(s.get(Animal, animal_id).last_walk)


# --- 一週班表 ---
def test_week_separates_not_planned_from_not_assigned(client):
    mine = client.get(f"{API}/me/assignments", headers=JIE).json()
    assert [s["date"] for s in mine["shifts"]] == ["2027-01-09", "2027-01-13"]
    assert mine["scheduled_days"] == ["2027-01-09", "2027-01-10"], "1/13 說好會來，但還沒排狗"


# --- 放風單 ---
def test_sheet_is_today_only_and_marks_mine(client):
    s = sheet(client)
    assert {r["date"] for r in s["rounds"]} == {"2027-01-09"}
    assert [r["seq"] for r in s["rounds"]] == [1, 2, 3, 4]
    everyone = [x for r in s["rounds"] for x in r["rows"]]
    plan = [a for a in board(client)["published"]["assignments"] if a["round_id"] in {r["round_id"] for r in s["rounds"]}]
    assert len(everyone) == len(plan) > 0
    assert {x["user_name"] for x in everyone if x["mine"]} == {"小美"}
    assert all(x["task"]["walk"] == "waiting" for x in everyone)
    assert {a["name"] for a in s["paused"]} == {d["name"] for d in board(client)["dogs"] if d["paused"]}


def test_out_and_back(client):
    t, a = first(client, MEI)
    before = last_walk(a)
    assert tick(client, MEI, t, a, "out").status_code == 204
    assert rows(client, JIE)[t, a]["task"]["walk"] == "out", "其他志工也看得到"
    assert last_walk(a) == before, "還沒回來不算走完"
    assert tick(client, MEI, t, a, "out").status_code == 204, "重送沒關係"
    assert tick(client, MEI, t, a, "back").status_code == 204
    assert my_tasks(client, MEI)[t]["out_text"] == "已回籠"
    assert last_walk(a) == "2027-01-09"
    assert next(d for d in board(client)["dogs"] if d["id"] == a)["wait_days"] == 0


def test_undo_restores_everything(client):
    t, a = first(client, MEI)
    before = last_walk(a)
    for state in ("out", "back", "out", "waiting"):
        assert tick(client, MEI, t, a, state).status_code == 204
    assert last_walk(a) == before
    assert rows(client)[t, a]["task"]["walk"] == "waiting"
    assert not next(r for r in board(client)["rounds"] if r["id"] == t)["locked"]


def test_wrong_ticks_are_refused(client):
    t, a = first(client, MEI)
    assert tick(client, MEI, t, a, "back").status_code == 409, "沒出門不能回籠"
    assert tick(client, JIE, t, a, "out").status_code == 409, "不是我帶的"
    assert tick(client, MEI, t, 12 if a != 12 else 11, "out").status_code == 409, "畫面上的狗已經不是這一隻"
    assert tick(client, LEAD, t, a, "out").status_code == tick(client, VET, t, a, "out").status_code == 403
    assert client.get(f"{API}/walk-sheet", headers=LEAD).status_code == 403
    tomorrow = next((k, x["animal"]["id"]) for k, x in my_tasks(client, AN).items() if x and k in (3, 4, 7, 8))
    assert "不是今天" in tick(client, AN, *tomorrow, "out").json()["detail"]


def test_one_dog_at_a_time(client):
    today = [(t, k["animal"]["id"]) for t, k in my_tasks(client, JIE).items() if k and t in (1, 2)]
    assert len(today) == 2
    assert tick(client, JIE, *today[0], "out").status_code == 204
    r = tick(client, JIE, *today[1], "out")
    assert r.status_code == 409 and "回籠" in r.json()["detail"]


def test_paused_dog_cannot_go_out_and_comes_back_if_outside(client, db):
    t, a = first(client, MEI)
    pause(db, a)
    assert "先不要帶出門" in tick(client, MEI, t, a, "out").json()["detail"]
    t, a = first(client, JIE)
    tick(client, JIE, t, a, "out").raise_for_status()
    pause(db, a)
    card = my_tasks(client, JIE)[t]
    assert (card["out_status"], card["out_text"]) == ("health_hold", "先帶回籠，等帶班者通知")
    assert tick(client, JIE, t, a, "back").status_code == 204, "暫停了也要能回籠"


def test_partner_note_follows_the_lead_dog(client):
    follow = next(((t, a), x) for (t, a), x in rows(client).items() if any("先走（" in n["text"] for n in x["task"]["notes"]))
    (t, a), row = follow
    text = next(n["text"] for n in row["task"]["notes"] if "先走（" in n["text"])
    lead_name = text.removeprefix("等").split("先走")[0]
    (lt, la), lead = next(((k, x) for k, x in rows(client).items() if k[0] == t and x["task"]["animal"]["name"] == lead_name))
    who = {"小美": MEI, "阿傑": JIE, "小安": AN, "小宇": YU}[lead["user_name"]]
    tick(client, who, lt, la, "out").raise_for_status()
    assert any(n["text"].startswith(f"{lead_name}已出門") for n in rows(client)[t, a]["task"]["notes"])


def test_started_round_is_locked_against_replanning(client):
    t, a = first(client, JIE)
    old = {(x["round_id"], x["user_id"], x["animal_id"]) for x in board(client)["published"]["assignments"] if x["round_id"] == t}
    stale = replan(client)
    tick(client, JIE, t, a, "out").raise_for_status()
    assert next(r for r in board(client)["rounds"] if r["id"] == t)["locked"]
    client.put(f"{API}/shifts/2/2027-01-09", headers=LEAD, json={"start": "09:00", "end": "10:30", "absent": True}).raise_for_status()
    new = replan(client)
    assert {(x["round_id"], x["user_id"], x["animal_id"]) for x in new["assignments"] if x["round_id"] == t} == old
    assert publish(client, stale["id"]).status_code == 409
    assert publish(client, new["id"]).status_code == 200
    assert rows(client, JIE)[t, a]["task"]["walk"] == "out", "重新發布後，出門中的狀態還在"


@pytest.mark.parametrize("state", ["out", "back"])
def test_walks_alone_do_not_ask_for_replanning(client, state):
    t, a = first(client, JIE)
    tick(client, JIE, t, a, "out").raise_for_status()
    if state == "back":
        tick(client, JIE, t, a, "back").raise_for_status()
    now = board(client)["published"]
    assert now["changes"] == now["violations"] == []
