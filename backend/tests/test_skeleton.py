from sqlalchemy import select

from app.config import settings
from app.db import SessionLocal
from app.models import Animal, Rule
from tests.conftest import as_user

LEAD, VOLUNTEER, VET = 1, 3, 7


def test_reset_restores_mock_data(client):
    with SessionLocal() as db:
        db.get(Animal, 1).name = "改過"
        db.delete(db.get(Rule, 7))
        db.commit()
    got = client.post("/api/v1/demo/reset").json()
    assert got == {"animals": 12, "users": 7, "rounds": 8, "rules": 7, "health_events": 2}
    with SessionLocal() as db:
        assert db.get(Animal, 1).name == "小黑"


def test_new_rows_do_not_collide_with_mock_ids(client):
    with SessionLocal() as db:
        rule = Rule(type="conflict", animal_id=12, with_id=5, status="held", source="report")
        db.add(rule)
        db.commit()
        assert rule.id == 8
        assert len(db.scalars(select(Rule)).all()) == 8


def test_bootstrap_lists_dogs(client):
    got = client.get("/api/v1/bootstrap", headers=as_user(LEAD)).json()
    dogs = {a["id"]: a for a in got["animals"]}
    assert len(dogs) == 12 and dogs[1]["name"] == "小黑" and dogs[1]["shelter_no"] == "1140803-M-001"
    assert dogs[1]["wait_days"] == 12, "等待天數要用示範時鐘算"
    assert [i for i, a in dogs.items() if a["paused"]] == [8], "妞妞的舊案件已放行，只有豆豆暫停"
    assert len(got["hospitals"]) == 3


def test_volunteer_does_not_get_wait_days(client):
    got = client.get("/api/v1/bootstrap", headers=as_user(VOLUNTEER)).json()
    assert {a["wait_days"] for a in got["animals"]} == {None}


def test_identity_is_required(client):
    assert client.get("/api/v1/bootstrap").status_code == 401
    assert client.get("/api/v1/bootstrap", headers=as_user(999)).status_code == 401


def test_demo_endpoints_close_outside_demo_mode(client, monkeypatch):
    monkeypatch.setattr(settings, "demo_mode", False)
    assert client.post("/api/v1/demo/reset").status_code == 404
    assert client.get("/api/v1/demo/users").status_code == 404
    assert client.get("/api/v1/bootstrap", headers=as_user(VET)).status_code == 401
