"""測試用獨立的 paw_test 資料庫，不會動到示範資料。同時跑兩份時用 PAW_TEST_DB 分開。"""
import os

import psycopg
import pytest

ADMIN = "postgresql://paw:paw@localhost:5433/paw"
TEST_DB = os.environ.get("PAW_TEST_DB", "paw_test")
if not TEST_DB.startswith("paw_test"):
    raise RuntimeError("測試資料庫的名字要用 paw_test 開頭，免得清掉示範資料")
os.environ["DATABASE_URL"] = f"postgresql+psycopg://paw:paw@localhost:5433/{TEST_DB}"
os.environ["DEMO_MODE"] = "true"
# .env 可能設成 gemini；測試一律不連外、不用額度，也拿不到金鑰
os.environ["AI_MODE"] = "mock"
os.environ["GEMINI_API_KEY"] = os.environ["GROQ_API_KEY"] = ""

with psycopg.connect(ADMIN, autocommit=True) as c:
    if not c.execute("SELECT 1 FROM pg_database WHERE datname = %s", (TEST_DB,)).fetchone():
        c.execute(f'CREATE DATABASE "{TEST_DB}"')

from fastapi.testclient import TestClient  # noqa: E402

from app.db import Base, engine  # noqa: E402
from app.main import app  # noqa: E402


@pytest.fixture(scope="session")
def _client():
    Base.metadata.drop_all(engine)
    with TestClient(app) as c:
        yield c


@pytest.fixture
def client(_client):
    _client.post("/api/v1/demo/reset").raise_for_status()
    return _client


def as_user(user_id: int) -> dict[str, str]:
    return {"X-Demo-User": str(user_id)}
