"""不連網。回 mock/utterances.json 和 walk_utterances.json 的答案；不認得的句子當作聽不懂。"""
import json

from .. import seed
from ..config import settings
from . import stool
from .facts import BadOutput
from .summary import MAX_LEN


class MockProvider:
    def score_stool(self, jpeg: bytes) -> str:
        """只認得示範照片。"""
        from ..stool import clean

        for s in stool.table()["samples"]:
            if clean((settings.mock_dir / "stool" / f"{s['id']}.jpg").read_bytes(), 0)[0] == jpeg:
                return stool.answer(s["score"])
        raise BadOutput

    def transcribe(self, wav: bytes, dogs: list[str], people: list[str]) -> str:
        return next(u["text"] for u in seed.load("utterances")["utterances"] if u["id"] == 2)

    def summarize(self, lines: list[str], name: str) -> str:
        """沒有接語言模型，直接用最近的原句。"""
        last = [(i, x) for i, x in enumerate(lines, 1) if len(x) <= MAX_LEN][-2:]
        return json.dumps({"sentences": [{"text": x, "source": i} for i, x in last], "missing": []}, ensure_ascii=False)

    def reword(self, text: str) -> str:
        return json.dumps({"text": text}, ensure_ascii=False)

    def parse(self, text: str, names: dict[int, str], hint: int | None) -> str:
        for u in [*seed.load("utterances")["utterances"], *seed.load("walk_utterances")["utterances"]]:
            if u["text"] == text:
                return json.dumps({"facts": u["facts"]}, ensure_ascii=False)
        raise BadOutput

    def fill_sheet(self, text: str, names: dict[int, str], animal_id: int) -> str:
        for u in seed.load("walk_utterances")["utterances"]:
            if u["text"] == text:
                return json.dumps({"cells": u["sheet"] if u["animal_id"] == animal_id else []}, ensure_ascii=False)
        raise BadOutput
