"""中型收容所：換資料、班表零違規、小型的資料不受影響。"""
import time

from conftest import as_user


def sizes(client) -> dict:
    return {s["size"]: s for s in client.get("/api/v1/demo/shelters").json()}


def test_switch_to_medium_and_back(client):
    assert sizes(client)["small"]["current"]
    assert sizes(client)["medium"] | {"current": None} == {"size": "medium", "label": "中型", "dogs": 150, "volunteers": 25, "per_day": 10, "current": None}
    began = time.monotonic()
    try:
        assert client.post("/api/v1/demo/reset?size=medium").json()["animals"] == 150
        print("排班", round(time.monotonic() - began, 1), "秒")
        assert sizes(client)["medium"]["current"]
        board = client.get("/api/v1/schedules", headers=as_user(1)).json()
        assert board["published"]["violations"] == []
        assert len(board["published"]["assignments"]) >= 40, "每天 10 位，每人至少帶兩輪"
        basis = client.get(f"/api/v1/schedules/{board['published']['id']}/basis", headers=as_user(1))
        assert basis.status_code == 200 and len(basis.json()["dogs"]) == 150
        # 示範劇本的句子在中型也能用
        client.post("/api/v1/reports", json={"client_id": "00000000-0000-4000-8000-000000000001", "text": "阿財今天有拉稀", "source": "text"}, headers=as_user(3)).raise_for_status()
        assert any(c["animal"]["name"] == "阿財" for c in client.get("/api/v1/cases", headers=as_user(7)).json()["open"])
    finally:
        client.post("/api/v1/demo/reset").raise_for_status()
    assert len(client.get("/api/v1/bootstrap", headers=as_user(1)).json()["animals"]) == 12


def test_unknown_size_is_refused(client):
    assert client.post("/api/v1/demo/reset?size=huge").status_code == 422
