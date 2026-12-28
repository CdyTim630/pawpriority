"""傷病級別。全部查 mock/triage.json，語言模型不能決定級別。"""
from datetime import datetime, timedelta

from . import seed

URGENT = ("red", "orange")


def _table() -> dict:
    return seed.load("triage")


def order() -> list[str]:
    """由急到緩：red、orange、yellow、green。"""
    return [x["level"] for x in _table()["levels"]]


def label(level: str) -> str:
    return next(x["label"] for x in _table()["levels"] if x["level"] == level)


def see_within(level: str) -> int:
    """幾分鐘內要看；0 是馬上。"""
    return next(x["see_within_min"] for x in _table()["levels"] if x["level"] == level)


def see_by(level: str, opened_at: datetime) -> str:
    """最晚幾點要看，從通報的時間算起。"""
    return (opened_at.astimezone(seed.demo_now().tzinfo) + timedelta(minutes=see_within(level))).isoformat()


def symptoms() -> dict[str, dict]:
    return {s["code"]: s for s in _table()["symptoms"]}


def most_urgent(*levels: str) -> str:
    return min(levels, key=order().index)


def one_level_up(level: str) -> str:
    o = order()
    return o[max(0, o.index(level) - 1)]


def follow_up(symptom: str) -> dict | None:
    return next((f for f in _table()["follow_ups"] if f["symptom"] == symptom), None)
