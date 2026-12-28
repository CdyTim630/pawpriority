"""AI 拆出來的事實：格式，以及存檔前由程式做的檢查。"""
import json
from typing import Literal, get_args

from pydantic import BaseModel, ConfigDict, ValidationError

from .. import triage

FactType = Literal["needs", "conflict", "ok", "handler", "health", "behavior"]
Handler = Literal["senior", "any"]
Basis = Literal["seen", "seen_no", "not_observed", "hearsay"]


class Fact(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    animal_id: int | None
    type: FactType
    with_id: int | None
    handler: Handler | None
    symptom: str | None
    basis: Basis
    quote: str


class BadOutput(Exception):
    """AI 回傳的整份內容不能用。"""


def schema() -> dict:
    """給模型的 JSON Schema。手寫是為了不用 $ref，避免模型端不支援。"""
    nullable_id = {"type": ["integer", "null"]}
    props = {
        "animal_id": nullable_id,
        "type": {"type": "string", "enum": list(get_args(FactType))},
        "with_id": nullable_id,
        "handler": {"type": ["string", "null"], "enum": [*get_args(Handler), None]},
        "symptom": {"type": ["string", "null"], "enum": [*triage.symptoms(), None]},
        "basis": {"type": "string", "enum": list(get_args(Basis))},
        "quote": {"type": "string"},
    }
    fact = {"type": "object", "properties": props, "required": list(props), "additionalProperties": False}
    return {"type": "object", "properties": {"facts": {"type": "array", "items": fact}}, "required": ["facts"], "additionalProperties": False}


def check(raw: str, text: str, names: dict[int, str], hint: int | None) -> tuple[list[Fact], bool]:
    """回傳（通過檢查的事實, 有沒有任何一件沒通過）。整份不能用時丟 BadOutput。"""
    try:
        rows = json.loads(raw)["facts"]
    except (ValueError, KeyError, TypeError) as e:
        raise BadOutput from e
    if not isinstance(rows, list):
        raise BadOutput
    good: list[Fact] = []
    for row in rows:
        try:
            f = Fact.model_validate(row)
        except ValidationError:
            continue
        quote = original(f.quote, text)
        if quote is None:
            continue
        f.quote = quote
        if _consistent(f) and all(
            i is None or (i in names and (names[i] in text or i == hint)) for i in (f.animal_id, f.with_id)
        ):
            good.append(f)
    return good, len(good) < len(rows)


MAX_STRAY = 2


def original(quote: str, text: str) -> str | None:
    """引用在原文裡的那一段。模型抄寫時偶爾會多打一兩個字，這時改用原文；少字、換字都不接受。"""
    if not quote.strip():
        return None
    if quote in text:
        return quote
    for n in range(len(quote) - 1, max(4, len(quote) - MAX_STRAY) - 1, -1):
        for i in range(len(text) - n + 1):
            part, rest = text[i : i + n], iter(quote)
            # 頭尾相同，而且原文這一段的字依序都在引用裡：雜字只在中間
            if part[0] == quote[0] and part[-1] == quote[-1] and all(c in rest for c in part):
                return part
    return None


def _consistent(f: Fact) -> bool:
    pair = f.type in ("needs", "conflict", "ok")
    return (
        (pair or f.with_id is None)
        and (f.with_id is None or f.with_id != f.animal_id)
        and (f.handler is not None) == (f.type == "handler")
        and (f.symptom is not None) == (f.type == "health")
        and (f.symptom is None or f.symptom in triage.symptoms())
    )
