from uuid import uuid4

from tests.conftest import as_user

API, LEAD, JIE, VET = "/api/v1", as_user(1), as_user(3), as_user(7)


def get(client, dog, who=LEAD):
    r = client.get(f"{API}/animals/{dog}", headers=who)
    r.raise_for_status()
    return r.json()


def say(client, text):
    client.post(f"{API}/reports", headers=JIE, json={"client_id": str(uuid4()), "text": text}).raise_for_status()


def test_basic_facts(client):
    p = get(client, 1, VET)
    assert (p["breed"], p["age"], p["size"], p["intake_date"], p["days_here"]) == ("米克斯", 8, "中型", "2025-08-03", 524)
    assert p["animal"]["wait_days"] == 12
    assert p["next_walk"]["user_name"]


def test_volunteers_and_unknown_dogs(client):
    assert client.get(f"{API}/animals/1", headers=JIE).status_code == 403
    assert client.get(f"{API}/animals/99", headers=LEAD).status_code == 404


def test_links_are_seen_from_both_sides(client):
    links = {x["name"]: [(t["kind"], t["text"], t["confirmed"]) for t in x["ties"]] for x in get(client, 1)["links"]}
    assert links == {"阿福": [("avoid", "不能碰面", True)], "布丁": [("together", "小黑要布丁陪", True), ("cage", "同籠", True)]}
    assert [x["name"] for x in get(client, 1)["links"]] == ["阿福", "布丁"], "要避開的排前面"
    white = {x["name"]: x["ties"][0] for x in get(client, 7)["links"]}
    assert white["奶茶"]["text"] == "奶茶要小白陪"
    assert white["小米"]["confirmed"] is False
    assert get(client, 3)["senior_only"] and not get(client, 1)["senior_only"]


def test_timeline_shows_release_and_pause(client):
    t = get(client, 10)["timeline"]
    assert [e["kind"] for e in t] == ["walk", "release", "pause", "intake"]
    assert t[2]["title"] == "暫停出門：發癢" and t[2]["detail"] == "「妞妞一直抓耳朵」"
    assert get(client, 8)["next_walk"] is None, "暫停中的狗沒有下次出門"


def test_reports_reach_both_dogs_timelines(client):
    say(client, "旺財跟大雄剛剛差點打起來")
    for dog in (5, 12):
        p = get(client, dog)
        assert (p["timeline"][0]["title"], p["timeline"][0]["detail"]) == ("阿傑回報", "「旺財跟大雄剛剛差點打起來」")
        assert any(t["kind"] == "avoid" and not t["confirmed"] for x in p["links"] for t in x["ties"])
    assert get(client, 1)["timeline"][0]["kind"] != "said"


def test_sickness_is_listed_once(client):
    say(client, "阿財今天有拉稀")
    t = get(client, 9)["timeline"]
    assert [e["kind"] for e in t] == ["pause", "walk", "intake"]
    assert get(client, 10)["timeline"][0]["title"] == "暫停出門：同籠觀察"
