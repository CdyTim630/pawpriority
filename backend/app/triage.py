"""傷病級別。全部查 mock/triage.json，語言模型不能決定級別。"""
from datetime import datetime, time, timedelta

from . import seed

URGENT = ("red", "orange")


def _table() -> dict:
    return seed.load("triage")


def order() -> list[str]:
    """由急到緩：red、orange、yellow、green。"""
    return [x["level"] for x in _table()["levels"]]


def label(level: str) -> str:
    return next(x["label"] for x in _table()["levels"] if x["level"] == level)


def see_within(level: str) -> int | None:
    """幾分鐘內要看；0 是馬上，null 是排進下次看診。"""
    return next(x["see_within_min"] for x in _table()["levels"] if x["level"] == level)


def next_visit(level: str) -> str | None:
    """綠級不倒數，寫排進哪天看診。從現在算，不從通報那天算；今天看診時間還沒過就是今天。"""
    if see_within(level) is not None:
        return None
    v, now = _table()["vet_visits"], seed.demo_now()
    first = 0 if now.time() < time.fromisoformat(v["end"]) else 1  # 今天已經看完了，就從明天找
    day = next(d for n in range(first, 8) if (d := now + timedelta(days=n)).weekday() in v["weekdays"])
    return "排進今天看診" if day == now else f"排進星期{'一二三四五六日'[day.weekday()]}看診（{day.month}/{day.day}）"


def see_by(level: str, opened_at: datetime) -> str | None:
    """最晚幾點要看，從通報的時間算起。排進下次看診的沒有。"""
    if see_within(level) is None:
        return None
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
