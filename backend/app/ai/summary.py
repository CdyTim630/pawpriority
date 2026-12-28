"""案件摘要：格式，以及使用前由程式做的檢查。摘要只整理志工說過的話，不判斷、不建議。"""
import json
import re

from pydantic import BaseModel, ConfigDict, Field, ValidationError

from .facts import BadOutput

MAX_LEN = 60

# 還沒問到的事。模型只能從這裡挑，寫不出別的醫療問題。清單是團隊暫定，未經獸醫核定
CHECKLIST = {
    "since": "什麼時候開始",
    "times": "發生幾次、有多少",
    "place": "在身體哪裡",
    "bleeding": "有沒有流血",
    "vomiting": "有沒有吐",
    "stool": "大便的樣子",
    "eating": "有沒有吃東西",
    "drinking": "有沒有喝水",
    "energy": "精神好不好",
}

# 有些狀況一定要先問清楚，程式固定列出，不靠模型。清單是團隊暫定，未經獸醫核定
ASK_FIRST = {"poison": ("吃了什麼、吃多少", "大概幾點吃的", "同籠的狗有沒有一起吃")}

# 志工沒說過的話，摘要就不能出現這些詞
BANNED = (
    "診斷", "建議", "治療", "用藥", "服藥", "投藥", "藥物", "抗生素", "止痛", "催吐", "手術", "打針", "送醫", "就醫", "盡快", "立即",
    "感染", "發炎", "腸炎", "病毒", "細菌", "寄生蟲", "中毒", "癲癇", "犬瘟", "嚴重", "緊急", "危險", "輕微",
)
HEDGES = ("好像", "可能", "似乎", "疑似", "應該", "不確定", "大概")


class Sentence(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    text: str = Field(min_length=1, max_length=MAX_LEN)
    source: int  # 第幾筆紀錄，從 1 開始


class Summary(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    sentences: list[Sentence] = Field(min_length=1, max_length=3)  # 一句對一筆紀錄
    missing: list[str]


def schema() -> dict:
    sentence = {
        "type": "object", "properties": {"text": {"type": "string"}, "source": {"type": "integer"}},
        "required": ["text", "source"], "additionalProperties": False,
    }
    return {
        "type": "object",
        "properties": {
            "sentences": {"type": "array", "items": sentence},
            "missing": {"type": "array", "items": {"type": "string", "enum": list(CHECKLIST)}},
        },
        "required": ["sentences", "missing"], "additionalProperties": False,
    }


def check(raw: str, lines: list[str], me: str, dogs: list[str]) -> Summary:
    """有任何一句對不回原句就整份不用，畫面改列原句。"""
    try:
        s = Summary.model_validate(json.loads(raw))
    except (ValueError, ValidationError) as e:
        raise BadOutput from e
    said = "\n".join(lines)
    for x in s.sentences:
        if not 1 <= x.source <= len(lines):
            raise BadOutput
        line = lines[x.source - 1]
        if (
            any(w in x.text and w not in said for w in BANNED)
            or any(n not in said for n in re.findall(r"\d+", x.text))
            or any(d != me and d in x.text and d not in said for d in dogs)
            or (any(h in line for h in HEDGES) and not any(h in x.text for h in HEDGES))  # 「好像」不能寫成確定
            or (re.search("聽.+說", line) and not re.search("聽|轉述", x.text))  # 聽說的不能寫成親眼看到
        ):
            raise BadOutput
    s.missing = [m for m in dict.fromkeys(s.missing) if m in CHECKLIST][:3]
    return s
