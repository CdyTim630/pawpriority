from uuid import uuid4

import pytest
from sqlalchemy import select

from app import ai
from app import scheduling as sch
from app.models import AuditLog, EmergencyAlert, HealthEvent
from tests.test_reports import Fake, cases, count, fact, model, send  # noqa: F401
from tests.test_schedule import AN, API, JIE, LEAD, MEI, VET, board, db, my_tasks  # noqa: F401


def press(client, who=AN, dog=None, client_id=None, **kw):
    r = client.post(f"{API}/emergencies", headers=who, json={"client_id": str(client_id or uuid4()), "animal_id": dog} | kw)
    assert r.status_code == 201, r.text
    return r.json()


def waiting(client):
    r = client.get(f"{API}/emergencies", headers=LEAD, params={"acked": False})
    assert r.status_code == 200, r.text
    return r.json()


def ack(client, id_, who=LEAD):
    return client.post(f"{API}/emergencies/{id_}/ack", headers=who)


def more(client, alert, text, who=AN, hint=None):
    """補充急件。"""
    body = {"client_id": str(uuid4()), "text": text, "animal_hint_id": hint, "emergency_id": alert["id"]}
    r = client.post(f"{API}/reports", headers=who, json=body)
    assert r.status_code == 202, r.text
    return client.get(f"{API}/reports/{r.json()['id']}", headers=who).json()


@pytest.fixture
def no_ai(monkeypatch):
    def broken():
        raise AssertionError("急件不可以呼叫 AI")

    monkeypatch.setattr(ai, "provider", broken)


def test_press_opens_red_case_pauses_and_alerts_without_ai(client, db, no_ai):
    out = press(client, dog=5)
    [case] = cases(db, 5)
    assert (case.level, case.symptoms, case.status) == ("red", [], "waiting") and 5 in sch.paused_ids(db)
    [alert] = waiting(client)
    assert alert["id"] == out["id"] and alert["animal"] == {"id": 5, "shelter_no": "1150207-M-001", "name": "大雄", "cage": "A3"}
    assert alert["user_names"] == ["小安"] and alert["symptoms"] == [] and alert["acked_at"] is None
    assert any("大雄" in v for v in board(client)["published"]["violations"]), "班表要提示重排"


def test_ack_reaches_the_volunteer(client, db):
    out = press(client, dog=5)
    assert client.get(f"{API}/emergencies/{out['id']}", headers=AN).json()["acked_by_name"] is None
    assert ack(client, out["id"]).status_code == 200
    seen = client.get(f"{API}/emergencies/{out['id']}", headers=AN).json()
    assert seen["acked_by_name"] == "阿芳" and seen["acked_at"]
    assert waiting(client) == []
    ack(client, out["id"])
    assert len(list(db.scalars(select(AuditLog).where(AuditLog.action == "emergency.ack")))) == 1, "重按不重複記"


def test_resend_is_one_alert(client, db):
    key = uuid4()
    assert press(client, dog=5, client_id=key)["id"] == press(client, dog=5, client_id=key)["id"]
    assert count(db, EmergencyAlert) == 1 and len(cases(db, 5)) == 1
    r = client.post(f"{API}/emergencies", headers=JIE, json={"client_id": str(key)})
    assert r.status_code == 409


def test_two_people_same_dog_is_one_row_and_one_ack(client):
    a, b = press(client, dog=5), press(client, who=JIE, dog=5)
    [row] = waiting(client)
    assert row["user_names"] == ["小安", "阿傑"]
    ack(client, row["id"])
    for x, who in ((a, AN), (b, JIE)):
        assert client.get(f"{API}/emergencies/{x['id']}", headers=who).json()["acked_by_name"] == "阿芳"


def test_dog_can_be_chosen_later(client, db):
    key = uuid4()
    first = press(client, client_id=key)
    assert first["animal"] is None and waiting(client)[0]["animal"] is None
    before = sch.paused_ids(db)
    db.rollback()
    second = press(client, dog=5, client_id=key)
    assert second["id"] == first["id"] and second["animal"]["name"] == "大雄"
    assert sch.paused_ids(db) == before | {5} and count(db, EmergencyAlert) == 1
    third = press(client, dog=4, client_id=key)
    assert third["animal"]["name"] == "大雄" and not cases(db, 4), "選過就不會換，換狗要另開一筆"


def test_choosing_after_ack_alerts_again(client):
    key = uuid4()
    ack(client, press(client, client_id=key)["id"])
    press(client, dog=5, client_id=key)
    assert [a["animal"]["name"] for a in waiting(client)] == ["大雄"]


def test_choosing_a_dog_with_open_case_merges(client, db):
    key = uuid4()
    out = press(client, client_id=key, note="倒在地上")
    n = count(db, HealthEvent)
    press(client, dog=8, client_id=key)  # 豆豆本來就有案件
    [case] = cases(db, 8)
    assert case.level == "red" and case.report_quotes[-1] == "倒在地上"
    assert count(db, HealthEvent) == n - 1, "不能留下沒有狗的空案件"
    assert client.get(f"{API}/emergencies/{out['id']}", headers=AN).json()["animal"]["name"] == "豆豆"


def test_unknown_dog_id_is_still_accepted(client):
    assert press(client, dog=999)["animal"] is None and len(waiting(client)) == 1


def test_small_wound_never_lowers_level(client, db, model):
    out = press(client, dog=4)
    model(fact(4, "health", "有一點擦傷", symptom="small_wound"))
    r = more(client, out, "有一點擦傷", hint=4)
    [case] = cases(db, 4)
    assert case.level == "red" and case.symptoms == ["small_wound"] and case.report_quotes == ["有一點擦傷"]
    assert r["emergency"] and r["alert"]["id"] == out["id"]
    assert waiting(client)[0]["symptoms"] == ["小傷口、擦傷"]


def test_supplement_shows_at_once_even_if_ai_is_down(client, db, model):
    out = press(client, dog=4)
    model(raw="壞掉的 JSON")
    r = more(client, out, "有一點擦傷")
    assert r["ai_status"] == "needs_human"
    assert waiting(client)[0]["quotes"] == ["有一點擦傷"] and cases(db, 4)[0].level == "red"


def test_supplement_can_name_the_dog(client, db, model):
    out = press(client)
    model(fact(5, "health", "大雄好像吃到老鼠藥", symptom="poison"))
    more(client, out, "大雄好像吃到老鼠藥")
    [case] = cases(db, 5)
    assert case.level == "red" and case.report_quotes == ["大雄好像吃到老鼠藥"]
    assert waiting(client)[0]["animal"]["name"] == "大雄"


def test_supplement_without_dog_stays_in_the_same_case(client, db, model):
    out = press(client)
    n = count(db, HealthEvent)
    model(fact(None, "health", "一直抽", symptom="seizure"))
    r = more(client, out, "一直抽")
    assert count(db, HealthEvent) == n and r["ai_status"] == "done" and r["alert"]["animal_id"] is None
    assert waiting(client)[0]["symptoms"] == ["抽搐中"]


def test_supplement_after_ack_alerts_again(client, model):
    out = press(client, dog=4)
    ack(client, out["id"])
    model(fact(4, "health", "有一點擦傷", symptom="small_wound"))
    more(client, out, "有一點擦傷", hint=4)
    [row] = waiting(client)
    assert row["quotes"] == ["有一點擦傷"]


def test_urgent_report_points_to_the_alert(client):
    r = send(client, "大雄剛剛好像吃到老鼠藥")
    assert r["emergency"] and r["alert"]["animal_id"] == 5
    again = send(client, "大雄剛剛好像吃到老鼠藥", who=AN)
    assert again["alert"]["id"] == r["alert"]["id"] == waiting(client)[0]["id"]
    assert send(client, "阿財今天有拉稀")["alert"] is None


def test_roles(client):
    out = press(client, dog=5)
    for who in (LEAD, VET):
        assert client.post(f"{API}/emergencies", headers=who, json={"client_id": str(uuid4())}).status_code == 403
    for who in (AN, VET):
        assert client.get(f"{API}/emergencies", headers=who).status_code == 403 and ack(client, out["id"], who).status_code == 403
    assert client.get(f"{API}/emergencies/999", headers=AN).status_code == ack(client, 999).status_code == 404


def test_timeline_says_emergency(client):
    press(client, dog=5)
    titles = [e["title"] for e in client.get(f"{API}/animals/5", headers=LEAD).json()["timeline"]]
    assert "暫停出門：急件，還沒說明" in titles


def test_withdraw_closes_the_case_and_tells_the_lead(client, db, no_ai):
    out = press(client)
    ack(client, out["id"])
    r = client.post(f"{API}/emergencies/{out['id']}/withdraw", headers=AN)
    assert r.status_code == 200 and r.json()["withdrawn"], r.text
    [seen] = waiting(client)
    assert seen["withdrawn"] and seen["user_names"] == ["小安"], "帶班者按過知道了，也要再看到是按錯"
    assert client.get(f"{API}/cases", headers=VET).json()["open"] and all(c["id"] != db.get(EmergencyAlert, out["id"]).health_event_id for c in client.get(f"{API}/cases", headers=VET).json()["open"])
    assert client.post(f"{API}/emergencies/{out['id']}/withdraw", headers=AN).status_code == 200, "重送不出錯"
    ack(client, out["id"])
    assert waiting(client) == []


def test_withdraw_needs_the_same_person_and_no_dog(client, db):
    out = press(client)
    assert client.post(f"{API}/emergencies/{out['id']}/withdraw", headers=JIE).status_code == 403
    assert client.post(f"{API}/emergencies/{out['id']}/withdraw", headers=LEAD).status_code == 403
    picked = press(client, dog=5)
    r = client.post(f"{API}/emergencies/{picked['id']}/withdraw", headers=AN)
    assert r.status_code == 409 and 5 in sch.paused_ids(db), "暫停只有獸醫能解除"
    more(client, out, "牠在喘")
    assert client.post(f"{API}/emergencies/{out['id']}/withdraw", headers=AN).status_code == 409
