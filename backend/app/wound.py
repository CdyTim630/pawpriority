"""傷口拍照回報。

AI 完全不參與：部位和大小是志工按的，大小對應哪個症狀查 mock/wound_form.json，級別再查分級表。
照片只附在案件裡給獸醫看。
"""
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Body, Depends, HTTPException, Response
from sqlalchemy import select

from . import seed
from .ai.facts import Fact
from .config import settings
from .deps import Db, Vet, Volunteer, demo_only
from .models import Animal, WoundPhoto
from .reports import Apply
from .stool import MAX_BYTES, SampleOut, clean, say, take_report
from .wound_form import row, table, words
from .writes import serialize

router = APIRouter()
PREFIX = "拍了傷口照片："


@router.post("/wound-photos", status_code=202)
def send(
    client_id: UUID, animal_id: int, part: str, size: str, db: Db, user: Volunteer,
    raw: Annotated[bytes, Body(media_type="image/jpeg")],
) -> dict[str, int]:
    """回傳回報的 id，之後和說話回報一樣用 /reports/{id} 看結果。"""
    if len(raw) > MAX_BYTES:
        raise HTTPException(413, "照片太大，請用一般大小再拍一張")
    said, symptom = words(part, size), row("sizes", size)["symptom"]
    if db.get(Animal, animal_id) is None:
        raise HTTPException(422, "找不到這隻狗")
    db.rollback()
    jpeg, clear = clean(raw, table()["min_sharpness"])
    serialize(db)
    report, new = take_report(db, user, client_id, animal_id, PREFIX + said)
    if not new:
        return {"id": report.id}
    db.add(WoundPhoto(report_id=report.id, animal_id=animal_id, user_id=user.id, taken_at=seed.demo_now(), jpeg=jpeg, part=part, size=size, clear=clear))
    names = dict(db.execute(select(Animal.id, Animal.name)).all())
    fact = Fact(animal_id=animal_id, type="health", with_id=None, handler=None, symptom=symptom, basis="seen", quote=said)
    Apply(db, report, names).photo(fact, f"你選了「{said}」")
    say(report, "照片附在案件裡，獸醫看得到。" if clear else "照片有點模糊，已經先附在案件裡。方便的話再拍一張給獸醫看。")
    db.commit()
    return {"id": report.id}


@router.get("/demo/wound-samples", dependencies=[Depends(demo_only)])
def samples() -> list[SampleOut]:
    return [SampleOut(id=s["id"], label=s["label"]) for s in table()["samples"]]


@router.get("/demo/wound-samples/{sample_id}", dependencies=[Depends(demo_only)])
def sample(sample_id: str) -> Response:
    if sample_id not in {s["id"] for s in table()["samples"]}:
        raise HTTPException(404, "找不到這張照片")
    return Response((settings.mock_dir / "wound" / f"{sample_id}.jpg").read_bytes(), media_type="image/jpeg")


# --- 獸醫 ---
@router.get("/wound-photos/{photo_id}/image")
def image(photo_id: int, db: Db, _: Vet) -> Response:
    jpeg = db.scalar(select(WoundPhoto.jpeg).where(WoundPhoto.id == photo_id))
    if jpeg is None:
        raise HTTPException(404, "找不到這張照片")
    return Response(jpeg, media_type="image/jpeg", headers={"Cache-Control": "no-store"})
