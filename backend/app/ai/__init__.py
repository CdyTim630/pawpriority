"""語言模型的唯一入口。其他程式只能用這裡的 understand()、fill_sheet()、transcribe()、summarize()、reword() 和 score_stool()。

語言模型只負責聽寫、把話拆成事實、填放風單、整理案件摘要、把題目講成口語、看便便照片挑分數。不排班、不決定傷病級別、不診斷。
"""
import logging
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from functools import cache
from typing import Protocol, TypeVar

from ..config import settings
from . import facts, sheet, stool, summary, wording
from .facts import Fact

log = logging.getLogger("uvicorn.error")
TIMEOUT_S = 15
TRIES = 2
T = TypeVar("T")
_pool = ThreadPoolExecutor(max_workers=8, thread_name_prefix="ai")


class AiFailed(Exception):
    """逾時、斷線或回傳的內容不能用，而且重試過了。"""


class Provider(Protocol):
    def transcribe(self, wav: bytes, dogs: list[str], people: list[str]) -> str: ...
    def parse(self, text: str, names: dict[int, str], hint: int | None) -> str:
        """回傳原始 JSON 字串，由 facts.check() 檢查。"""
    def fill_sheet(self, text: str, names: dict[int, str], animal_id: int) -> str:
        """回傳原始 JSON 字串，由 sheet.check() 檢查。"""
    def summarize(self, lines: list[str], name: str) -> str:
        """回傳原始 JSON 字串，由 summary.check() 檢查。"""
    def reword(self, text: str) -> str:
        """回傳原始 JSON 字串，由 wording.check() 檢查。"""
    def score_stool(self, jpeg: bytes) -> str:
        """回傳原始 JSON 字串，由 stool.check() 檢查。"""


@cache
def provider() -> Provider:
    if settings.ai_mode == "gemini":
        from .gemini import GeminiProvider

        return GeminiProvider()
    from .mock import MockProvider

    return MockProvider()


@cache
def backup() -> Provider | None:
    """Gemini 失敗時改用的模型。沒有填 Groq 金鑰就沒有。"""
    if settings.ai_mode != "gemini" or not settings.groq_api_key.get_secret_value():
        return None
    from .groq import GroqProvider

    return GroqProvider()


def _try(what: str, call: Callable[[Provider], T], *, spare: bool = True) -> T:
    """最多試兩次：有備援就換一家，沒有就同一家再試一次。總等待時間一樣。spare=False：備援做不到，不換。"""
    last: Exception | None = None
    for n in range(1, TRIES + 1):
        try:
            who = (spare and n > 1 and backup()) or provider()
            got = _pool.submit(call, who).result(timeout=TIMEOUT_S)
            if n > 1:
                log.info("AI %s 第 %d 次成功：%s", what, n, type(who).__name__)
            return got
        except Exception as e:  # 模型端的任何錯誤都一樣處理
            last = e
            # 只記錯誤種類。錯誤內容可能帶有志工說的話或連線資訊
            log.warning("AI %s 第 %d 次失敗：%s %s", what, n, type(e).__name__, getattr(e, "code", "") or getattr(e, "status_code", ""))
    raise AiFailed from last


def understand(text: str, names: dict[int, str], hint: int | None) -> tuple[list[Fact], bool]:
    """把話拆成事實。回傳（通過檢查的事實, 有沒有任何一件沒通過）。"""
    return _try("拆解", lambda p: facts.check(p.parse(text, names, hint), text, names, hint))


def fill_sheet(text: str, names: dict[int, str], animal_id: int) -> dict[str, dict]:
    """把放風後說的一句話填進放風單。只填說到的，每格都附原句。"""
    return _try("填放風單", lambda p: sheet.check(p.fill_sheet(text, names, animal_id), text, names, animal_id))


def summarize(lines: list[str], name: str, dogs: list[str]) -> summary.Summary:
    """把一個案件的紀錄整理成一兩句，每句都附上根據哪一筆。"""
    return _try("摘要", lambda p: summary.check(p.summarize(lines, name), lines, name, dogs))


def reword(text: str, pattern: str, others: list[str]) -> str:
    """把樣板題目改成口語。意思跑掉的不用。"""
    return _try("改寫題目", lambda p: wording.check(p.reword(text), pattern, others))


def transcribe(wav: bytes, dogs: list[str], people: list[str]) -> str:
    return _try("聽寫", lambda p: p.transcribe(wav, dogs, people)).strip()


def score_stool(jpeg: bytes) -> float | None:
    """看便便照片挑一個分數；null 是看不清楚。備援的 Groq 模型只讀文字，不換過去。"""
    return _try("判分", lambda p: stool.check(p.score_stool(jpeg)), spare=False)
