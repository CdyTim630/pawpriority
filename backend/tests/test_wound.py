"""傷口拍照回報。AI 不看照片，大小由程式查表，級別照分級表。"""
import io
from uuid import uuid4

import pytest
from PIL import Image, ImageFilter
from sqlalchemy import select

from app import ai, triage, wound_form
from app.config import settings
from app.models import WoundPhoto
from tests.test_cases import case_of, listing, patch, read
from tests.test_reports import cases  # noqa: F401
from tests.test_schedule import AN, API, JIE, LEAD, VET, board, db, replan  # noqa: F401

ACAI = 9  # 阿財


def pic(name="scrape") -> bytes:
    return (settings.mock_dir / "wound" / f"{name}.jpg").read_bytes()


def shoot(client, size="coin", part="hind", who=JIE, animal=ACAI, client_id=None, raw=None):
    return client.post(f"{API}/wound-photos", params={"client_id": client_id or str(uuid4()), "animal_id": animal, "part": part, "size": size},
                       headers=who | {"Content-Type": "image/jpeg"}, content=raw or pic())


def result(client, r, who=JIE):
    assert r.status_code == 202, r.text
    return client.get(f"{API}/reports/{r.json()['id']}", headers=who).json()


@pytest.fixture(autouse=True)
def no_ai_eyes(monkeypatch):
    """不管怎樣都不能把傷口照片送給 AI。"""
    def never(*_):
        raise AssertionError("傷口照片不送 AI")
    monkeypatch.setattr(ai, "score_stool", never)
    monkeypatch.setattr(ai, "understand", never)


@pytest.mark.parametrize("size, symptom, level", [
    ("coin", "小傷口、擦傷", "green"), ("palm", "大傷口", "yellow"), ("larger", "大傷口", "yellow"), ("unsure", "大傷口", "yellow"),
])
def test_size_decides_symptom_by_table(client, size, symptom, level):
    r = result(client, shoot(client, size))
    assert r["ai_status"] == "done" and r["from_photo"] and r["results"][0]["kind"] == "health"
    c = case_of(client, "阿財")
    assert c["symptoms"] == [symptom] and c["level"] == level and not c["infectious"] and c["wound_photos"] == 1
    replan(client)
    assert ACAI not in {a["animal_id"] for a in board(client)["draft"]["assignments"]}


def test_small_wound_waits_for_monday_and_bleeding_moves_up(client):
    r = result(client, shoot(client, "coin"))
    c = case_of(client, "阿財")
    assert c["next_visit"] == "排進星期一看診（1/11）" and not c["overdue"]
    assert "還在流血嗎" in r["question"]["text"]
    out = client.post(f"{API}/questions/{r['question']['id']}/answer", headers=JIE, json={"answer": "流很多"}).json()
    assert out["emergency"] and case_of(client, "阿財")["level"] == "red"


def test_vet_sees_photos_newest_first(client):
    result(client, shoot(client, "palm", "back"))
    result(client, shoot(client, "coin", "back", who=AN))
    c = read(client, case_of(client, "阿財")["id"])
    assert [(w["part"], w["size"], w["clear"]) for w in c["wounds"]] == [("背", "比硬幣小", True), ("背", "大約掌心大", True)]
    assert c["level"] == "yellow"  # 新照片比較小，也不會自動調低
    got = client.get(f"{API}/wound-photos/{c['wounds'][0]['id']}/image", headers=VET)
    assert got.headers["content-type"] == "image/jpeg" and Image.open(io.BytesIO(got.content)).size == (1024, 768)


def test_vet_can_lower(client):
    result(client, shoot(client, "palm"))
    c = patch(client, case_of(client, "阿財")["id"], level="green").json()
    assert c["level"] == "green" and c["next_visit"]


def test_photo_stays_on_its_own_case(client):
    result(client, shoot(client))
    assert read(client, case_of(client, "豆豆")["id"])["wounds"] == []


def test_blurry_still_counts_but_asks_again(client):
    raw = io.BytesIO()
    Image.open(io.BytesIO(pic())).filter(ImageFilter.GaussianBlur(8)).save(raw, "JPEG")
    r = result(client, shoot(client, "palm", raw=raw.getvalue()))
    assert r["results"][0]["kind"] == "health" and "模糊" in r["results"][-1]["text"]
    assert not read(client, case_of(client, "阿財")["id"])["wounds"][0]["clear"]


def test_location_removed(client, db):
    exif = Image.Exif()
    exif.get_ifd(0x8825)[2] = (25.0, 1.0, 2.0)
    raw = io.BytesIO()
    Image.open(io.BytesIO(pic())).save(raw, "JPEG", exif=exif)
    assert Image.open(io.BytesIO(raw.getvalue())).getexif().get_ifd(0x8825)
    result(client, shoot(client, raw=raw.getvalue()))
    assert not Image.open(io.BytesIO(db.scalar(select(WoundPhoto.jpeg)))).getexif()


def test_resend_is_one(client):
    me = str(uuid4())
    a, b = shoot(client, client_id=me), shoot(client, client_id=me)
    assert a.json() == b.json() and case_of(client, "阿財")["wound_photos"] == 1
    assert shoot(client, client_id=me, who=AN).status_code == 409


@pytest.mark.parametrize("bad", [{"size": "huge"}, {"part": "wing"}, {"animal": 999}, {"raw": b"not a photo"}])
def test_bad_input_changes_nothing(client, bad):
    before = len(listing(client)["open"])
    assert shoot(client, **bad).status_code == 422
    assert len(listing(client)["open"]) == before


def test_roles(client):
    assert shoot(client, who=LEAD).status_code == shoot(client, who=VET).status_code == 403
    result(client, shoot(client))
    id_ = read(client, case_of(client, "阿財")["id"])["wounds"][0]["id"]
    for who in (JIE, LEAD):
        assert client.get(f"{API}/wound-photos/{id_}/image", headers=who).status_code == 403


def test_table_is_a_draft_and_uses_real_symptoms():
    t = wound_form.table()
    assert not t["approved_by_vet"]
    assert {s["symptom"] for s in t["sizes"]} == {"small_wound", "large_wound"} <= set(triage.symptoms())


def test_samples(client):
    for s in client.get(f"{API}/demo/wound-samples").json():
        got = client.get(f"{API}/demo/wound-samples/{s['id']}")
        assert got.status_code == 200 and "示意圖" in s["label"]
    assert client.get(f"{API}/demo/wound-samples/x").status_code == 404
