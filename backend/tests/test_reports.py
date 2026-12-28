import io
import json
import time
import wave
from uuid import uuid4

import pytest
from sqlalchemy import func, select

from app import ai, seed
from app import scheduling as sch
from app.ai import facts
from app.config import settings
from app.models import AuditLog, EmergencyAlert, EvaluationRequest, HealthEvent, Report, Rule, RuleSource
from tests.test_schedule import AN, API, JIE, LEAD, MEI, VET, board, db, my_tasks, publish, replan  # noqa: F401

UTTERANCES = {u["id"]: u for u in seed.load("utterances")["utterances"]}


class Fake:
    """假的模型。facts 給字串時原樣回傳，用來模擬壞掉的 JSON。"""

    def __init__(self, *facts, delay=0.0, raw=None):
        self.raw = raw if raw is not None else json.dumps({"facts": facts}, ensure_ascii=False)
        self.delay, self.calls = delay, 0

    def parse(self, text, names, hint):
        self.calls += 1
        time.sleep(self.delay)
        return self.raw

    def transcribe(self, wav, dogs, people):
        self.calls += 1
        time.sleep(self.delay)
        return self.raw


def fact(animal_id, type_, quote, *, with_id=None, handler=None, symptom=None, basis="seen"):
    return dict(animal_id=animal_id, type=type_, with_id=with_id, handler=handler, symptom=symptom, basis=basis, quote=quote)


@pytest.fixture
def model(monkeypatch):
    def use(*facts, **kw):
        fake = Fake(*facts, **kw)
        monkeypatch.setattr(ai, "provider", lambda: fake)
        return fake

    return use


def send(client, text, who=JIE, hint=None, client_id=None):
    r = client.post(f"{API}/reports", headers=who, json={"client_id": str(client_id or uuid4()), "text": text, "animal_hint_id": hint})
    assert r.status_code == 202, r.text
    return client.get(f"{API}/reports/{r.json()['id']}", headers=who).json()


def say(client, n, who=JIE):
    return send(client, UTTERANCES[n]["text"], who)


def rules(db):
    db.rollback()
    return {(r.type, r.animal_id, r.with_id): r.status for r in db.scalars(select(Rule).order_by(Rule.id))}


def cases(db, animal_id):
    db.rollback()
    return list(db.scalars(select(HealthEvent).where(HealthEvent.animal_id == animal_id, HealthEvent.released_at.is_(None))))


def count(db, table):
    db.rollback()
    return db.scalar(select(func.count()).select_from(table))


# --- 「回報後的處理」表，一列一個測試 ---
@pytest.mark.parametrize("basis", ["seen", "hearsay"])
def test_health_opens_case_and_pauses(client, db, model, basis):
    model(fact(4, "health", "小米擦傷", symptom="small_wound", basis=basis))
    out = send(client, "小米擦傷")
    [case] = cases(db, 4)
    assert (case.level, case.symptoms, case.status) == ("green", ["small_wound"], "waiting")
    assert 4 in sch.paused_ids(db) and out["ai_status"] == "done" and not out["emergency"]
    assert "已先暫停出門" in out["results"][0]["text"]


def test_second_report_joins_case_and_only_gets_more_urgent(client, db, model):
    model(fact(4, "health", "小米一直吐", symptom="repeated_vomiting"))
    send(client, "小米一直吐")
    model(fact(4, "health", "小米擦傷", symptom="small_wound"))
    out = send(client, "小米擦傷", who=AN)
    [case] = cases(db, 4)
    assert case.level == "yellow" and case.symptoms == ["repeated_vomiting", "small_wound"]
    assert case.report_quotes == ["小米一直吐", "小米擦傷"]
    assert "繼續暫停" in out["results"][0]["text"]


def test_many_symptoms_take_most_urgent(client, db, model):
    model(fact(5, "health", "大雄咳嗽", symptom="cough"), fact(5, "health", "又吐了好幾次", symptom="repeated_vomiting"))
    send(client, "大雄咳嗽又吐了好幾次")
    [case] = cases(db, 5)
    assert case.level == "yellow" and case.infectious


def test_infectious_pauses_cagemates(client, db):
    out = say(client, 2)  # 阿財拉稀，和妞妞同籠
    assert len(cases(db, 9)) == len(cases(db, 10)) == 1
    assert any("妞妞" in r["text"] and "阿財同籠" in (r["because"] or "") for r in out["results"])
    say(client, 2, who=AN)
    assert len(cases(db, 9)) == len(cases(db, 10)) == 1, "重複回報不能再開新案件"


def test_not_infectious_leaves_cagemates(client, db):
    say(client, 3)  # 小米擦傷，和大雄同籠
    assert cases(db, 4) and not cases(db, 5)


@pytest.mark.parametrize(("n", "level"), [(4, "orange"), (5, "red")])
def test_red_orange_is_emergency(client, db, n, level):
    out = say(client, n)
    [case] = cases(db, UTTERANCES[n]["facts"][0]["animal_id"])
    assert out["emergency"] and case.level == level
    assert db.scalar(select(EmergencyAlert.health_event_id)) == case.id
    say(client, n, who=AN)
    assert count(db, EmergencyAlert) == 1, "還沒人看到之前不重複跳警示"


@pytest.mark.parametrize("basis", ["seen", "hearsay"])
def test_conflict_is_held(client, db, model, basis):
    model(fact(12, "conflict", "旺財會咬大雄", with_id=5, basis=basis))
    send(client, "旺財會咬大雄")
    assert rules(db)["conflict", 12, 5] == "held"


@pytest.mark.parametrize("basis", ["seen", "hearsay"])
def test_senior_only_is_held(client, db, model, basis):
    model(fact(12, "handler", "新手不要牽", handler="senior", basis=basis))
    send(client, "旺財新手不要牽")
    assert rules(db)["handler", 12, None] == "held"


def test_loosening_changes_nothing_but_asks_for_evaluation(client, db):
    before = rules(db)
    out = say(client, 10)  # 阿福…誰都能牽了
    assert rules(db) == before
    [ask] = db.scalars(select(EvaluationRequest))
    assert db.get(Rule, ask.rule_id).animal_id == 3 and out["results"][0]["kind"] == "evaluation"
    say(client, 10, who=AN)
    assert count(db, EvaluationRequest) == 1


def test_loosening_without_rule_is_only_recorded(client, db, model):
    model(fact(4, "handler", "誰都能牽", handler="any"))
    send(client, "小米誰都能牽")
    assert count(db, EvaluationRequest) == 0


@pytest.mark.parametrize("basis", ["seen", "hearsay"])
def test_needs_is_pending(client, db, model, basis):
    model(fact(12, "needs", "旺財要布丁陪", with_id=2, basis=basis))
    send(client, "旺財要布丁陪")
    assert rules(db)["needs", 12, 2] == "pending"


@pytest.mark.parametrize("f", [
    fact(4, "ok", "小米", with_id=7), fact(4, "behavior", "小米"),
    fact(4, "health", "小米", symptom="cough", basis="seen_no"), fact(4, "health", "小米", symptom="cough", basis="not_observed"),
    fact(4, "conflict", "小米", with_id=7, basis="seen_no"), fact(4, "conflict", "小米", with_id=7, basis="not_observed"),
    fact(4, "handler", "小米", handler="senior", basis="not_observed"), fact(4, "needs", "小米", with_id=7, basis="seen_no"),
])
def test_everything_else_is_only_recorded(client, db, model, f):
    before = rules(db)
    model(f)
    out = send(client, "小米和小白")
    assert rules(db) == before and not cases(db, 4)
    assert out["ai_status"] == "done" and out["results"][0]["kind"] == "note"


def test_unknown_dog_rule_goes_to_human(client, db, model):
    before = rules(db)
    model(fact(None, "conflict", "那隻黑的會咬小白", with_id=7))
    out = send(client, "那隻黑的會咬小白")
    assert out["ai_status"] == "needs_human" and rules(db) == before


def test_unknown_dog_health_opens_unassigned_case(client, db, model):
    paused = sch.paused_ids(db)
    out = say(client, 9)
    case = db.scalar(select(HealthEvent).where(HealthEvent.animal_id.is_(None)))
    assert out["ai_status"] == "needs_human" and case.level == "yellow" and sch.paused_ids(db) == paused
    model(fact(None, "health", "有一隻在咳", symptom="cough"))
    send(client, "有一隻在咳")
    assert db.scalars(select(HealthEvent.level).where(HealthEvent.animal_id.is_(None))).all() == ["yellow", "yellow"]
    assert replan(client)["violations"] == [], "未指定狗的案件不能讓排班壞掉"


def test_same_rule_only_adds_source(client, db, model):
    n = count(db, Rule)
    model(fact(3, "conflict", "阿福吼小黑", with_id=1))  # 已有：小黑和阿福。順序相反也算同一條
    send(client, "阿福吼小黑")
    assert count(db, Rule) == n and db.scalars(select(RuleSource.rule_id)).all() == [2]
    model(fact(2, "needs", "布丁要小黑陪", with_id=1))  # 已有：小黑要布丁。方向相反是另一條
    send(client, "布丁要小黑陪")
    assert count(db, Rule) == n + 1


# --- 驗收 ---
def test_fight_is_held_then_replanned_apart(client, db):
    assert say(client, 6)["ai_status"] == "done"
    assert rules(db)["conflict", 12, 5] == "held"
    d = replan(client)
    rounds = {a["animal_id"]: a["round_id"] for a in d["assignments"] if a["animal_id"] in (5, 12)}
    assert d["violations"] == [] and (len(rounds) < 2 or rounds[5] != rounds[12])
    assert publish(client, d["id"]).status_code == 200


def test_sick_dog_blocks_card_and_board_at_once(client):
    say(client, 2)
    assert any("阿財" in v for v in board(client)["published"]["violations"])
    d = replan(client)
    assert not {9, 10} & {a["animal_id"] for a in d["assignments"]}


@pytest.mark.parametrize("raw", ["", "不是 JSON", "[]", '{"facts": 1}', "null", '{"facts": [{"animal_id": 9'])
def test_broken_json_needs_human(client, db, model, raw):
    before, fake = rules(db), model(raw=raw)
    out = send(client, "阿財今天有拉稀")
    assert out["ai_status"] == "needs_human" and out["text"] == "阿財今天有拉稀" and fake.calls == 2
    assert rules(db) == before and not cases(db, 9)


def test_timeout_needs_human(client, model, monkeypatch):
    monkeypatch.setattr(ai, "TIMEOUT_S", 0.05)
    model(delay=0.3)
    t = time.monotonic()
    out = send(client, "阿財今天有拉稀")
    assert out["ai_status"] == "needs_human" and out["text"] == "阿財今天有拉稀" and time.monotonic() - t < 1


def test_missing_key_needs_human(client, monkeypatch):
    from app.ai.gemini import GeminiProvider

    monkeypatch.setattr(settings, "gemini_api_key", type(settings.gemini_api_key)(""))
    monkeypatch.setattr(ai, "provider", GeminiProvider)
    assert send(client, "阿財今天有拉稀")["ai_status"] == "needs_human"


# --- 存檔前的檢查 ---
@pytest.mark.parametrize("bad", [
    fact(9, "health", "阿財在吐血", symptom="cough"),  # 引用不在原文
    fact(9, "health", "", symptom="cough"),
    fact(1, "health", "拉稀", symptom="diarrhea"),  # 原文沒有小黑
    fact(99, "health", "拉稀", symptom="diarrhea"),
    fact(9, "health", "拉稀", symptom="cancer"),  # 不在症狀表
    fact(9, "health", "拉稀"),  # 缺症狀
    fact(9, "health", "拉稀", symptom="diarrhea", with_id=4),
    fact(9, "behavior", "拉稀", symptom="diarrhea"),
    fact(9, "conflict", "拉稀", with_id=9),
    fact(9, "handler", "拉稀"),
    fact(9, "treat", "拉稀"),
    fact("9", "health", "拉稀", symptom="diarrhea"),
    fact(9, "health", "拉稀", symptom="diarrhea") | {"level": "green"},
    "阿財",
])
def test_bad_fact_is_dropped_but_safe_ones_still_apply(client, db, model, bad):
    model(bad, fact(4, "health", "小米擦傷", symptom="small_wound"))
    out = send(client, "阿財拉稀，小米擦傷")
    assert out["ai_status"] == "needs_human"
    assert cases(db, 4) and not cases(db, 9)


@pytest.mark.parametrize(("quote", "want"), [
    ("阿財沒有一點擦傷", "阿財沒有一點擦傷"),
    ("阿財沒有一一點擦傷", "阿財沒有一點擦傷"),  # 多打一個字：改用原文
    ("阿財沒有一|點擦傷", "阿財沒有一點擦傷"),
    ("阿財有一點擦傷", None),  # 漏掉「沒」，意思相反
    ("阿財沒有一點拉稀", None),
    ("阿財沒有很多很多擦傷", None),
    (" ", None),
])
def test_quote_must_come_from_the_text(quote, want):
    assert facts.original(quote, "阿財沒有一點擦傷，很好") == want


def test_hint_allows_pronoun(client, db, model):
    model(fact(4, "health", "牠擦傷了", symptom="small_wound"))
    assert send(client, "牠擦傷了")["ai_status"] == "needs_human"
    assert send(client, "牠擦傷了", hint=4)["ai_status"] == "done" and cases(db, 4)


# --- 追問 ---
def ask(client, out, answer, who=JIE):
    return client.post(f"{API}/questions/{out['question']['id']}/answer", headers=who, json={"answer": answer})


@pytest.mark.parametrize(("n", "dog", "answer", "level"), [
    (2, 9, "有", "yellow"), (2, 9, "沒有", "green"), (2, 9, "沒看清楚", "yellow"),
    (3, 4, "流很多", "red"), (3, 4, "有一點", "yellow"), (3, 4, "沒有", "green"), (3, 4, "沒看清楚", "yellow"),
])
def test_follow_up(client, db, n, dog, answer, level):
    out = say(client, n)
    assert answer in out["question"]["options"]
    got = ask(client, out, answer)
    assert got.status_code == 200 and got.json()["question"] is None
    assert cases(db, dog)[0].level == level and got.json()["emergency"] == (level == "red")
    assert count(db, EmergencyAlert) == (level == "red")
    assert ask(client, out, answer).status_code == 200, "重送同一個答案沒關係"
    assert ask(client, out, "別的").status_code == 409


def test_follow_up_only_for_the_reporter(client):
    out = say(client, 2)
    assert ask(client, out, "有", who=AN).status_code == 404
    assert ask(client, out, "也許").status_code == 422


# --- 送出、權限 ---
def test_resend_is_one_report(client, db):
    key = uuid4()
    a, b = send(client, "阿財今天有拉稀", client_id=key), send(client, "阿財今天有拉稀", client_id=key)
    assert a["id"] == b["id"] and count(db, Report) == 1
    r = client.post(f"{API}/reports", headers=AN, json={"client_id": str(key), "text": "x"})
    assert r.status_code == 409


def test_report_input_and_roles(client):
    def post(who, **kw):
        return client.post(f"{API}/reports", headers=who, json={"client_id": str(uuid4()), "text": "今天天氣很好"} | kw).status_code

    assert post(JIE, text="  ") == post(JIE, text="長" * 501) == post(JIE, animal_hint_id=99) == 422
    assert post(LEAD) == post(VET) == 403
    mine = say(client, 15)
    assert mine["ai_status"] == "done" and mine["results"] == []
    assert [client.get(f"{API}/reports/{mine['id']}", headers=h).status_code for h in (JIE, LEAD, AN, VET)] == [200, 200, 404, 404]


def test_audit_written(client, db):
    say(client, 2)
    say(client, 6)
    assert {"case.open", "rule.create"} <= set(db.scalars(select(AuditLog.action)))


# --- 語音 ---
def wav(seconds=1.0, rate=16_000, channels=1):
    f = io.BytesIO()
    with wave.open(f, "wb") as w:
        w.setparams((channels, 2, rate, 0, "NONE", ""))
        w.writeframes(b"\0\0" * int(seconds * rate) * channels)
    return f.getvalue()


def hear(client, data, who=JIE):
    return client.post(f"{API}/transcriptions", headers=who | {"Content-Type": "audio/wav"}, content=data)


def test_transcription(client, db, model, monkeypatch):
    monkeypatch.setattr(settings, "ai_mode", "gemini")
    fake = model(raw=" 阿財今天有拉稀\n")
    assert hear(client, wav()).json() == {"text": "阿財今天有拉稀"}
    assert [hear(client, x).status_code for x in (b"abc", wav(rate=44_100), wav(channels=2), wav(seconds=65))] == [422, 422, 422, 413]
    assert fake.calls == 1 and count(db, Report) == 0, "聽寫不建立回報"
    assert hear(client, wav(), who=LEAD).status_code == 403
    monkeypatch.setattr(ai, "TIMEOUT_S", 0.05)
    model(delay=0.3)
    assert hear(client, wav()).status_code == 503


# --- 待確認 ---
def inbox(client):
    return client.get(f"{API}/inbox", headers=LEAD).json()


def test_inbox_lists_what_needs_a_person(client):
    for n in (1, 6, 7, 10, 9):
        say(client, n)
    box = inbox(client)
    first = box["rules"][0]
    assert first["status"] == "held" and first["text"] == "妞妞和小白不能碰面"
    assert first["sources"] == [{"user_name": "阿傑", "quote": "妞妞會咬小白", "hearsay": True}]
    assert [r["status"] for r in box["rules"]] == ["held", "held", "held", "pending"]
    assert box["rules"][2]["source"] == "system_default", "新回報排在系統預設前面"
    assert [(e["text"], e["user_name"]) for e in box["evaluations"]] == [("阿福只有資深志工能帶", "阿傑")]
    [u] = box["unclear"]
    assert u["text"] == "那隻黑的今天走路怪怪的"
    assert client.post(f"{API}/reports/{u['report_id']}/resolve", headers=LEAD).status_code == 204
    assert inbox(client)["unclear"] == []


def act(client, rule_id, what, who=LEAD, **kw):
    return client.request("PATCH" if what == "" else "POST", f"{API}/rules/{rule_id}{what and '/' + what}", headers=who, **kw).status_code


def test_confirm_reject_and_illegal_transitions(client, db):
    say(client, 6)
    new = db.scalar(select(func.max(Rule.id)))
    assert act(client, new, "confirm") == 204 and rules(db)["conflict", 12, 5] == "active"
    assert act(client, new, "confirm") == act(client, new, "reject") == 409
    assert act(client, 7, "reject") == 204 and rules(db)["needs", 4, 7] == "rejected"
    assert act(client, 6, "reject") == 409, "新狗的預設限制不能直接退回"
    assert act(client, 999, "confirm") == 404
    assert {"rule.confirm", "rule.reject"} <= set(db.scalars(select(AuditLog.action)))


def test_edit_fixes_what_ai_misheard(client, db):
    say(client, 6)
    new = db.scalar(select(func.max(Rule.id)))
    assert act(client, new, "", json={"type": "conflict", "animal_id": 9, "with_id": 5}) == 204
    assert rules(db)["conflict", 9, 5] == "held"
    assert act(client, new, "", json={"type": "conflict", "animal_id": 3, "with_id": 1}) == 409
    for bad in ({"type": "conflict", "animal_id": 9}, {"type": "conflict", "animal_id": 9, "with_id": 9},
                {"type": "handler", "animal_id": 9, "with_id": 5}, {"type": "needs", "animal_id": 9, "with_id": 99}):
        assert act(client, new, "", json=bad) == 422
    assert act(client, 6, "", json={"type": "handler", "animal_id": 9}) == 409


@pytest.mark.parametrize("who", [MEI, VET])
def test_only_lead_confirms(client, who):
    assert client.get(f"{API}/inbox", headers=who).status_code == client.get(f"{API}/rules", headers=who).status_code == 403
    assert act(client, 7, "confirm", who=who) == act(client, 7, "reject", who=who) == 403
    assert act(client, 7, "", who=who, json={"type": "handler", "animal_id": 9}) == 403


def test_all_utterances_in_mock_mode(client, db):
    """15 句都走過一遍，不能有任何一句讓程式出錯。"""
    for n, u in UTTERANCES.items():
        out = say(client, n)
        assert out["ai_status"] == ("needs_human" if n == 9 else "done"), u["text"]
    d = replan(client)
    assert d["violations"] == []
    my_tasks(client, JIE)
