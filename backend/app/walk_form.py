"""放風單的欄位和一格一格的內容。欄位寫在 mock/walk_form.json。

一格是 {"codes": [...], "with_id": 狗或 null, "quotes": {code: 志工的原句}}。沒有原句的是志工自己點的。
沒有這一格就是沒說到，不會拿上次的來補。
"""
from collections.abc import Iterator

from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from . import seed, triage
from .models import Animal, Report, Round, Walk, WalkRecord

Cells = dict[str, dict]


def fields() -> list[dict]:
    return seed.load("walk_form")["fields"]


def field(code: str) -> dict | None:
    return next((f for f in fields() if f["code"] == code), None)


def option(field_code: str, code: str) -> dict | None:
    f = field(field_code)
    return f and next((o for o in f["options"] if o["code"] == code), None)


def cell(codes: list[str], with_id: int | None = None, quotes: dict[str, str] | None = None) -> dict:
    return {"codes": codes, "with_id": with_id, "quotes": quotes or {}}


def same(a: dict | None, b: dict | None) -> bool:
    return a is not None and b is not None and set(a["codes"]) == set(b["codes"]) and a["with_id"] == b["with_id"]


def say(field_code: str, c: dict, names: dict[int, str]) -> str:
    text = "、".join(option(field_code, x)["label"] for x in c["codes"])
    return f"{text}（{names[c['with_id']]}）" if c["with_id"] in names else text


def tidy(field_code: str, codes: list[str]) -> list[str]:
    """照表的順序；有異常就不會同時「沒有異常」。"""
    options = [o for o in field(field_code)["options"] if o["code"] in codes]
    odd = [o["code"] for o in options if not o.get("usual")]
    return odd or [o["code"] for o in options]


def symptoms(cells: Cells) -> Iterator[tuple[str, str, str | None]]:
    """（症狀, 放風單上怎麼寫, 志工的原句）。要送獸醫的，最急的先。"""
    found = [
        (o["symptom"], f"{f['label']} {o['label']}", cells[f["code"]]["quotes"].get(o["code"]))
        for f in fields() if f["code"] in cells for o in f["options"] if o["code"] in cells[f["code"]]["codes"] and "symptom" in o
    ]
    level = {code: triage.order().index(s["level"]) for code, s in triage.symptoms().items()}
    yield from sorted(found, key=lambda x: level[x[0]])


def merge(old: Cells, new: Cells) -> Cells:
    """又說了一句：新的蓋過舊的；可以複選的加在一起，前面說過的異常不會不見。"""
    out = dict(old)
    for code, c in new.items():
        if code in old and field(code).get("multi"):
            codes = tidy(code, [*old[code]["codes"], *c["codes"]])
            c = cell(codes, None, {k: q for k, q in (old[code]["quotes"] | c["quotes"]).items() if k in codes})
        out[code] = c
    return out


class SheetRef(BaseModel):
    round_id: int
    animal_id: int
    name: str


def start(db: Session, report: Report) -> None:
    """這句話是在說我今天帶的哪隻狗，就先開好那張放風單，等 AI 填。從狗的卡片開始說的，就是那一隻。"""
    walks = dict(
        db.execute(
            select(Walk.animal_id, Walk.round_id).join(Round, Round.id == Walk.round_id)
            .where(Walk.user_id == report.user_id, Round.date == seed.demo_now().date())
        ).all()
    )
    if not walks:
        return
    if report.animal_hint_id in walks:
        dogs = [report.animal_hint_id]
    else:
        dogs = [i for i, name in db.execute(select(Animal.id, Animal.name).where(Animal.id.in_(walks))) if name in report.text]
    for a in dogs:
        row = insert(WalkRecord).values(
            round_id=walks[a], animal_id=a, user_id=report.user_id, date=seed.demo_now().date(), ai_state="filling", report_ids=[report.id], note=""
        )
        db.execute(row.on_conflict_do_update(
            index_elements=["round_id", "animal_id"],
            set_={"ai_state": "filling", "report_ids": WalkRecord.report_ids.op("||")(row.excluded.report_ids)},
        ))


def of_report(db: Session, report_id: int) -> list[WalkRecord]:
    return list(db.scalars(select(WalkRecord).where(WalkRecord.report_ids.contains([report_id])).order_by(WalkRecord.id)))


def refs(db: Session, report_id: int) -> list[SheetRef]:
    found = of_report(db, report_id)
    names = dict(db.execute(select(Animal.id, Animal.name).where(Animal.id.in_([r.animal_id for r in found]))).all())
    return [SheetRef(round_id=r.round_id, animal_id=r.animal_id, name=names[r.animal_id]) for r in found]
