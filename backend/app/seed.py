"""把 mock/*.json 匯入資料庫。mock/ 只讀，不寫回。

小型收容所在 mock/，中型在 mock/medium/（沒有的檔案用 mock/ 的）。資料庫裡一次只有一間。
"""
import json
from datetime import date, datetime, time
from typing import Literal

from sqlalchemy import func, select, text
from sqlalchemy.orm import Session

from .config import settings
from .db import Base
from . import shelter_no
from .models import Animal, DemoShelter, HealthEvent, Round, Rule, Shift, User

Size = Literal["small", "medium"]
SIZES: dict[Size, str] = {"small": "小型", "medium": "中型"}


def load(name: str, size: Size = "small") -> dict:
    own = settings.mock_dir / size / f"{name}.json"
    path = own if own.exists() else settings.mock_dir / f"{name}.json"
    return json.loads(path.read_text(encoding="utf-8"))


def current(db: Session) -> Size:
    return db.scalar(select(DemoShelter.size)) or "small"


def demo_now() -> datetime:
    """示範時鐘。所有「今天」「現在」都用它，不用系統時間。"""
    return datetime.fromisoformat(load("shifts")["demo_now"])


def reset(db: Session, size: Size = "small") -> dict[str, int]:
    """清空並重灌。由呼叫的人 commit；失敗時整個交易取消，保留原本的資料。"""
    animals, users, shifts = load("animals", size)["animals"], load("users", size)["users"], load("shifts", size)
    rules, events = load("rules", size)["rules"], load("health_events", size)["health_events"]

    tables = ", ".join(f'"{t.name}"' for t in Base.metadata.sorted_tables)
    db.execute(text(f"TRUNCATE {tables} RESTART IDENTITY CASCADE"))
    db.add(DemoShelter(size=size))
    for a in animals:
        nth, came = a.pop("intake_seq"), date.fromisoformat(a["intake_date"])
        no = shelter_no.make(came, a["sex"], nth)
        db.add(Animal(**a | {"shelter_no": no, "intake_date": came, "last_walk": date.fromisoformat(a["last_walk"])}))
    db.add_all(User(**u) for u in users)
    db.flush()
    for model, rows in ((Round, shifts["rounds"]), (Shift, shifts["shifts"])):
        db.add_all(
            model(**r | {"date": date.fromisoformat(r["date"]), "start": time.fromisoformat(r["start"]), "end": time.fromisoformat(r["end"])})
            for r in rows
        )
    db.add_all(Rule(**r) for r in rules)
    db.add_all(
        HealthEvent(**e | {k: e[k] and datetime.fromisoformat(e[k]) for k in ("opened_at", "released_at")}) for e in events
    )
    db.flush()
    # 匯入時指定了 id，要把自動編號接到最大值之後，之後新增才不會撞號
    for model in (Animal, User, Round, Rule, HealthEvent):
        t = model.__tablename__
        db.execute(text(f"SELECT setval(pg_get_serial_sequence('{t}', 'id'), (SELECT max(id) FROM {t}))"))
    db.flush()
    return {m.__tablename__: db.scalar(select(func.count()).select_from(m)) for m in (Animal, User, Round, Rule, HealthEvent)}
