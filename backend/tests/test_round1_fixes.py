"""AI 聽錯了、暫停原因、出門前注意事項、和一隻一隻排的比較。"""
from uuid import uuid4

import pytest

from app import scheduling as sch
from app.db import SessionLocal
from app.models import Rule

FANG, MEI, JIE, AN, VET = 1, 2, 3, 4, 7


def me(i):
    return {"X-Demo-User": str(i)}


def say(client, who, text, hint=None):
    r = client.post("/api/v1/reports", headers=me(who), json={"client_id": str(uuid4()), "text": text, "animal_hint_id": hint})
    return client.get(f"/api/v1/reports/{r.json()['id']}", headers=me(who)).json()


def board(client):
    return client.get("/api/v1/schedules", headers=me(FANG)).json()


def dispute(client, who, report_id):
    return client.post(f"/api/v1/reports/{report_id}/dispute", headers=me(who))


# --- AI 聽錯了 ---
def test_dispute_tells_lead_and_vet_but_keeps_the_pause(client):
    r = say(client, JIE, "阿財今天有拉稀")
    got = dispute(client, JIE, r["id"]).json()
    assert got["disputed"] and got["ai_status"] == "needs_human" and got["question"] is None
    assert "繼續暫停" in got["results"][-1]["text"]
    paused = {a["id"] for a in client.get("/api/v1/bootstrap", headers=me(JIE)).json()["animals"] if a["paused"]}
    assert {9, 10} <= paused, "只有獸醫能解除"
    unclear = client.get("/api/v1/inbox", headers=me(FANG)).json()["unclear"]
    assert [(u["report_id"], u["disputed"]) for u in unclear if u["report_id"] == r["id"]] == [(r["id"], True)]
    case = next(c for c in client.get("/api/v1/cases", headers=me(VET)).json()["open"] if c["animal"]["name"] == "阿財")
    log = client.get(f"/api/v1/cases/{case['id']}", headers=me(VET)).json()["entries"]
    assert any(e["kind"] == "dispute" and e["user_name"] == "阿傑" for e in log)
    assert case["line"] != "說 AI 聽錯了上面這句，請直接問本人"


def test_dispute_keeps_a_held_rule_until_the_lead_decides(client):
    r = say(client, JIE, "旺財跟大雄剛剛差點打起來")
    dispute(client, JIE, r["id"])
    with SessionLocal() as db:
        assert [x.status for x in db.query(Rule).filter(Rule.type == "conflict", Rule.source == "report") if {x.animal_id, x.with_id} == {5, 12}] == ["held"]


def test_only_the_author_can_dispute_and_twice_is_once(client):
    r = say(client, JIE, "阿財今天有拉稀")
    assert dispute(client, AN, r["id"]).status_code == 404
    assert dispute(client, FANG, r["id"]).status_code == 403
    a, b = dispute(client, JIE, r["id"]).json(), dispute(client, JIE, r["id"]).json()
    assert a["results"] == b["results"]


# --- 暫停原因 ---
def test_board_says_why_a_dog_is_paused(client):
    assert {u["animal_name"]: u["reason_text"] for u in board(client)["published"]["unscheduled"]} == {"豆豆": "咳嗽，等獸醫看"}
    say(client, JIE, "阿財今天有拉稀")
    assert "妞妞暫停出門：和阿財同籠，等獸醫看" in board(client)["published"]["changes"]
    client.post("/api/v1/schedules", headers=me(FANG))
    why = {u["animal_name"]: u["reason_text"] for u in board(client)["draft"]["unscheduled"]}
    assert why["阿財"] == "拉稀，等獸醫看" and why["妞妞"] == "和阿財同籠，等獸醫看"


def test_cagemate_card_gives_a_reason_not_a_quote(client):
    card = next(x for x in say(client, JIE, "阿財今天有拉稀")["results"] if "妞妞" in x["text"])
    assert (card["quote"], card["because"], card["animal_ids"]) == ("", "和阿財同籠，怕傳染", [10])


def test_question_names_the_dog_that_would_benefit(client):
    client.put("/api/v1/shifts/2/2027-01-09", headers=me(FANG), json={"start": "09:00", "end": "10:30", "absent": True})
    client.post("/api/v1/schedules", headers=me(FANG))
    q = board(client)["question"]
    assert q is None or "最久的那隻" not in q["why"]


# --- 獸醫 ---
def test_vet_sees_who_the_patient_is_and_the_emergency(client):
    client.post("/api/v1/emergencies", headers=me(AN), json={"client_id": str(uuid4()), "animal_id": 5})
    c = client.get("/api/v1/cases", headers=me(VET)).json()["open"][0]
    assert c["animal"]["name"] == "大雄" and c["animal"]["weight_kg"] > 0 and c["animal"]["age"] > 0 and c["animal"]["sex"] in "FM"
    assert (c["alerted_at"], c["reporters"], c["see_within_min"]) == ("09:00", ["小安"], 0)


def test_lead_can_follow_an_emergency_after_taking_it(client):
    a = client.post("/api/v1/emergencies", headers=me(AN), json={"client_id": str(uuid4()), "animal_id": 5}).json()
    client.post(f"/api/v1/emergencies/{a['id']}/ack", headers=me(FANG))
    [now] = client.get("/api/v1/emergencies?acked=true", headers=me(FANG)).json()
    assert (now["case_status"], now["acked_by_name"]) == ("waiting", "阿芳")
    case = client.get("/api/v1/cases", headers=me(VET)).json()["open"][0]["id"]
    client.patch(f"/api/v1/cases/{case}", headers=me(VET), json={"status": "in_care"})
    assert client.get("/api/v1/emergencies?acked=true", headers=me(FANG)).json()[0]["case_status"] == "in_care"


# --- 出門前注意事項 ---
def test_care_lists_every_rule_in_force(client):
    care = client.get("/api/v1/animals/2/care", headers=me(JIE)).json()
    assert care["paused"] is None
    assert [n["text"] for n in care["notes"]] == ["要先走，讓小黑跟上", "不能和大雄碰面"]
    assert client.get("/api/v1/animals/8/care", headers=me(JIE)).json()["paused"] == "咳嗽，等獸醫看"
    assert client.get("/api/v1/animals/4/care", headers=me(JIE)).json()["notes"] == [], "還沒確認的不列"
    assert client.get("/api/v1/animals/99/care", headers=me(JIE)).status_code == 404


# --- 和一隻一隻排的比較 ---
@pytest.mark.parametrize("gone", [set(), {2}, {2, 5}])
def test_one_by_one_obeys_the_rules_and_never_beats_the_solver(client, gone):
    with SessionLocal() as db:
        p = sch.load_problem(db)
        p.present = {t: us - gone for t, us in p.present.items()}
        hand, best = sch.one_by_one(p), sch.solve(p).plan
        assert sch.violations(p, hand) == []
        a, b = sch.score(p, hand), sch.score(p, best)
        assert (b[1], -b[0], b[2]) <= (a[1], -a[0], a[2])
