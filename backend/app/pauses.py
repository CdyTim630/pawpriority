"""為什麼暫停出門，用一句話說。班表、排班依據和志工端共用。"""
import re

from sqlalchemy import select
from sqlalchemy.orm import Session

from . import triage
from .models import HealthEvent

WHAT_NEXT = {"waiting": "等獸醫看", "in_care": "獸醫看診中", "at_hospital": "在外院", "closed_paused": "獸醫說先不出門"}


def cagemate_note(name: str) -> str:
    """同籠觀察案件的紀錄。原因要從這句找回是哪一隻，所以寫法只放在這裡。"""
    return f"同籠的{name}疑似傳染，先觀察"


def what(e: HealthEvent) -> str:
    if e.symptoms:
        label = {code: s["label"] for code, s in triage.symptoms().items()}
        return "、".join("不舒服" if s == "unclear" else label[s] for s in e.symptoms)
    mate = next((m[1] for q in e.report_quotes if (m := re.fullmatch(cagemate_note("(.+)"), q))), None)
    return f"和{mate}同籠" if mate else "急件"


def pause_reasons(db: Session) -> dict[int, str]:
    """{狗: 原因}。有好幾個案件時，說最急的那個。"""
    events = db.scalars(select(HealthEvent).where(HealthEvent.animal_id.is_not(None), HealthEvent.released_at.is_(None)))
    res: dict[int, str] = {}
    for e in sorted(events, key=lambda e: (triage.order().index(e.level), e.id)):
        res.setdefault(e.animal_id, f"{what(e)}，{WHAT_NEXT[e.status]}")
    return res
