import json
from datetime import timedelta
from app.db import SessionLocal

import pytest
from sqlalchemy import select, text

from app import ai, seed, triage
from app import scheduling as sch
from app.ai import summary
from app.ai.facts import BadOutput
from app.cases import arrange
from app.models import AuditLog, HealthEvent
from tests.test_emergencies import ack, press, waiting
from tests.test_reports import cases, fact, model, say, send  # noqa: F401
from tests.test_schedule import AN, API, JIE, LEAD, VET, board, db, my_tasks, publish, replan  # noqa: F401


def listing(client):
    r = client.get(f"{API}/cases", headers=VET)
    assert r.status_code == 200, r.text
    return r.json()


def names(client):
    return [c["animal"] and c["animal"]["name"] for c in listing(client)["open"]]


def case_of(client, name, group="open"):
    return next(c for c in listing(client)[group] if c["animal"] and c["animal"]["name"] == name)


def read(client, id_):
    return client.get(f"{API}/cases/{id_}", headers=VET).json()


def patch(client, id_, who=VET, **body):
    return client.patch(f"{API}/cases/{id_}", headers=who, json=body)


def release(client, id_, who=VET):
    return client.post(f"{API}/cases/{id_}/release", headers=who)


def reorder(client, ids, reason="其他"):
    return client.put(f"{API}/cases/order", headers=VET, json={"case_ids": ids, "reason": reason})


def answer(client, report, text, who=JIE):
    r = client.post(f"{API}/questions/{report['question']['id']}/answer", headers=who, json={"answer": text})
    assert r.status_code == 200, r.text


def three_reports(client):
    say(client, 3)
    acai = say(client, 2)
    say(client, 4)
    return acai


# --- 驗收 ---
def test_order_then_blood_moves_up(client):
    acai = three_reports(client)
    assert names(client) == ["大雄", "豆豆", "阿財", "妞妞", "小米"]
    answer(client, acai, "有")
    assert case_of(client, "阿財")["level"] == "yellow"
    assert names(client) == ["大雄", "阿財", "豆豆", "妞妞", "小米"]


def test_not_released_dogs_stay_out(client, db):
    three_reports(client)
    replan(client)
    draft = board(client)["draft"]
    assert not {a["animal_id"] for a in draft["assignments"]} & {4, 5, 8, 9, 10} and draft["violations"] == []


@pytest.mark.parametrize("who", [AN, LEAD])
def test_only_vet(client, db, who):
    for method, path, body in [
        ("POST", "/cases/1/release", None), ("PATCH", "/cases/1", {"level": "green"}), ("PUT", "/cases/order", {"case_ids": [1], "reason": "其他"}),
        ("DELETE", "/cases/order", None), ("GET", "/cases", None), ("GET", "/cases/1", None), ("POST", "/cases/1/summary", None), ("GET", "/triage", None),
    ]:
        assert client.request(method, f"{API}{path}", headers=who, json=body).status_code == 403, path
    assert 8 in sch.paused_ids(db)


@pytest.mark.parametrize("kw", [{"raw": "壞掉"}, {"raw": '{"sentences": [], "missing": []}'}])
def test_failed_summary_keeps_list_and_order(client, model, kw):
    three_reports(client)
    before = names(client)
    fake = model(**kw)
    fake.summarize = lambda *_: fake.raw
    say_more = listing(client)
    assert [c["animal"]["name"] for c in say_more["open"]] == before
    client.post(f"{API}/demo/reset")
    after = [listing(client), listing(client)][1]["open"]
    assert [(c["summary_state"], c["line"], c["line_by_ai"]) for c in after] == [("failed", "豆豆從早上就一直咳", False)]


# --- 看診與放行 ---
def test_release_flow(client, db):
    doudou = case_of(client, "豆豆")["id"]
    assert release(client, doudou).status_code == 409, "要先看診"
    assert patch(client, doudou, status="in_care").json()["status"] == "in_care"
    before = board(client)["published"]
    out = release(client, doudou).json()
    assert out["status"] == "released" and out["other_case_ids"] == []
    assert 8 not in sch.paused_ids(db) and names(client) == []
    now = board(client)["published"]
    assert now["assignments"] == before["assignments"], "不能自動塞進已發布的班表"
    assert next(u for u in now["unscheduled"] if u["animal_id"] == 8)["reason_text"] == "獸醫已放行，重排後就能排進去"
    replan(client)
    assert 8 in {a["animal_id"] for a in board(client)["draft"]["assignments"]}
    assert release(client, doudou).status_code == 200, "重按不出錯"
    log = db.scalars(select(AuditLog).where(AuditLog.action == "case.release")).all()
    assert len(log) == 1 and log[0].user_id == 7


def test_close_keeps_paused_until_released(client, db):
    id_ = case_of(client, "豆豆")["id"]
    assert patch(client, id_, status="closed_paused").status_code == 409
    patch(client, id_, status="in_care")
    patch(client, id_, status="closed_paused")
    assert names(client) == [] and case_of(client, "豆豆", "closed_paused")["id"] == id_
    assert 8 in sch.paused_ids(db)
    db.rollback()
    assert patch(client, id_, level="red").status_code == 409
    release(client, id_)
    assert 8 not in sch.paused_ids(db)


def test_new_case_after_closing_still_pauses(client, db, model):
    """舊的放行了，新的還沒看，狗不能出門。"""
    id_ = case_of(client, "豆豆")["id"]
    patch(client, id_, status="in_care")
    patch(client, id_, status="closed_paused")
    model(fact(8, "health", "豆豆腳有擦傷", symptom="small_wound"))
    send(client, "豆豆腳有擦傷")
    out = release(client, id_).json()
    assert len(out["other_case_ids"]) == 1 and 8 in sch.paused_ids(db)


def test_cagemate_is_released_separately(client, db):
    say(client, 2)
    acai = case_of(client, "阿財")["id"]
    mate = read(client, acai)["cagemates"]
    assert [(m["animal"]["name"], m["paused"]) for m in mate] == [("妞妞", True)] and mate[0]["case_id"] == case_of(client, "妞妞")["id"]
    patch(client, acai, status="in_care")
    release(client, acai)
    assert sch.paused_ids(db) >= {10} and 9 not in sch.paused_ids(db)


def test_hospital_round_trip(client):
    id_ = case_of(client, "豆豆")["id"]
    assert patch(client, id_, status="at_hospital").status_code == 200
    assert names(client) == ["豆豆"] and release(client, id_).status_code == 409
    assert patch(client, id_, status="in_care").status_code == 200


def test_vet_can_lower_but_new_report_raises_again(client):
    say(client, 4)
    id_ = case_of(client, "大雄")["id"]
    ack(client, waiting(client)[0]["id"])
    assert patch(client, id_, level="green").json()["level"] == "green"
    assert waiting(client) == [], "調低不用通知"
    say(client, 4, who=AN)
    assert case_of(client, "大雄")["level"] == "orange" and len(waiting(client)) == 1


def test_vet_raising_to_urgent_alerts_lead(client):
    patch(client, case_of(client, "豆豆")["id"], level="orange")
    assert waiting(client)[0]["user_names"] == ["林獸醫"]


def test_case_without_dog(client, db):
    press(client)
    case = next(c for c in listing(client)["open"] if c["animal"] is None)
    assert case["line"] == "志工按了急件，還沒說明狀況" and case["summary_state"] == "none"
    patch(client, case["id"], status="in_care")
    assert release(client, case["id"]).status_code == 409
    assert patch(client, case["id"], animal_id=99).status_code == 422
    out = patch(client, case["id"], animal_id=4).json()
    assert out["animal"]["name"] == "小米" and 4 in sch.paused_ids(db)
    assert patch(client, case["id"], animal_id=5).status_code == 409


def test_mistaken_press_can_be_closed(client, db):
    press(client)
    before = sch.paused_ids(db)
    db.rollback()
    id_ = listing(client)["open"][0]["id"]
    patch(client, id_, status="in_care")
    patch(client, id_, status="closed_paused")
    out = listing(client)
    assert id_ not in [c["id"] for c in out["open"] + out["closed_paused"]] and sch.paused_ids(db) == before


# --- 改順序 ---
def test_manual_order_is_kept_and_new_cases_slot_in(client, model):
    say(client, 3)
    say(client, 2)
    ids = {c["animal"]["name"]: c["id"] for c in listing(client)["open"]}
    assert reorder(client, [ids[n] for n in ("小米", "妞妞", "豆豆", "阿財")], "現場看過，有狗比較急").status_code == 204
    out = listing(client)
    assert [c["animal"]["name"] for c in out["open"]] == ["小米", "妞妞", "豆豆", "阿財"]
    assert out["order"] == {"user_name": "林獸醫", "reason": "現場看過，有狗比較急"}
    say(client, 4)
    assert names(client) == ["大雄", "小米", "妞妞", "豆豆", "阿財"], "橙色一律在不急的前面，手動順序不變"
    model(fact(7, "health", "小白在抓癢", symptom="itch"))
    send(client, "小白在抓癢")
    assert [n for n in names(client) if n != "小白"] == ["大雄", "小米", "妞妞", "豆豆", "阿財"]
    client.delete(f"{API}/cases/order", headers=VET)
    assert names(client) == ["大雄", "豆豆", "阿財", "妞妞", "小米", "小白"] and listing(client)["order"] is None


def test_worse_case_leaves_its_manual_place(client):
    acai = say(client, 2)
    ids = {c["animal"]["name"]: c["id"] for c in listing(client)["open"]}
    reorder(client, [ids[n] for n in ("豆豆", "妞妞", "阿財")])
    answer(client, acai, "有")
    assert names(client) == ["阿財", "豆豆", "妞妞"]


def test_reorder_needs_current_list_and_known_reason(client):
    id_ = case_of(client, "豆豆")["id"]
    say(client, 3)
    assert reorder(client, [id_]).status_code == 409
    assert reorder(client, [id_, id_]).status_code == 409
    assert reorder(client, [id_], "看心情").status_code == 422


def test_urgent_is_never_below_less_urgent():
    t = seed.demo_now()
    case = lambda i, level, manual=None: HealthEvent(id=i, animal_id=i, level=level, infectious=False, opened_at=t - timedelta(hours=i), manual_order=manual)  # noqa: E731
    manual = [case(1, "green", 0), case(2, "yellow", 1), case(3, "green", 2)]
    out = arrange([*manual, case(4, "red"), case(5, "orange"), case(6, "yellow")])
    assert [e.id for e in out if e.manual_order is not None] == [1, 2, 3]
    assert [e.id for e in out[:2]] == [4, 5]


# --- 摘要 ---
LINES = ["大雄剛剛好像吃到老鼠藥", "聽小美說牠吐了2次", "有看到血嗎？沒有"]


def raw(*sentences, missing=()):
    return json.dumps({"sentences": [{"text": t, "source": s} for t, s in sentences], "missing": list(missing)}, ensure_ascii=False)


def test_summary_accepts_grounded_sentences():
    got = summary.check(raw(("好像吃到老鼠藥", 1), ("聽說吐了2次", 2), missing=["eating", "eating", "since"]), LINES, "大雄", ["大雄", "小米"])
    assert got.missing == ["eating", "since"]


@pytest.mark.parametrize("bad", [
    ("好像吃到老鼠藥", 4), ("好像吃到老鼠藥", 0),  # 對不回紀錄
    ("吃到老鼠藥", 1),  # 不確定寫成確定
    ("吐了2次", 2),  # 聽說寫成親眼
    ("聽說吐了3次", 2),  # 數字不對
    ("好像吃到老鼠藥，建議催吐", 1), ("好像中毒", 1), ("情況可能很嚴重", 1),  # 建議、病名、輕重
    ("小米好像吃到老鼠藥", 1),  # 別隻狗
    ("好" * 61, 3), ("", 3),
])
def test_summary_rejects(bad):
    with pytest.raises(BadOutput):
        summary.check(raw(bad), LINES, "大雄", ["大雄", "小米"])


def test_summary_points_to_the_record(client, model):
    model(fact(5, "health", "大雄剛剛好像吃到老鼠藥", symptom="poison"))
    press(client, dog=5)
    send(client, "大雄剛剛好像吃到老鼠藥")
    fake = model()
    fake.summarize = lambda lines, name: raw(("好像吃到老鼠藥", 1), missing=["since"])
    id_ = case_of(client, "大雄")["id"]
    out = read(client, id_)
    assert out["summary_state"] == "ready" and out["line_by_ai"] and out["missing"] == ["什麼時候開始"]
    assert out["entries"][out["summary"][0]["source"]]["text"] == "大雄剛剛好像吃到老鼠藥"
    assert "大概幾點吃的" in out["ask_first"]  # 固定要問的，不靠模型
    assert read(client, case_of(client, "豆豆")["id"])["ask_first"] == []
    assert out["entries"][0] | {"at": ""} == {"at": "", "user_name": "小安", "kind": "alert", "text": "按下急件"}


def test_summary_is_asked_once_and_again_after_news(client, monkeypatch):
    asked = []
    real = ai.summarize
    monkeypatch.setattr(ai, "summarize", lambda lines, name, dogs: (asked.append(list(lines)), real(lines, name, dogs))[1])
    acai = say(client, 2)
    for _ in range(3):
        listing(client)
    n = len(asked)
    assert n == 2, "豆豆和阿財各一次；同籠觀察的妞妞不用問"
    answer(client, acai, "沒有")
    listing(client)
    listing(client)
    assert len(asked) == n + 1 and asked[-1] == ["阿財今天有拉稀", "阿財有看到血嗎？沒有"]


def test_retry_after_failure(client, model, monkeypatch):
    fake = model(raw="壞掉")
    fake.summarize = lambda *_: "壞掉"
    id_ = case_of(client, "豆豆")["id"]
    assert read(client, id_)["summary_state"] == "failed"
    fake.summarize = lambda *_: raw(("從早上一直咳", 1))
    assert read(client, id_)["summary_state"] == "failed", "失敗後不會一直自動重試，免得用光額度"
    client.post(f"{API}/cases/{id_}/summary", headers=VET)
    assert read(client, id_)["line"] == "從早上一直咳。"


def test_reason_uses_only_level_infectious_and_wait(client):
    assert case_of(client, "豆豆")["reason"] == "綠級・疑似傳染・等了 1 天 17 小時（1/7 回報）"


def test_triage_table_is_marked_draft(client):
    t = client.get(f"{API}/triage", headers=VET).json()
    assert t["approved_by_vet"] is False and len(t["symptoms"]) == len(triage.symptoms())


def test_waiting_for_ai_does_not_block_database(client, monkeypatch):
    """等 AI 寫摘要時不能佔住資料表，不然還原示範資料和所有畫面都會卡住。"""
    asked = []

    def slow(*_):
        with SessionLocal() as s:
            s.execute(text("SET LOCAL lock_timeout = '500ms'"))
            s.execute(text("LOCK TABLE animals, health_events, users IN ACCESS EXCLUSIVE MODE"))
            asked.append(True)
            s.rollback()
        raise ai.AiFailed("x")

    monkeypatch.setattr(ai, "summarize", slow)
    assert client.get(f"{API}/cases", headers=VET).status_code == 200
    assert client.get(f"{API}/cases/1", headers=VET).status_code == 200
    assert asked


def test_green_goes_to_next_visit_and_is_never_overdue(client):
    """豆豆是綠級，等了快兩天。獸醫週末不在，所以寫排進星期一，不算超時。"""
    c = case_of(client, "豆豆")
    assert (c["see_within_min"], c["see_by"], c["overdue"], c["next_visit"]) == (None, None, False, "排進星期一看診（1/11）")
    assert "等了" in c["reason"]  # 等多久還是要看得到


def test_overdue_only_while_nobody_has_started(client):
    """黃級以上照舊倒數；開始看診就不算。豆豆的案件是前天開的。"""
    c = case_of(client, "豆豆")
    c = patch(client, c["id"], level="yellow").json()
    assert c["overdue"] and c["see_within_min"] == 60 and c["see_by"] and c["next_visit"] is None
    assert patch(client, c["id"], status="in_care").status_code == 200
    assert not case_of(client, "豆豆")["overdue"]


@pytest.mark.parametrize("now, text", [
    ("2027-01-11T08:00", "排進今天看診"), ("2027-01-11T16:59", "排進今天看診"),
    ("2027-01-11T17:00", "排進星期二看診（1/12）"), ("2027-01-08T18:00", "排進星期一看診（1/11）"), ("2027-01-10T23:00", "排進星期一看診（1/11）"),
])
def test_next_visit_day(monkeypatch, now, text):
    from datetime import datetime
    from app import seed, triage
    monkeypatch.setattr(seed, "demo_now", lambda: datetime.fromisoformat(now + ":00+08:00"))
    assert triage.next_visit("green") == text
    assert triage.next_visit("yellow") is None

