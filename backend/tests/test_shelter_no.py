from datetime import date

import pytest

from app import shelter_no
from tests.test_schedule import API, LEAD


@pytest.mark.parametrize(("day", "sex", "nth", "no"), [
    (date(2026, 6, 22), "F", 1, "1150622-F-001"),
    (date(2027, 1, 9), "M", 12, "1160109-M-012"),
])
def test_make(day, sex, nth, no):
    assert shelter_no.make(day, sex, nth) == no


def test_same_day_dogs_get_different_numbers(client):
    dogs = {d["name"]: d["shelter_no"] for d in client.get(f"{API}/bootstrap", headers=LEAD).json()["animals"]}
    assert (dogs["奶茶"], dogs["小白"]) == ("1150622-F-001", "1150622-M-002")
    assert len(set(dogs.values())) == 12


def test_identity_card_explains_the_number(client):
    p = client.get(f"{API}/animals/7", headers=LEAD).json()
    assert [(x["text"], x["means"]) for x in p["number"]] == [("1150622", "115 年 6 月 22 日入所"), ("M", "公"), ("002", "那天第 2 隻")]
    assert "-".join(x["text"] for x in p["number"]) == p["animal"]["shelter_no"]
