from collections.abc import Iterator

from sqlalchemy import create_engine
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from .config import settings

MAX_REQUESTS = 25  # 同時處理的請求。要比下面的連線總數（40）少，留一些給背景工作，見 limit.py
engine = create_engine(settings.database_url, pool_pre_ping=True, pool_size=10, max_overflow=30)
SessionLocal = sessionmaker(engine, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


def get_db() -> Iterator[Session]:
    with SessionLocal() as db:
        yield db
