"""把樣板題目改成口語。使用前由程式檢查意思沒有跑掉；沒通過就用原本的樣板。"""
import json
import re

from pydantic import BaseModel, ConfigDict, ValidationError

from .facts import BadOutput

MAX_LEN = 35

# 題目要中立：不能替志工決定，也不能給壓力
BANNED = ("放寬", "規則", "系統", "應該", "建議", "希望", "等很久", "拜託", "危險", "安全")


class Wording(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    text: str


def schema() -> dict:
    return {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"], "additionalProperties": False}


def check(raw: str, pattern: str, others: list[str]) -> str:
    """pattern：一定要保留的意思，例如「小黑…布丁陪」。others：題目不該提到的狗。"""
    try:
        text = Wording.model_validate(json.loads(raw)).text.strip()
    except (ValueError, ValidationError) as e:
        raise BadOutput from e
    text = text.replace("?", "？")
    if (
        len(text) > MAX_LEN
        or not text.endswith("？") or text.count("？") > 1 or re.search(r"[。！\n\d]", text)
        or not re.search(pattern, text)
        or any(w in text for w in (*BANNED, *others))
    ):
        raise BadOutput
    return text
