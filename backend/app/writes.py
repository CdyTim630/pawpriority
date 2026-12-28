"""每次修改都要用到的兩件事：排隊、留紀錄。"""
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from . import seed
from .models import AuditLog, User

SCHEDULE_LOCK = 1


def serialize(db: Session) -> None:
    """會影響班表的修改排隊執行，避免檢查完、發布前資料又變了。交易結束自動解開。"""
    db.execute(select(func.pg_advisory_xact_lock(SCHEDULE_LOCK)))


def audit(db: Session, user: User, action: str, target: str, before: dict | None, after: dict | None) -> None:
    db.add(AuditLog(user_id=user.id, at=seed.demo_now(), action=action, target=target, before=before, after=after))
