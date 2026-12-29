"""放風單：AI 先填、志工確認、列印。"""
import json

import pytest
from sqlalchemy import func, select

from app import ai, seed, walk_form
from app.ai import sheet as sheet_ai
from app.models import AuditLog, HealthEvent, Report, Rule, WalkRecord
from tests.conftest import as_user
from tests.test_reports import fact, send
from tests.test_schedule import AN, API, JIE, LEAD, MEI, VET, db, my_tasks, pause  # noqa: F401
from tests.test_walks import first, tick

SAID = {u["id"]: u for u in seed.load("walk_utterances")["utterances"]}
NAMES = {a["id"]: a["name"] for a in seed.load("animals")["animals"]}


def cell(field, value, quote, with_id=None):
    return {"field": field, "value": value, "with_id": with_id, "quote": quote}


@pytest.fixture
def model(monkeypatch):
    """假的模型：facts 給回報判讀，cells 給放風單。None 是壞掉的 JSON。"""

    def use(cells=(), facts=()):
        class Fake:
            def parse(self, *_):
                return json.dumps({"facts": list(facts)}, ensure_ascii=False)

            def fill_sheet(self, *_):
                return "壞掉" if cells is None else json.dumps({"cells": list(cells)}, ensure_ascii=False)

        monkeypatch.setattr(ai, "provider", Fake)

    return use


def walked(client, who=JIE, back=True):
    """帶今天第一隻可以出門的狗走一趟。"""
    t, a = first(client, who)
    tick(client, who, t, a, "out").raise_for_status()
    if back:
        tick(client, who, t, a, "back").raise_for_status()
    return t, a


def record(client, t, a, who=JIE):
    r = client.get(f"{API}/walk-records/{t}/{a}", headers=who)
    assert r.status_code == 200, r.text
    return r.json()


def cells_of(rec):
    return {f["code"]: {"codes": f["codes"], "with_id": f["with_id"]} for f in rec["fields"] if f["codes"]}


def confirm(client, t, a, cells, who=JIE, note=""):
    return client.put(f"{API}/walk-records/{t}/{a}", headers=who, json={"cells": cells, "note": note})


def field(rec, code):
    return next(f for f in rec["fields"] if f["code"] == code)


def open_cases(db, a):
    db.rollback()
    return list(db.scalars(select(HealthEvent).where(HealthEvent.animal_id == a, HealthEvent.released_at.is_(None))))


def conflicts(db, a, b):
    db.rollback()
    return [r.status for r in db.scalars(select(Rule).where(Rule.type == "conflict")) if {r.animal_id, r.with_id} == {a, b}]


# --- 表和假資料 ---
def test_form_and_history_are_consistent():
    symptoms = {s["code"] for s in seed.load("triage")["symptoms"]}
    for f in walk_form.fields():
        codes = [o["code"] for o in f["options"]]
        assert len(codes) == len(set(codes)) and {o["symptom"] for o in f["options"] if "symptom" in o} <= symptoms
        assert not any(o.get("usual") and "symptom" in o for o in f["options"])
    for r in seed.load("walk_records")["walk_records"]:
        assert all(walk_form.option(k, v) for k, v in r["values"].items()), r
    for u in [*SAID.values(), *seed.load("walk_utterances")["eval_only"]]:
        good = sheet_ai.check(json.dumps({"cells": u["sheet"]}), u["text"], NAMES, u["animal_id"])
        assert sum(len(c["codes"]) for c in good.values()) == len(u["sheet"]), u


# --- AI 填的要經過檢查 ---
@pytest.mark.parametrize("bad", [
    cell("stool", "bloody", "大便有血"),  # 原句沒有
    cell("stool", "eaten", "大便正常"),  # 不是這一欄的選項
    cell("mood", "happy", "大便正常"),
    {"field": "stool", "value": "normal"},
])
def test_bad_cells_are_left_blank(bad):
    text = "布丁大便正常，肉乾有吃"
    got = sheet_ai.check(json.dumps({"cells": [bad, cell("treat", "eaten", "肉乾有吃")]}), text, NAMES, 2)
    assert list(got) == ["treat"] and got["treat"]["quotes"] == {"eaten": "肉乾有吃"}


def test_unknown_partner_is_left_for_the_volunteer():
    text = "布丁對大雄一直吼"
    for with_id, kept in ((5, 5), (7, None), (2, None), (999, None), (None, None)):
        raw = json.dumps({"cells": [cell("dogs", "conflict", "對大雄一直吼", with_id)]})
        assert sheet_ai.check(raw, text, NAMES, 2)["dogs"]["with_id"] == kept


def test_contradiction_keeps_the_one_for_the_vet():
    raw = json.dumps({"cells": [cell("stool", "normal", "一開始正常"), cell("stool", "loose", "後來拉稀"), cell("looks", "ok", "看起來還好"), cell("looks", "dull", "沒什麼精神")]})
    got = sheet_ai.check(raw, "一開始正常後來拉稀，看起來還好但沒什麼精神", NAMES, 2)
    assert got["stool"]["codes"] == ["loose"] and got["looks"]["codes"] == ["dull"]


def test_whole_output_unusable():
    for raw in ("壞掉", "{}", '{"cells": 1}'):
        with pytest.raises(sheet_ai.BadOutput):
            sheet_ai.check(raw, "布丁", NAMES, 2)


# --- 說一句話，填好一張 ---
def test_one_sentence_fills_the_sheet_and_marks_only_changes(client):
    t, a = walked(client)
    assert a == 2, "示範劇本：阿傑先帶布丁"
    r = send(client, SAID[1]["text"], hint=a)
    assert [(s["round_id"], s["animal_id"], s["name"]) for s in r["sheets"]] == [(t, a, "布丁")]
    rec = record(client, t, a)
    assert (rec["state"], rec["first"], rec["said"]) == ("draft", False, [SAID[1]["text"]])
    assert {f["code"] for f in rec["fields"] if f["mark"]} == {"willing"}
    willing = field(rec, "willing")
    assert (willing["text"], willing["last"]["text"], willing["quotes"]) == ("要鼓勵", "主動走", ["不太想走要用哄的"])
    assert field(rec, "stool")["text"] == "正常" and field(rec, "leash")["codes"] == [], "沒說到的留白，不拿上次的補"
    assert field(rec, "leash")["last"]["text"] == "適應"
    assert my_tasks(client, JIE)[t]["sheet"] == "draft"


def test_nothing_counts_until_confirmed(client, db):
    t, a = walked(client)
    send(client, SAID[1]["text"], hint=a)
    assert db.scalar(select(WalkRecord).where(WalkRecord.round_id == t)).cells is None
    assert confirm(client, t, a, cells_of(record(client, t, a)), note="鞋子要帶").json() == {"report_id": None}
    rec = record(client, t, a)
    assert rec["state"] == "confirmed" and rec["confirmed_at"] and rec["note"] == "鞋子要帶"
    assert my_tasks(client, JIE)[t]["sheet"] == "confirmed"
    db.rollback()
    row = db.scalar(select(WalkRecord).where(WalkRecord.round_id == t))
    assert row.draft is None and row.user_id == 3 and row.out_at and row.back_at
    assert row.cells["stool"]["quotes"] == {"normal": "大便正常"}
    assert db.scalar(select(func.count()).select_from(AuditLog).where(AuditLog.action == "walk.confirm")) == 1


def test_change_one_cell_then_send(client, db):
    t, a = walked(client)
    send(client, SAID[1]["text"], hint=a)
    cells = cells_of(record(client, t, a)) | {"treat": {"codes": ["little"]}}
    confirm(client, t, a, cells).raise_for_status()
    treat = field(record(client, t, a), "treat")
    assert treat["codes"] == ["little"] and treat["quotes"] == [], "志工改的，不能再掛著 AI 引的原句"


def test_without_ai_the_volunteer_can_fill_it(client, model):
    model(cells=None)
    t, a = walked(client)
    send(client, "布丁今天很好", hint=a)
    rec = record(client, t, a)
    assert rec["ai_failed"] and not cells_of(rec)
    confirm(client, t, a, {"stool": {"codes": ["normal"]}}).raise_for_status()
    assert record(client, t, a)["state"] == "confirmed"


def test_saying_more_later_needs_another_confirm(client, db, model):
    t, a = walked(client)
    model([cell("looks", "small_wound", "腳有擦傷")])
    send(client, "布丁腳有擦傷", hint=a)
    confirm(client, t, a, cells_of(record(client, t, a))).raise_for_status()
    model([cell("looks", "dull", "沒精神"), cell("treat", "refused", "不吃肉乾")])
    send(client, "布丁沒精神也不吃肉乾", hint=a)
    rec = record(client, t, a)
    assert rec["state"] == "draft" and set(field(rec, "looks")["codes"]) == {"small_wound", "dull"}, "前面說過的異常不會不見"
    db.rollback()
    assert "treat" not in db.scalar(select(WalkRecord).where(WalkRecord.round_id == t)).cells, "送出過的那版還在"


def test_which_dog(client):
    t, a = walked(client)
    assert send(client, "阿財今天有拉稀")["sheets"] == [], "不是我帶的狗，照原本的回報"
    assert [s["animal_id"] for s in send(client, SAID[1]["text"])["sheets"]] == [a], "沒從卡片開始，說了名字也對得到"
    assert send(client, SAID[1]["text"], who=MEI)["sheets"] == []


# --- 傷病：不等確認 ---
def test_blood_and_low_spirit_reach_the_vet_before_confirming(client, db):
    t, a = next((t, k["animal"]["id"]) for t, k in my_tasks(client, JIE).items() if k and k["animal"]["id"] == 7)
    for s in ("out", "back"):
        tick(client, JIE, t, a, s).raise_for_status()
    send(client, SAID[2]["text"], hint=a)
    [case] = open_cases(db, a)
    assert case.level == "yellow" and case.symptoms == ["bloody_stool", "unclear"]
    assert case.report_quotes == ["大便有血", "精神也不太好"], "回報已經處理過的，放風單不再重複"
    assert conflicts(db, 7, 5) == ["held"], "進關係圖，先擋下"
    shown = client.get(f"{API}/cases", headers=VET).json()["open"]
    assert "小白" in [c["animal"]["name"] for c in shown]
    rec = record(client, t, a)
    assert rec["paused"] and {f["code"] for f in rec["fields"] if f["mark"] == "health"} == {"stool", "looks"}


@pytest.mark.parametrize(("value", "quote", "symptom", "level"), [
    ("bloody", "大便紅紅的", "bloody_stool", "yellow"), ("loose", "大便紅紅的", "diarrhea", "green"),
])
def test_sheet_catches_what_the_report_missed(client, db, model, value, quote, symptom, level):
    model([cell("stool", value, quote)])
    t, a = walked(client)
    r = send(client, "布丁大便紅紅的", hint=a)
    [case] = open_cases(db, a)
    assert (case.symptoms, case.level, case.report_quotes) == ([symptom], level, [quote])
    assert client.get(f"{API}/reports/{r['id']}", headers=JIE).json()["results"][0]["quote"] == quote


def test_sheet_makes_a_lighter_report_more_urgent(client, db, model):
    model([cell("stool", "bloody", "有血")], [fact(2, "health", "大便軟軟的有血", symptom="diarrhea")])
    _, a = walked(client)
    send(client, "布丁大便軟軟的有血", hint=a)
    [case] = open_cases(db, a)
    assert (case.level, case.symptoms) == ("yellow", ["diarrhea", "bloody_stool"])


def test_same_words_already_treated_as_worse_are_not_repeated(client, db, model):
    model([cell("looks", "dull", "整隻軟趴趴沒精神")], [fact(2, "health", "整隻軟趴趴沒精神", symptom="collapse_weak")])
    _, a = walked(client)
    r = send(client, "布丁整隻軟趴趴沒精神", hint=a)
    [case] = open_cases(db, a)
    assert (case.level, case.symptoms) == ("orange", ["collapse_weak"]) and r["emergency"]


# --- 志工自己點的 ---
def test_ticking_a_symptom_pauses_and_asks(client, db):
    t, a = walked(client)
    n = confirm(client, t, a, {"looks": {"codes": ["small_wound"]}, "stool": {"codes": ["bloody"]}}).json()["report_id"]
    r = client.get(f"{API}/reports/{n}", headers=JIE).json()
    assert {x["kind"] for x in r["results"]} == {"health"} and r["results"][0]["because"] == "你在放風單上選的"
    assert "流血" in r["question"]["text"]
    [case] = open_cases(db, a)
    assert set(case.symptoms) == {"bloody_stool", "small_wound"} and case.level == "yellow"
    entries = client.get(f"{API}/cases/{case.id}", headers=VET).json()["entries"]
    assert [e["text"] for e in entries] == ["布丁的放風單：大便 血便、外觀異常 小傷口、擦傷"]


def test_picking_which_dog_feeds_the_graph(client, db, model):
    model([cell("dogs", "conflict", "對別的狗很兇")], [fact(2, "conflict", "對別的狗很兇")])
    t, a = walked(client)
    send(client, "布丁對別的狗很兇", hint=a)
    assert field(record(client, t, a), "dogs")["with_id"] is None and conflicts(db, a, 12) == []
    cells = cells_of(record(client, t, a))
    cells["dogs"]["with_id"] = 12
    n = confirm(client, t, a, cells).json()["report_id"]
    assert conflicts(db, a, 12) == ["held"] and db.get(Report, n).text == "布丁的放風單：和旺財不融洽"
    assert confirm(client, t, a, cells).json() == {"report_id": None}, "再送一次不重複"


def test_correcting_the_ai_does_not_lift_the_pause(client, db, model):
    model([cell("stool", "loose", "拉稀")], [fact(2, "health", "拉稀", symptom="diarrhea")])
    t, a = walked(client)
    send(client, "布丁拉稀", hint=a)
    confirm(client, t, a, {"stool": {"codes": ["normal"]}}).raise_for_status()
    assert len(open_cases(db, a)) == 1 and record(client, t, a)["paused"]


def test_confirming_after_the_vet_released_does_not_pause_again(client, db, model):
    model([cell("stool", "loose", "拉稀")], [fact(2, "health", "拉稀", symptom="diarrhea")])
    t, a = walked(client)
    send(client, "布丁拉稀", hint=a)
    [case] = open_cases(db, a)
    client.patch(f"{API}/cases/{case.id}", headers=VET, json={"status": "in_care"}).raise_for_status()
    client.post(f"{API}/cases/{case.id}/release", headers=VET).raise_for_status()
    confirm(client, t, a, cells_of(record(client, t, a))).raise_for_status()
    assert open_cases(db, a) == []


# --- 權限和順序 ---
def test_only_the_walker_after_coming_back(client):
    t, a = first(client, JIE)
    assert client.get(f"{API}/walk-records/{t}/{a}", headers=JIE).status_code == 404, "還沒出門"
    walked(client, back=False)
    r = confirm(client, t, a, {})
    assert r.status_code == 409 and "回籠" in r.json()["detail"]
    tick(client, JIE, t, a, "back").raise_for_status()
    for who, code in ((MEI, 404), (LEAD, 403), (VET, 403)):
        assert confirm(client, t, a, {}, who).status_code == client.get(f"{API}/walk-records/{t}/{a}", headers=who).status_code == code
    confirm(client, t, a, {}).raise_for_status()
    assert "已經送出" in tick(client, JIE, t, a, "out").json()["detail"]


def test_undoing_the_walk_drops_the_draft(client, db):
    t, a = walked(client)
    send(client, SAID[1]["text"], hint=a)
    for s in ("out", "waiting"):
        assert tick(client, JIE, t, a, s).status_code == 204
    db.rollback()
    assert db.scalar(select(WalkRecord).where(WalkRecord.round_id == t)) is None


@pytest.mark.parametrize("bad", [
    {"mood": {"codes": ["x"]}}, {"stool": {"codes": ["x"]}}, {"stool": {"codes": ["normal", "soft"]}}, {"stool": {"codes": []}},
    {"dogs": {"codes": ["conflict"], "with_id": 2}}, {"dogs": {"codes": ["conflict"], "with_id": 999}}, {"stool": {"codes": ["normal"], "with_id": 5}},
])
def test_wrong_input_is_refused(client, bad):
    t, a = walked(client)
    assert a == 2 and confirm(client, t, a, bad).status_code == 422


# --- 列印 ---
def test_print_has_every_dog_and_only_confirmed_answers(client):
    t, a = walked(client)
    send(client, SAID[1]["text"], hint=a)
    url = f"{API}/walk-sheet/print"
    today = [x for r in client.get(f"{API}/walk-sheet", headers=JIE).json()["rounds"] for x in r["rows"]]
    page = client.get(url, headers=LEAD).text
    assert page.count("<section>") == len(today) and all(x["task"]["animal"]["shelter_no"] in page for x in today)
    assert "☑" not in page, "還沒確認的不印，免得被當成確認過"
    assert "豆豆" in page.split("今天先不要帶")[1] and "不能取代獸醫師" in page
    confirm(client, t, a, cells_of(record(client, t, a)), note="<b>要戴胸背</b>").raise_for_status()
    page = client.get(url, headers=LEAD).text
    assert page.count("☑") == 4 and "阿傑（App 確認 09:00）" in page and "&lt;b&gt;要戴胸背" in page
    assert client.get(url).status_code == 401


def test_print_medium(client):
    client.post(f"{API}/demo/reset?size=medium").raise_for_status()
    assert client.get(f"{API}/walk-sheet/print", headers=as_user(1)).text.count("<section>") > 15
