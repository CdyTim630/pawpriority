"""多個 API 共用的回傳格式。"""
from datetime import date

from pydantic import BaseModel

from .models import Animal


class AnimalOut(BaseModel):
    id: int
    shelter_no: str
    name: str
    species: str
    sex: str
    zone: str
    cage: str
    note: str | None
    paused: bool
    wait_days: int | None  # 只給帶班者和獸醫；志工一律 null

    @classmethod
    def of(cls, a: Animal, paused: set[int], today: date | None = None) -> "AnimalOut":
        """today 只在可以看等待天數的角色才傳。"""
        fields = ("id", "shelter_no", "name", "species", "sex", "zone", "cage", "note")
        return cls(
            **{f: getattr(a, f) for f in fields},
            paused=a.id in paused,
            wait_days=(today - a.last_walk).days if today and a.last_walk else None,
        )
