"""便便拍照回報。安全不靠 AI：分數只能讓處理變嚴。"""
import io
import json
from uuid import uuid4

import pytest
from PIL import Image
from sqlalchemy import select

from app import ai, seed, stool
from app.ai.facts import BadOutput
from app.config import settings
from app.db import SessionLocal
from app.models import HealthEvent, Report, StoolPhoto
from tests.test_cases import case_of, listing, read, release, patch
from tests.test_reports import cases  # noqa: F401
from tests.test_schedule import AN, API, JIE, LEAD, VET, board, db, replan  # noqa: F401

ACAI = 9  # 阿財


def pic(name="normal") -> bytes:
    return (settings.mock_dir / "stool" / f"{name}.jpg").read_bytes()


def shoot(client, loose="no", photo="normal", who=JIE, animal=ACAI, client_id=None, raw=None):
    return client.post(f"{API}/stool-photos", params={"client_id": client_id or str(uuid4()), "animal_id": animal, "loose": loose},
                       headers=who | {"Content-Type": "image/jpeg"}, content=raw or pic(photo))


def result(client, r, who=JIE):
    assert r.status_code == 202, r.text
    return client.get(f"{API}/reports/{r.json()['id']}", headers=who).json()


def photos(client, **q):
    r = client.get(f"{API}/stool-photos", headers=VET, params=q)
    assert r.status_code == 200, r.text
    return r.json()["photos"]


def rate(client, id_, score, who=VET):
    return client.put(f"{API}/stool-photos/{id_}/score", headers=who, json={"score": score})


@pytest.fixture
def score(monkeypatch):
    """指定 AI 給幾分；可以是例外。"""
    def use(value):
        def fake(jpeg):
            if isinstance(value, Exception):
                raise value
            return value
        monkeypatch.setattr(ai, "score_stool", fake)
    return use


# --- 志工的回答 ---
@pytest.mark.parametrize("loose", ["yes", "unsure"])
@pytest.mark.parametrize("value", [2.5, None, ai.AiFailed()])
def test_loose_pauses_whatever_ai_says(client, score, loose, value):
    score(value)
    r = result(client, shoot(client, loose))
    assert r["ai_status"] == "done" and r["from_photo"] and "有看到血嗎" in r["question"]["text"]
    c = case_of(client, "阿財")
    assert c["symptoms"] == ["拉稀"] and c["level"] == "green" and c["infectious"]
    assert photos(client)[0]["paused"] and photos(client)[0]["case_id"] == c["id"]
    replan(client)
    assert ACAI not in {a["animal_id"] for a in board(client)["draft"]["assignments"]}


def test_blood_answer_moves_up(client, score):
    score(4)
    r = result(client, shoot(client, "yes"))
    client.post(f"{API}/questions/{r['question']['id']}/answer", headers=JIE, json={"answer": "有"}).raise_for_status()
    assert case_of(client, "阿財")["level"] == "yellow"


def test_cagemates_paused(client, score, db):
    score(None)
    result(client, shoot(client, "yes"))
    mates = read(client, case_of(client, "阿財")["id"])["cagemates"]
    assert mates and all(m["paused"] for m in mates)


# --- AI 只能變嚴 ---
@pytest.mark.parametrize("value", [1, 2, 2.5, 3, 3.5])
def test_low_score_only_records(client, score, value):
    score(value)
    before = len(listing(client)["open"])
    r = result(client, shoot(client, "no"))
    assert [x["kind"] for x in r["results"]] == ["note"] and r["question"] is None
    assert ("請獸醫看一眼" in r["results"][0]["text"]) == (value in (1, 3.5))
    assert len(listing(client)["open"]) == before and not photos(client)[0]["paused"]


@pytest.mark.parametrize("value", [4, 4.5, 5])
def test_high_score_overrides_no(client, score, value):
    score(value)
    r = result(client, shoot(client, "no"))
    assert r["results"][0]["kind"] == "health" and f"{value:g} 分" in r["results"][0]["because"] and r["results"][0]["quote"] == ""
    assert "有看到血嗎" in r["question"]["text"]
    c = read(client, case_of(client, "阿財")["id"])
    assert [e["text"] for e in c["entries"]][-2:] == ["拍了便便照片：不是稀的", f"AI 看便便照片判 {value:g} 分"]


@pytest.mark.parametrize("value", [None, ai.AiFailed(), RuntimeError()])
def test_no_score_leaves_photo_for_vet(client, score, value):
    score(value)
    if isinstance(value, RuntimeError):
        score(ai.AiFailed())
    r = result(client, shoot(client, "no"))
    assert r["ai_status"] == "done" and "獸醫會直接看照片" in r["results"][0]["text"]
    assert photos(client)[0]["ai_score"] is None
    assert client.get(f"{API}/inbox", headers=LEAD).json()["unclear"] == []


def test_normal_photo_never_releases(client, score):
    score(4)
    result(client, shoot(client, "yes"))
    score(2.5)
    result(client, shoot(client, "no"))
    assert photos(client)[0]["paused"] and case_of(client, "阿財")


def test_blurry_skips_ai(client, score):
    score(RuntimeError("不該問 AI"))
    r = result(client, shoot(client, "no", "blurry"))
    assert r["ai_status"] == "done" and "太模糊" in r["results"][0]["text"]
    assert photos(client)[0]["state"] == "unclear"
    r = result(client, shoot(client, "yes", "blurry"))  # 拍糊了，拉稀還是要處理
    assert r["results"][0]["kind"] == "health"


# --- 照片 ---
def test_resend_is_one(client, score):
    score(4)
    me = str(uuid4())
    a, b = shoot(client, "yes", client_id=me), shoot(client, "yes", client_id=me)
    assert a.json() == b.json() and len(photos(client)) == 1
    assert shoot(client, "yes", client_id=me, who=AN).status_code == 409


def test_location_removed_and_shrunk(client, score):
    score(2.5)
    im = Image.open(io.BytesIO(pic())).resize((3000, 2000))
    exif = Image.Exif()
    exif[0x010F], exif[0x0112] = "Phone", 6
    exif.get_ifd(0x8825)[2] = (25.0, 1.0, 2.0)
    raw = io.BytesIO()
    im.save(raw, "JPEG", exif=exif)
    assert Image.open(io.BytesIO(raw.getvalue())).getexif().get_ifd(0x8825)
    result(client, shoot(client, raw=raw.getvalue()))
    got = client.get(f"{API}/stool-photos/{photos(client)[0]['id']}/image", headers=VET)
    out = Image.open(io.BytesIO(got.content))
    assert got.headers["content-type"] == "image/jpeg" and not out.getexif() and out.size == (683, 1024)  # 轉正了


@pytest.mark.parametrize("raw", [b"not a photo", b"\xff\xd8\xff\xe0 broken", pic()[:3000]])
def test_bad_photo(client, raw):
    assert shoot(client, "yes", raw=raw).status_code == 422
    assert photos(client) == []


def test_unknown_dog(client):
    assert shoot(client, animal=999).status_code == 422


def test_roles(client, score):
    score(2.5)
    assert shoot(client, who=LEAD).status_code == shoot(client, who=VET).status_code == 403
    result(client, shoot(client))
    id_ = photos(client)[0]["id"]
    for who in (JIE, LEAD):
        assert client.get(f"{API}/stool-photos", headers=who).status_code == 403
        assert client.get(f"{API}/stool-photos/{id_}/image", headers=who).status_code == 403
        assert rate(client, id_, 2, who).status_code == 403


# --- 獸醫改分數 ---
def test_vet_raises_score(client, score):
    score(2.5)
    r = shoot(client, "no")
    id_ = photos(client)[0]["id"]
    out = rate(client, id_, 4.5).json()
    assert out["vet_score"] == 4.5 and out["ai_score"] == 2.5 and out["action"] == "diarrhea" and out["paused"] and out["vet_name"]
    after = result(client, r)
    assert after["question"] is None and "獸醫看過照片" in after["results"][-1 if len(after["results"]) == 2 else 1]["because"]
    n = len(listing(client)["open"])
    rate(client, id_, 5).raise_for_status()
    assert len(listing(client)["open"]) == n


def test_vet_lowers_score_keeps_pause(client, score):
    score(4)
    result(client, shoot(client, "no"))
    out = rate(client, photos(client)[0]["id"], 2.5).json()
    assert out["action"] == "record" and out["paused"]
    c = out["case_id"]
    patch(client, c, status="in_care")
    release(client, c).raise_for_status()
    assert not photos(client)[0]["paused"]


def test_vet_score_must_be_on_table(client, score):
    score(None)
    result(client, shoot(client))
    id_ = photos(client)[0]["id"]
    assert rate(client, id_, 1.5).status_code == 422 and rate(client, 999, 2).status_code == 404


def test_filter_by_dog(client, score):
    score(2.5)
    result(client, shoot(client))
    result(client, shoot(client, animal=1))
    assert [p["animal"]["id"] for p in photos(client)] == [1, ACAI]
    assert [p["animal"]["id"] for p in photos(client, animal_id=ACAI)] == [ACAI]


def test_restart_gives_up(client, score, db):
    score(2.5)
    r = shoot(client, "no")
    with SessionLocal() as s:
        p = s.scalar(select(StoolPhoto))
        p.state, p.ai_score = "pending", None
        s.get(Report, p.report_id).ai_status = "pending"
        s.commit()
        stool.give_up_unfinished(s)
    assert photos(client)[0]["state"] == "failed" and result(client, r)["ai_status"] == "done"


# --- 示範照片和 AI 的輸出 ---
def test_samples(client):
    """mock 模式認得示範照片，而且真的上傳也會走到對的結果。"""
    for s in client.get(f"{API}/demo/stool-samples").json():
        raw = client.get(f"{API}/demo/stool-samples/{s['id']}").content
        result(client, shoot(client, "no", raw=raw))
        want = next(x["score"] for x in stool.table()["samples"] if x["id"] == s["id"])
        assert photos(client)[0]["ai_score"] == want, s
    assert client.get(f"{API}/demo/stool-samples/..%2Fusers").status_code == 404


@pytest.mark.parametrize("raw", ["", "{}", '{"usable": true, "score": null}', '{"usable": true, "score": "1.5"}', '{"usable": true, "score": 4}',
                                 '{"usable": true, "score": "4", "level": "red"}'])
def test_bad_ai_output(raw):
    with pytest.raises(BadOutput):
        ai.stool.check(raw)


def test_ai_output():
    assert ai.stool.check('{"usable": true, "score": "4.5"}') == 4.5
    assert ai.stool.check('{"usable": false, "score": "2"}') is None
    assert json.loads(ai.stool.answer(2.0))["score"] == "2"
    assert {s["action"] for s in seed.load("stool_scores")["scores"]} == {"record", "look", "diarrhea"}


def test_backup_not_used_for_photos(monkeypatch):
    """備援的 Groq 只讀文字，照片不能換過去。"""
    asked = []

    class Main:
        def score_stool(self, jpeg):
            asked.append(1)
            raise RuntimeError
    monkeypatch.setattr(ai, "provider", lambda: Main())
    monkeypatch.setattr(ai, "backup", lambda: pytest.fail("不該用備援"))
    with pytest.raises(ai.AiFailed):
        ai.score_stool(b"x")
    assert len(asked) == ai.TRIES
