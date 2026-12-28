"""提問：問哪一條、問誰、回答之後規則不變。"""
import json
import time

import pytest
from sqlalchemy import func, select

from app import ai, asking
from app import scheduling as sch
from app.ai import wording
from app.ai.facts import BadOutput
from app.db import SessionLocal
from app.models import EvaluationRequest, Question, Report, Rule, Schedule
from tests.conftest import as_user
from tests.test_reports import Fake, cases, fact, model, send  # noqa: F401
from tests.test_schedule import AN, API, EXPECTED, JIE, LEAD, LING, MEI, VET, absent, board, db, pause, publish, put_shift, replan  # noqa: F401

ROUNDS = {1: (2, 3, 4, 6), 2: (3, 4), 3: (3, 4, 5), 4: (4, 5)}


def gone(client, *users):
    for t, here in ROUNDS.items():
        if out := [u for u in users if u in here]:
            absent(client, t, *out)


def mine(client, who):
    r = client.get(f"{API}/me/question", headers=who)
    assert r.status_code == 200, r.text
    return r.json()


def reply(client, q, text, who):
    return client.post(f"{API}/questions/{q['id']}/answer", headers=who, json={"answer": text})


def asked(db):
    db.expire_all()
    return list(db.scalars(select(Question).where(Question.kind == "rule").order_by(Question.id)))


def rules(db):
    db.expire_all()
    return [(r.id, r.type, r.animal_id, r.with_id, r.handler, r.status) for r in db.scalars(select(Rule).order_by(Rule.id))]


# --- 問哪一條 ---
@pytest.mark.parametrize("name", EXPECTED)
def test_same_question_as_reference(db, name):
    if name == "acai_sick":
        pause(db, 9)
        pause(db, 10)
    p = sch.load_problem(db)
    out = {"no_mei": {2}, "no_seniors": {2, 5}}.get(name, set())
    p.present = {t: us - out for t, us in p.present.items()}
    pick = asking.best(p, sch.GOALS, asking.askable(db, p.rules))
    assert (pick and pick.rule.id) == EXPECTED[name]["best_question_rule_id"]


def test_no_seniors_asks_lead_about_rule_6_only(client, db):
    gone(client, 2, 5)
    replan(client)
    [q] = asked(db)
    assert (q.rule_id, q.asked_to, q.answer) == (6, 1, None)
    shown = board(client)["question"]
    assert shown["text"] == "黑妞現在還是只有資深志工能帶嗎？" and shown["mine"] and shown["asked_name"] == "阿芳"
    assert shown["why"] == "如果一般志工也能帶，等了 11 天的黑妞就能出門"
    assert mine(client, MEI) is None and mine(client, JIE) is None


def test_only_mei_absent_asks_nothing(client, db):
    gone(client, 2)
    replan(client)
    assert asked(db) == [] and board(client)["question"] is None


def test_asks_the_first_senior_to_arrive(client, db):
    pause(db, 2)  # 布丁不能陪，小黑就出不了門
    replan(client)
    q = mine(client, MEI)
    assert q["text"] == "小黑現在還是要布丁陪才肯走嗎？" and q["animal_ids"] == [1, 2]
    assert q["note"] == "原本的紀錄：「布丁先走，小黑才肯跟上」"
    assert mine(client, LING) is None
    shown = board(client)["question"]
    assert (shown["asked_name"], shown["mine"]) == ("小美", False)
    assert shown["why"] == "如果不用陪，能多 1 隻狗出門"
    gone(client, 2)
    replan(client)
    assert mine(client, MEI) is None and mine(client, LING)["text"] == q["text"], "小美沒來，改問阿玲"


def test_conflict_and_biting_dogs_are_never_asked(client, db):
    gone(client, 2, 5)
    p = sch.load_problem(db)
    assert all(r.type != "conflict" for r in asking.askable(db, p.rules))
    db.add(Report(client_id="00000000-0000-0000-0000-000000000001", user_id=3, text="黑妞昨天咬了人", created_at=asking.seed.demo_now(),
                  ai_status="needs_human", emergency=False, results=[]))
    db.commit()
    replan(client)
    assert 6 not in [q.rule_id for q in asked(db)]


def test_bite_reported_after_asking_withdraws_the_question(client, db):
    gone(client, 2, 5)
    replan(client)
    q = board(client)["question"]
    send(client, "黑妞剛剛咬了人")
    assert board(client)["question"] is None
    assert reply(client, q, q["options"][1], LEAD).status_code == 409


# --- 回答 ---
def test_loosen_only_adds_one_evaluation(client, db):
    gone(client, 2, 5)
    draft = replan(client)
    before, q = rules(db), board(client)["question"]
    loosen = next(o for o in q["options"] if o.startswith("可能不用了"))
    for _ in range(2):  # 重送結果一樣
        r = reply(client, q, loosen, LEAD)
        assert r.status_code == 200 and "現在先照原本的規則" in r.json()["message"]
    assert rules(db) == before
    [e] = db.scalars(select(EvaluationRequest))
    assert (e.rule_id, e.report_id, e.question_id) == (6, None, q["id"])
    [shown] = client.get(f"{API}/inbox", headers=LEAD).json()["evaluations"]
    assert (shown["user_name"], shown["quote"], shown["animal_id"]) == ("阿芳", loosen, 11)
    assert board(client)["question"]["answer"] == loosen
    assert reply(client, q, "不確定", LEAD).status_code == 409
    again = replan(client)
    assert {a["animal_id"] for a in again["assignments"]} == {a["animal_id"] for a in draft["assignments"]}, "黑妞還是排不進去"
    assert len(asked(db)) == 1, "回答過就不再問"


@pytest.mark.parametrize("at", [0, 2])
def test_other_answers_change_nothing(client, db, at):
    gone(client, 2, 5)
    replan(client)
    before, q = rules(db), board(client)["question"]
    assert reply(client, q, q["options"][at], LEAD).status_code == 200
    assert rules(db) == before and db.scalar(select(func.count()).select_from(EvaluationRequest)) == 0


def test_who_can_answer(client, db):
    pause(db, 2)
    replan(client)
    q = mine(client, MEI)
    assert reply(client, q, "隨便", MEI).status_code == 422
    assert [reply(client, q, q["options"][1], who).status_code for who in (JIE, LEAD, VET)] == [404, 404, 403]
    assert reply(client, q, q["options"][1], MEI).status_code == 200
    assert mine(client, MEI) is None
    assert client.get(f"{API}/me/question", headers=LEAD).status_code == 403


def test_old_question_disappears_after_replan(client, db):
    gone(client, 2, 5)
    replan(client)
    old = board(client)["question"]
    put_shift(client, 2, "2027-01-09", "09:00", "10:30")
    put_shift(client, 5, "2027-01-10", "09:00", "11:30")
    replan(client)
    assert board(client)["question"] is None
    assert reply(client, old, old["options"][1], LEAD).status_code == 409


def test_question_survives_publish(client, db):
    pause(db, 2)
    draft = replan(client)
    assert publish(client, draft["id"]).status_code == 200
    assert mine(client, MEI) is not None


def test_health_follow_up_comes_first(client, db, model):  # noqa: F811
    pause(db, 2)
    replan(client)
    model(fact(9, "health", "阿財今天有拉稀", symptom="diarrhea"))
    send(client, "阿財今天有拉稀", who=MEI)
    q = mine(client, MEI)
    assert q["text"] == "阿財有看到血嗎？" and q["animal_ids"] == [9]
    got = reply(client, q, "有", MEI).json()
    assert got["results"][-1]["text"].endswith("已加進案件。")
    assert mine(client, MEI)["animal_ids"] == [1, 2], "答完才輪到規則"


# --- 口語和失敗 ---
class Speaker:
    def __init__(self, text="", hook=None):
        self.text, self.hook = text, hook

    def reword(self, text):
        if self.hook:
            self.hook()
        return json.dumps({"text": self.text}, ensure_ascii=False)


@pytest.mark.parametrize(("said", "shown"), [
    ("小黑還是要布丁陪著才肯出門嗎？", "小黑還是要布丁陪著才肯出門嗎？"),
    ("小黑應該不用布丁陪了吧？", "小黑現在還是要布丁陪才肯走嗎？"),
])
def test_ai_wording_is_used_only_when_checked(client, db, monkeypatch, said, shown):
    monkeypatch.setattr(ai, "provider", lambda: Speaker(said))
    pause(db, 2)
    replan(client)
    assert mine(client, MEI)["text"] == shown


@pytest.mark.parametrize("text", [
    "布丁還是要小黑陪才肯走嗎？", "小黑還會陪布丁走嗎？", "小黑還是要布丁陪嗎", "小黑要布丁陪嗎？阿福呢？", "小黑要布丁陪嗎？為什麼？",
    "小黑等了13天，還要布丁陪嗎？", "可以放寬小黑要布丁陪嗎？", "小黑" + "真的" * 20 + "要布丁陪嗎？",
])
def test_wording_check_rejects(text):
    rule = Rule(type="needs", animal_id=1, with_id=2)
    with pytest.raises(BadOutput):
        reworded(rule, text)


def reworded(rule, text):
    _, pattern, _ = asking.words(rule, {1: "小黑", 2: "布丁", 11: "黑妞"})
    return wording.check(json.dumps({"text": text}, ensure_ascii=False), pattern, ["阿福"])


def test_wording_keeps_the_verb():
    """實際遇過：Gemini 把「能帶」改成「能陪」，意思就變了。"""
    rule = Rule(type="handler", animal_id=11, handler="senior")
    with pytest.raises(BadOutput):
        reworded(rule, "黑妞現在一樣只有資深志工才能陪嗎？")
    for ok in ("黑妞現在還是只有資深志工能帶嗎？", "黑妞還是要資深的才能牽嗎？"):
        assert reworded(rule, ok) == ok


def test_waiting_for_wording_does_not_block_and_reset_drops_it(client, db, monkeypatch):
    def reset_meanwhile():
        began = time.monotonic()
        with SessionLocal() as s:
            from app.main import reset_demo
            reset_demo(s)
        assert time.monotonic() - began < 5

    pause(db, 2)
    db.close()
    monkeypatch.setattr(ai, "provider", lambda: Speaker("小黑還是要布丁陪嗎？", reset_meanwhile))
    replan(client)
    assert asked(db) == []


def test_failure_never_breaks_replan(client, db, monkeypatch):
    def boom(*_):
        raise RuntimeError

    monkeypatch.setattr(asking, "best", boom)
    gone(client, 2, 5)
    assert replan(client)["violations"] == [] and asked(db) == []


def test_unproven_result_is_not_compared(db, monkeypatch):
    real = sch.solve

    def unsure(*a, **k):
        got = real(*a, **k)
        got.proven = dict.fromkeys(got.proven, False)
        return got

    monkeypatch.setattr(sch, "solve", unsure)
    p = sch.load_problem(db)
    assert asking.best(p, sch.GOALS, p.rules) is None
