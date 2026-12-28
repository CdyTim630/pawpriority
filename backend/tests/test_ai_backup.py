"""備援：Gemini 失敗就換 Groq。用假的連線，不會真的送出。"""
import json
import time

import httpx
import pytest
from pydantic import SecretStr

from app import ai
from app.ai.groq import GroqProvider
from app.config import settings
from tests.test_reports import Fake, fact

NAMES = {5: "大雄", 9: "阿財"}
TEXT = "阿財今天有拉稀"
GOOD = json.dumps({"facts": [fact(9, "health", TEXT, symptom="diarrhea")]}, ensure_ascii=False)


@pytest.fixture
def use(monkeypatch):
    def set_(first, second):
        monkeypatch.setattr(ai, "provider", lambda: first)
        monkeypatch.setattr(ai, "backup", lambda: second)

    return set_


def test_good_answer_never_reaches_backup(use):
    a, b = Fake(raw=GOOD), Fake(raw=GOOD)
    use(a, b)
    assert ai.understand(TEXT, NAMES, None)[0][0].symptom == "diarrhea"
    assert (a.calls, b.calls) == (1, 0)


def test_broken_answer_uses_backup(use):
    a, b = Fake(raw="壞掉"), Fake(raw=GOOD)
    use(a, b)
    assert ai.understand(TEXT, NAMES, None)[0][0].animal_id == 9
    assert (a.calls, b.calls) == (1, 1)


def test_timeout_and_missing_key_use_backup(use, monkeypatch):
    monkeypatch.setattr(ai, "TIMEOUT_S", 0.05)
    use(Fake(raw="慢", delay=0.3), Fake(raw="聽到了"))
    t = time.monotonic()
    assert ai.transcribe(b"", [], []) == "聽到了" and time.monotonic() - t < 0.25

    def no_key():
        raise RuntimeError

    monkeypatch.setattr(ai, "provider", no_key)
    assert ai.transcribe(b"", [], []) == "聽到了"


def test_both_fail(use):
    a, b = Fake(raw="壞掉"), Fake(raw="也壞掉")
    use(a, b)
    with pytest.raises(ai.AiFailed):
        ai.understand(TEXT, NAMES, None)
    assert (a.calls, b.calls) == (1, 1), "總共只試兩次，志工不會等更久"


def test_backup_needs_a_key_and_real_mode(monkeypatch):
    for mode, key, on in (("mock", "x", False), ("gemini", "", False), ("gemini", "x", True)):
        ai.backup.cache_clear()
        monkeypatch.setattr(settings, "ai_mode", mode)
        monkeypatch.setattr(settings, "groq_api_key", SecretStr(key))
        assert (ai.backup() is not None) == on
    ai.backup.cache_clear()


def test_groq_requests(monkeypatch):
    monkeypatch.setattr(settings, "groq_api_key", SecretStr("fake"))
    seen = []

    def reply(req):
        seen.append(req)
        if req.url.path.endswith("/transcriptions"):
            return httpx.Response(200, json={"text": TEXT})
        return httpx.Response(200, json={"choices": [{"message": {"content": GOOD}}]})

    p = GroqProvider(httpx.MockTransport(reply))
    assert p.parse(TEXT, NAMES, None) == GOOD and p.transcribe(b"RIFF", ["阿財"], ["小安"]) == TEXT
    body = json.loads(seen[0].content)
    assert body["response_format"]["json_schema"]["strict"] is True and TEXT in body["messages"][0]["content"]
    assert seen[1].url == "https://api.groq.com/openai/v1/audio/transcriptions" and "阿財".encode() in seen[1].content


def test_groq_error_hides_the_content(monkeypatch):
    monkeypatch.setattr(settings, "groq_api_key", SecretStr("fake"))
    p = GroqProvider(httpx.MockTransport(lambda _: httpx.Response(429, text=TEXT)))
    with pytest.raises(Exception) as e:
        p.parse(TEXT, NAMES, None)
    assert e.value.status_code == 429 and TEXT not in str(e.value)
