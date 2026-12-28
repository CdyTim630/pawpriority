import json
from datetime import datetime

import pytest
from sqlalchemy import select

from app import scheduling as sch
from app import seed
from app.config import settings
from app.db import SessionLocal
from app.models import Assignment, AuditLog, HealthEvent, Rule, Schedule
from tests.conftest import as_user

LEAD, MEI, JIE, AN, LING, YU, VET = as_user(1), as_user(2), as_user(3), as_user(4), as_user(5), as_user(6), as_user(7)
API = "/api/v1"
EXPECTED = json.loads((settings.mock_dir / "expected.json").read_text(encoding="utf-8"))["schedules"]


@pytest.fixture
def db(client):
    with SessionLocal() as s:
        yield s


def pause(db, animal_id):
    db.add(HealthEvent(animal_id=animal_id, symptoms=["diarrhea"], level="green", infectious=True, status="waiting",
                       opened_at=seed.demo_now(), report_quotes=[]))
    db.commit()


def add_rule(db, **kw):
    db.add(Rule(**{"status": "held", "source": "report"} | kw))
    db.commit()


def write_plan(db, plan):
    """直接改已發布的班表，做出正常流程很難碰到的情況。"""
    s = sch.published(db)
    for a in db.scalars(select(Assignment).where(Assignment.schedule_id == s.id)):
        db.delete(a)
    db.flush()
    db.add_all(Assignment(schedule_id=s.id, round_id=t, user_id=u, animal_id=a) for t, u, a in plan)
    db.commit()


def board(client):
    return client.get(f"{API}/schedules", headers=LEAD).json()


def replan(client):
    r = client.post(f"{API}/schedules", headers=LEAD)
    assert r.status_code == 201, r.text
    return r.json()


def publish(client, schedule_id):
    return client.post(f"{API}/schedules/{schedule_id}/publish", headers=LEAD)


def absent(client, round_id, *users):
    """讓這些人不能帶這一輪：前一輪改成晚到，後一輪改成早走，兩輪都不行就是沒來。"""
    b = board(client)
    r = next(r for r in b["rounds"] if r["id"] == round_id)
    for u in users:
        s = next((s for s in b["shifts"] if s["user_id"] == u and s["date"] == r["date"]), None)
        if s is None:
            continue  # 這天本來就沒有班
        start, end = (max(s["start"], "10:30:00"), s["end"]) if r["seq"] == 1 else (s["start"], min(s["end"], "10:15:00"))
        gone = start >= end or not (start <= "09:30:00" and end >= "10:15:00" or start <= "10:30:00" and end >= "11:15:00")
        put_shift(client, u, r["date"], *((s["start"], s["end"], True) if gone else (start, end))).raise_for_status()


def put_shift(client, user, day, start, end, absent=False, who=LEAD):
    return client.put(f"{API}/shifts/{user}/{day}", headers=who, json={"start": start, "end": end, "absent": absent})


def my_tasks(client, who):
    rounds = client.get(f"{API}/me/assignments", headers=who).json()["rounds"]
    return {r["round_id"]: r["task"] for r in rounds}


def names(tasks):
    return {t: k and k["animal"]["name"] for t, k in tasks.items()}


# --- 排班：四個標準情境 ---
@pytest.mark.parametrize("name", EXPECTED)
def test_scenarios_match_expected(db, name):
    if name == "acai_sick":
        pause(db, 9)
        pause(db, 10)
    p = sch.load_problem(db)
    gone = {"no_mei": {2}, "no_seniors": {2, 5}}.get(name, set())
    p.present = {t: us - gone for t, us in p.present.items()}
    got = sch.solve(p)
    assert got.values == EXPECTED[name]["values"]
    assert {str(a): why for a, why in got.unscheduled.items()} == EXPECTED[name]["unscheduled"]
    assert sch.violations(p, got.plan) == []


@pytest.mark.parametrize(("code", "plan"), [
    ("conflict", [(1, 2, 3), (1, 3, 1), (1, 4, 2)]),
    ("no_companion", [(1, 3, 1)]),
    ("needs_senior", [(1, 3, 3)]),
    ("paused", [(1, 3, 8)]),
    ("absent", [(2, 2, 4)]),
    ("two_dogs", [(1, 3, 4), (1, 3, 9)]),
    ("twice_a_day", [(1, 3, 4), (2, 3, 4)]),
])
def test_checker_catches_broken_plans(db, code, plan):
    assert code in {v.code for v in sch.violations(sch.load_problem(db), plan)}


def test_pending_rule_does_not_count(db):
    p = sch.load_problem(db)
    assert 7 not in {r.id for r in p.rules}
    assert sch.violations(p, [(1, 3, 4)]) == [], "小米要小白陪還沒確認，可以單獨出門"


def test_companion_paused_blocks_the_dog_that_needs_it(db):
    pause(db, 2)
    got = sch.solve(sch.load_problem(db))
    assert got.unscheduled[1] == "companion_paused"


def test_nobody_present_is_an_empty_plan_not_an_error(db):
    p = sch.load_problem(db)
    p.present = {t: set() for t in p.present}
    got = sch.solve(p)
    assert got.plan == [] and len(got.unscheduled) == 12


@pytest.mark.parametrize(("gone", "sick"), [({2}, ()), ({6}, ()), (set(), (9, 10))])
def test_replan_changes_as_little_as_possible(db, gone, sick):
    p, old = sch.load_problem(db), sch.plan_of(db, sch.published(db))
    p.present = {t: us - gone if t == 1 else us for t, us in p.present.items()}
    p.paused |= set(sick)
    free, kept = sch.solve(p), sch.solve(p, old)
    assert kept.values == free.values, "少變動不能讓班表變差"
    assert sch.violations(p, kept.plan) == []
    same = len(set(kept.plan) & set(old))
    assert kept.proven["fewest_changes"], "要證明沒有變動更少的排法"
    assert same >= len(set(free.plan) & set(old)) and same >= 5


# --- 鎖住已開始的輪次 ---
def at(monkeypatch, hhmm):
    monkeypatch.setattr(seed, "demo_now", lambda: datetime.fromisoformat(f"2027-01-09T{hhmm}:00+08:00"))


def test_started_round_is_kept_when_replanning(client, db, monkeypatch):
    before = [a for a in board(client)["published"]["assignments"] if a["round_id"] == 1]
    at(monkeypatch, "09:45")
    # 第 1 輪進行中：小美沒來、輪內的狗生病，都不能回頭改第 1 輪
    pause(db, before[0]["animal_id"])
    absent(client, 1, 2)
    absent(client, 2, 3)
    draft = replan(client)
    assert [a["animal_id"] for a in draft["assignments"] if a["round_id"] == 1] == [a["animal_id"] for a in before]
    first, second = ({a["animal_id"] for a in draft["assignments"] if a["round_id"] == t} for t in (1, 2))
    assert not first & second, "第 1 輪出過門的狗，同一天不能再出門"
    assert draft["violations"] == []
    assert publish(client, draft["id"]).status_code == 200


def test_changing_a_started_round_is_a_violation(db, monkeypatch):
    at(monkeypatch, "09:45")
    p = sch.load_problem(db)
    plan = [x for x in sch.plan_of(db, sch.published(db)) if x[0] != 1]
    assert [v.code for v in sch.violations(p, plan)] == ["locked_changed"]


def test_locked_round_counts_towards_corridor(db, monkeypatch):
    write_plan(db, [(1, 2, 3)])  # 阿福在第 1 輪；小黑和牠相剋
    at(monkeypatch, "09:45")
    p = sch.load_problem(db)
    got = sch.solve(p)
    assert got.values["corridor_clears"] == len(sch.corridor_waits(p, got.plan))


# --- 草稿與發布 ---
def test_absent_replan_publish_updates_volunteer(client):
    everyone = {2: MEI, 3: JIE, 4: AN, 5: LING, 6: YU}
    old = {u: names(my_tasks(client, who)) for u, who in everyone.items()}
    assert board(client)["published"]["violations"] == []

    absent(client, 1, 2)
    assert any("小美沒有到場" in v for v in board(client)["published"]["violations"]), "要提示需要重排"

    draft = replan(client)
    assert {u: names(my_tasks(client, who)) for u, who in everyone.items()} == old, "草稿還沒發布，志工看到的不能變"
    assert not any(a["user_id"] == 2 for a in draft["assignments"])
    assert any(a["change"] for a in draft["assignments"])

    assert publish(client, draft["id"]).status_code == 200
    new = {u: names(my_tasks(client, who)) for u, who in everyone.items()}
    for u in everyone:
        assert {t: n for t, n in new[u].items() if n} == {a["round_id"]: a["animal_name"] for a in draft["assignments"] if a["user_id"] == u}
    changed = {u for u in everyone if new[u] != old[u]}
    assert changed - {2}, "要有別的志工接手，而且看得到新任務"
    now = board(client)
    assert now["draft"] is None and now["published"]["id"] == draft["id"] and now["published"]["violations"] == []


def test_diff_accounts_for_every_change(client):
    old = {(a["round_id"], a["animal_id"]): a["user_name"] for a in board(client)["published"]["assignments"]}
    absent(client, 1, 2)
    d = replan(client)
    new = {(a["round_id"], a["animal_id"]): a for a in d["assignments"]}
    assert {(x["round_id"], x["animal_id"]) for x in d["removed"]} == old.keys() - new.keys()
    for key, a in new.items():
        want = "added" if key not in old else "handler" if old[key] != a["user_name"] else None
        assert a["change"] == want
        assert a["previous_user_name"] == (old[key] if want == "handler" else None)


def test_publish_rechecks_rules(client, db):
    draft = replan(client)
    pause(db, draft["assignments"][0]["animal_id"])
    r = publish(client, draft["id"])
    assert r.status_code == 409 and "暫停出門" in r.json()["detail"]["violations"][0]
    assert board(client)["published"]["id"] != draft["id"], "舊班表繼續有效"


def test_only_latest_draft_can_be_published(client):
    first, second = replan(client), replan(client)
    assert publish(client, first["id"]).status_code == 409
    assert publish(client, second["id"]).status_code == 200
    assert publish(client, second["id"]).status_code == 409
    assert publish(client, 999).status_code == 404


def test_history_is_audited(client, db):
    absent(client, 1, 2)
    publish(client, replan(client)["id"])
    last = db.scalars(select(AuditLog).order_by(AuditLog.id.desc()).limit(3)).all()
    assert [x.action for x in last] == ["schedule.publish", "schedule.draft", "shift.edit"]
    assert last[0].before["plan"] and last[0].after["plan"] and last[2].after["absent"] and not last[2].before["absent"]
    assert {s.status for s in db.scalars(select(Schedule))} == {"superseded", "published"}


def test_shift_validation(client):
    codes = [put_shift(client, *x).status_code for x in (
        (2, "2027-01-09", "11:00", "10:00"), (2, "2027-02-01", "09:00", "10:00"), (99, "2027-01-09", "09:00", "10:00"), (7, "2027-01-09", "09:00", "10:00"))]
    assert codes == [422, 422, 404, 404]


@pytest.mark.parametrize("start,end,rounds", [("09:30", "11:15", [1, 2]), ("09:31", "11:15", [2]), ("09:30", "11:14", [1]), ("10:00", "11:00", [])])
def test_only_whole_rounds_inside_the_shift_count(client, start, end, rounds):
    put_shift(client, 5, "2027-01-09", start, end).raise_for_status()  # 阿玲原本這天沒排，直接新增
    assert [r["id"] for r in board(client)["rounds"][:2] if 5 in r["present_ids"]] == rounds
    draft = replan(client)
    assert {a["round_id"] for a in draft["assignments"] if a["user_id"] == 5} <= {*rounds, 7, 8} and draft["violations"] == []


def test_leaving_early_needs_a_replan(client):
    put_shift(client, 4, "2027-01-10", "09:00", "10:30").raise_for_status()
    [bad] = board(client)["published"]["violations"]
    assert "小安只在 09:00–10:30（原本帶" in bad
    draft = replan(client)
    assert not any(a["user_id"] == 4 and a["round_id"] == 4 for a in draft["assignments"])
    mine = client.get(f"{API}/me/assignments", headers=AN).json()
    assert [(s["date"], s["end"]) for s in mine["shifts"]] == [("2027-01-09", "11:30:00"), ("2027-01-10", "10:30:00")]


def test_afternoon_shift_gets_only_afternoon_rounds(client):
    b = board(client)
    start = {r["id"]: r["start"] for r in b["rounds"]}
    mine = [start[a["round_id"]] for a in b["published"]["assignments"] if a["user_id"] == 6]
    assert mine and all(t >= "13:30:00" for t in mine)


def test_lunch_break_clears_the_corridor(db):
    """相剋的狗一隻上午最後一輪、一隻下午第一輪，不用等走道；連著的兩輪才要。"""
    p = sch.load_problem(db)
    pair = next((r.animal_id, r.with_id) for r in p.rules if r.type == "conflict")
    assert (2, 5) not in sch.adjacent(p.rounds) and {(1, 2), (5, 6)} <= set(sch.adjacent(p.rounds))
    assert sch.corridor_waits(p, [(2, 4, pair[0]), (5, 6, pair[1])]) == []
    assert len(sch.corridor_waits(p, [(5, 6, pair[0]), (6, 6, pair[1])])) == 1


# --- 志工的任務卡片 ---
def test_card_text_comes_from_rules(client, db):
    write_plan(db, [(1, 2, 3), (2, 3, 2), (2, 4, 1)])
    kuro = my_tasks(client, AN)[2]
    assert [n["text"] for n in kuro["notes"]] == ["等布丁先走（阿傑帶）", "不能和阿福碰面"]
    assert {n["kind"] for n in my_tasks(client, MEI)[1]["notes"]} == {"avoid", "handler"}
    assert my_tasks(client, JIE)[1] is None, "這一輪沒有排到"
    assert kuro["animal"]["wait_days"] is None


def test_conflicting_dog_waits_until_corridor_is_clear(client, db):
    write_plan(db, [(1, 2, 3), (2, 3, 2), (2, 4, 1)])  # 阿福第 1 輪，小黑第 2 輪
    card = my_tasks(client, AN)[2]
    assert card["out_status"] == "wait_corridor" and "可以出籠" not in card["out_text"]
    assert my_tasks(client, JIE)[2]["out_status"] == "ready", "布丁和阿福沒有相剋，不用等"
    assert my_tasks(client, MEI)[1]["out_status"] == "ready"

    assert client.post(f"{API}/rounds/2/corridor-clear", headers=LEAD).status_code == 409
    for _ in range(2):  # 重複按沒有關係
        assert client.post(f"{API}/rounds/1/corridor-clear", headers=LEAD).status_code == 204
    assert my_tasks(client, AN)[2]["out_text"] == "10:30 可以出籠"
    assert board(client)["published"]["corridor"][0]["cleared"] is True


def test_corridor_clear_survives_republish_only_if_dogs_are_the_same(client, db, monkeypatch):
    write_plan(db, [(1, 2, 3)])
    at(monkeypatch, "09:45")
    s = sch.published(db)
    from app.models import CorridorClear
    db.add(CorridorClear(schedule_id=s.id, round_id=1, cleared_by=1, cleared_at=seed.demo_now()))
    db.commit()
    new = replan(client)
    assert publish(client, new["id"]).status_code == 200
    assert db.get(CorridorClear, (new["id"], 1)) is not None
    monkeypatch.undo()
    db.add(CorridorClear(schedule_id=new["id"], round_id=3, cleared_by=1, cleared_at=seed.demo_now()))
    db.commit()
    absent(client, 3, 3, 4, 5)
    newer = replan(client)
    assert publish(client, newer["id"]).status_code == 200
    assert db.get(CorridorClear, (newer["id"], 3)) is None


def test_sick_dog_card_stops_at_once(client, db):
    task = my_tasks(client, JIE)[1]
    assert task["animal"]["name"] == "布丁" and task["out_status"] == "ready"
    pause(db, 2)
    task = my_tasks(client, JIE)[1]
    assert (task["out_status"], task["out_text"]) == ("health_hold", "先不要帶出門，等帶班者通知")
    kuro = my_tasks(client, AN)[1]
    assert kuro["animal"]["name"] == "小黑" and kuro["out_status"] == "health_hold", "同伴暫停，小黑也不能出門"


def test_new_conflict_stops_both_cards(client, db):
    write_plan(db, [(1, 3, 12), (1, 4, 5)])
    add_rule(db, type="conflict", animal_id=12, with_id=5)
    assert {my_tasks(client, w)[1]["out_status"] for w in (JIE, AN)} == {"hold"}


def test_card_stops_even_after_round_started(client, db, monkeypatch):
    at(monkeypatch, "09:45")
    pause(db, 2)
    assert my_tasks(client, JIE)[1]["out_status"] == "health_hold"


def test_absent_volunteer_sees_it(client):
    absent(client, 1, 3)
    rounds = client.get(f"{API}/me/assignments", headers=JIE).json()["rounds"]
    assert [r["present"] for r in rounds] == [False, True], "只列到班那天自己時段附近的輪次"


# --- 權限 ---
def test_roles(client):
    lead_only = [("GET", "/schedules"), ("POST", "/schedules"), ("GET", "/schedules/1"), ("POST", "/schedules/1/publish"),
                 ("PUT", "/shifts/2/2027-01-09"), ("POST", "/rounds/1/corridor-clear")]
    for method, path in lead_only:
        for who in (JIE, MEI, VET):
            assert client.request(method, API + path, headers=who, json={"start": "09:00", "end": "10:00"}).status_code == 403, path
        assert client.request(method, API + path).status_code == 401
    assert client.get(f"{API}/me/assignments", headers=LEAD).status_code == 403
