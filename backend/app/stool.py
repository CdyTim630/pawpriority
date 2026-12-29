"""便便拍照回報。

要不要當成拉稀，先看志工按的「是不是稀的？」，不等 AI。AI 分數目前不準（見 README 待辦），所以只能讓處理變嚴：
志工說不是、但分數到了表裡的 diarrhea，一樣當成拉稀；志工說是，分數再低也不會取消。解除暫停只能由獸醫按「可以放風」。
"""
import io
import logging
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, Body, Depends, HTTPException, Response
from PIL import Image, ImageFilter, ImageOps, ImageStat, UnidentifiedImageError
from pydantic import BaseModel, ConfigDict
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session, defer

from . import ai, seed
from .ai.facts import Fact
from .ai.stool import table
from .cases import PatientOut
from .config import settings
from .db import SessionLocal
from .deps import Db, Vet, Volunteer, demo_only
from .models import Animal, HealthEvent, Report, StoolPhoto, User
from .reports import OPEN_CASE, Apply
from .writes import audit, serialize

log = logging.getLogger("uvicorn.error")
router = APIRouter()

MAX_BYTES = 12_000_000
MAX_SIDE = 1024
LIST_LIMIT = 300
Loose = Literal["yes", "no", "unsure"]
Action = Literal["record", "look", "diarrhea"]
# 看不出來時從嚴，和拉稀一樣處理
TREAT_AS_LOOSE = ("yes", "unsure")
SAID: dict[Loose, str] = {"yes": "是稀的", "no": "不是稀的", "unsure": "看不出來是不是稀的"}
PREFIX = "拍了便便照片："


# --- 照片 ---
def clean(raw: bytes, min_sharpness: float) -> tuple[bytes, bool]:
    """縮小、轉正、去掉拍攝地點等資訊。回傳（JPEG, 夠不夠清楚）。"""
    try:
        with Image.open(io.BytesIO(raw), formats=("JPEG", "PNG", "WEBP")) as im:
            if im.width * im.height > 60_000_000:
                raise HTTPException(413, "照片太大，請用一般大小再拍一張")
            im.draft("RGB", (MAX_SIDE, MAX_SIDE))
            turned = ImageOps.exif_transpose(im).convert("RGB")
    except (UnidentifiedImageError, OSError, SyntaxError, ValueError, Image.DecompressionBombError) as e:
        raise HTTPException(422, "照片讀不到，請再拍一張") from e
    turned.thumbnail((MAX_SIDE, MAX_SIDE))
    bare = Image.new("RGB", turned.size)
    bare.paste(turned)  # 只留畫素，不帶 EXIF
    out = io.BytesIO()
    bare.save(out, "JPEG", quality=85)
    return out.getvalue(), sharpness(bare) >= min_sharpness


def sharpness(im: Image.Image) -> float:
    """中間那塊的邊緣有多明顯。AI 不會自己說看不清楚，所以由程式先擋。門檻用 50 張照片試出來的，暫定。"""
    small = im.convert("L")
    small.thumbnail((256, 256))
    w, h = small.size
    small = small.crop((w // 5, h // 5, w * 4 // 5, h * 4 // 5))
    if min(small.size) < 3:
        return 0
    return ImageStat.Stat(small.filter(ImageFilter.Kernel((3, 3), [0, 1, 0, 1, -4, 1, 0, 1, 0], scale=1, offset=128))).var[0]


def action_of(score: float | None) -> Action | None:
    return next((s["action"] for s in table()["scores"] if float(s["score"]) == score), None)


# --- 處理 ---
def as_diarrhea(db: Session, photo: StoolPhoto, by: User, quote: str, because: str | None = None) -> None:
    """接到原本的拉稀流程：暫停、同籠觀察、問有沒有血。同一張照片只做一次。"""
    report = db.get(Report, photo.report_id)
    names = dict(db.execute(select(Animal.id, Animal.name)).all())
    apply = Apply(db, report, names, by=by)
    fact = Fact(animal_id=photo.animal_id, type="health", with_id=None, handler=None, symptom="diarrhea", basis="seen", quote=quote)
    apply.photo(fact, because)
    photo.treated = True


def say(report: Report, text: str) -> None:
    report.results = [*report.results, {"kind": "note", "text": text, "quote": "", "animal_ids": []}]


def judge(photo_id: int, client_id: UUID) -> None:
    """背景執行：請 AI 判分。判不出來也沒關係，志工的回答已經處理了，獸醫直接看照片。"""
    with SessionLocal() as db:
        photo = db.get(StoolPhoto, photo_id)
        if photo is None or photo.client_id != client_id:
            return
        jpeg = photo.jpeg
        db.rollback()  # 等 AI 的時候不佔用資料庫連線
        try:
            score, state = ai.score_stool(jpeg), "scored"
            if score is None:
                state = "unclear"
        except ai.AiFailed:
            score, state = None, "failed"
        serialize(db)
        photo = db.get(StoolPhoto, photo_id, populate_existing=True)
        if photo is None or photo.client_id != client_id or photo.state != "pending":  # 示範資料被還原了
            return
        try:
            settle(db, photo, score, state)
            db.commit()
        except Exception as e:
            db.rollback()
            log.error("便便照片 %s 處理失敗：%s", photo_id, type(e).__name__)
            settle(db, db.get(StoolPhoto, photo_id), None, "failed")
            db.commit()


def settle(db: Session, photo: StoolPhoto, score: float | None, state: str) -> None:
    photo.ai_score, photo.state = score, state
    if photo.vet_score is not None:  # 獸醫已經看過，以獸醫為準
        report = db.get(Report, photo.report_id)
        report.ai_status = "done"
        return
    report = db.get(Report, photo.report_id)
    if not photo.treated:
        action = action_of(score)
        if action == "diarrhea":
            as_diarrhea(db, photo, db.get(User, photo.user_id), f"AI 看便便照片判 {score:g} 分", f"你選了不是稀的，但 AI 看照片判 {score:g} 分，先當成拉稀")
        elif action == "look":
            say(report, f"已記下，請獸醫看一眼。AI 看照片判 {score:g} 分。")
        elif action == "record":
            say(report, f"已記下，獸醫也看得到。AI 看照片判 {score:g} 分，不一定準；覺得不對勁就用說的回報。")
        else:
            say(report, "已收下照片。AI 沒有判分，獸醫會直接看照片。")
    report.ai_status = "done"


def give_up_unfinished(db: Session) -> None:
    """後端重啟時，還沒判完的就不判了，留給獸醫看。"""
    for photo in db.scalars(select(StoolPhoto).where(StoolPhoto.state == "pending")).all():
        settle(db, photo, None, "failed")
    db.commit()


# --- 志工 ---
def take_report(db: Session, user: User, client_id: UUID, animal_id: int, text: str) -> tuple[Report, bool]:
    """照片的回報，不用請 AI 聽。回傳（回報, 是不是新的）；重送時回原本那筆。"""
    new = db.scalar(
        insert(Report)
        .values(client_id=client_id, user_id=user.id, animal_hint_id=animal_id, text=text,
                created_at=seed.demo_now(), ai_status="done", emergency=False, results=[])
        .on_conflict_do_nothing(index_elements=["client_id"]).returning(Report.id)
    )
    if new is not None:
        return db.get(Report, new), True
    old = db.scalar(select(Report).where(Report.client_id == client_id))
    if old.user_id != user.id:
        raise HTTPException(409, "這筆回報的編號已經用過")
    return old, False


@router.post("/stool-photos", status_code=202)
def send(
    client_id: UUID, animal_id: int, loose: Loose, db: Db, user: Volunteer, later: BackgroundTasks,
    raw: Annotated[bytes, Body(media_type="image/jpeg")],
) -> dict[str, int]:
    """回傳回報的 id，之後和說話回報一樣用 /reports/{id} 看結果。"""
    if len(raw) > MAX_BYTES:
        raise HTTPException(413, "照片太大，請用一般大小再拍一張")
    if db.get(Animal, animal_id) is None:
        raise HTTPException(422, "找不到這隻狗")
    db.rollback()
    jpeg, clear = clean(raw, table()["min_sharpness"])
    serialize(db)
    report, new = take_report(db, user, client_id, animal_id, PREFIX + SAID[loose])
    if not new:
        return {"id": report.id}
    photo = StoolPhoto(client_id=client_id, report_id=report.id, animal_id=animal_id, user_id=user.id, taken_at=seed.demo_now(), jpeg=jpeg,
                       loose=loose, state="pending" if clear else "unclear", ai_score=None, vet_score=None, vet_id=None, treated=False)
    db.add(photo)
    db.flush()
    if loose in TREAT_AS_LOOSE:
        as_diarrhea(db, photo, user, SAID[loose])
    if not clear:
        say(report, "照片太模糊，AI 沒有判分。方便的話再拍一張給獸醫看。")
    elif loose not in TREAT_AS_LOOSE:
        report.ai_status = "pending"  # 等 AI 判完，才知道要不要改當成拉稀
    db.commit()
    if clear:
        later.add_task(judge, photo.id, client_id)
    return {"id": report.id}


class SampleOut(BaseModel):
    id: str
    label: str


@router.get("/demo/stool-samples", dependencies=[Depends(demo_only)])
def samples() -> list[SampleOut]:
    """台上沒有真的便便可以拍，用這幾張示範。"""
    return [SampleOut(id=s["id"], label=s["label"]) for s in table()["samples"]]


@router.get("/demo/stool-samples/{sample_id}", dependencies=[Depends(demo_only)])
def sample(sample_id: str) -> Response:
    if sample_id not in {s["id"] for s in table()["samples"]}:
        raise HTTPException(404, "找不到這張照片")
    return Response((settings.mock_dir / "stool" / f"{sample_id}.jpg").read_bytes(), media_type="image/jpeg")


# --- 獸醫 ---
class PhotoOut(BaseModel):
    id: int
    at: str
    animal: PatientOut
    user_name: str
    loose: Loose
    state: Literal["pending", "scored", "unclear", "failed"]
    ai_score: float | None
    vet_score: float | None
    vet_name: str | None
    action: Action | None  # 依獸醫的分數；沒有就依 AI 的
    paused: bool
    case_id: int | None  # 這隻狗還沒結束的案件


class ScoreRow(BaseModel):
    score: float
    label: str
    action: Action


class PhotoListOut(BaseModel):
    now: str
    photos: list[PhotoOut]
    scores: list[ScoreRow]
    approved_by_vet: bool


def rows(db: Session, *where) -> list[PhotoOut]:
    paused, cases = set(), {}
    for e in db.scalars(select(HealthEvent).where(HealthEvent.released_at.is_(None)).order_by(HealthEvent.id.desc())):
        paused.add(e.animal_id)
        if e.status in OPEN_CASE:
            cases[e.animal_id] = e.id
    people = dict(db.execute(select(User.id, User.name)).all())
    tz = seed.demo_now().tzinfo
    found = db.execute(
        select(StoolPhoto, Animal).join(Animal, Animal.id == StoolPhoto.animal_id).where(*where)
        .options(defer(StoolPhoto.jpeg)).order_by(StoolPhoto.id.desc()).limit(LIST_LIMIT)
    )
    return [
        PhotoOut(
            id=p.id, at=p.taken_at.astimezone(tz).isoformat(), animal=PatientOut.of(a), user_name=people[p.user_id], loose=p.loose, state=p.state,
            ai_score=p.ai_score, vet_score=p.vet_score, vet_name=people.get(p.vet_id), paused=a.id in paused, case_id=cases.get(a.id),
            action=action_of(p.ai_score if p.vet_score is None else p.vet_score),
        )
        for p, a in found
    ]


@router.get("/stool-photos")
def list_photos(db: Db, _: Vet, animal_id: int | None = None) -> PhotoListOut:
    """新的在前面。"""
    t = table()
    where = () if animal_id is None else (StoolPhoto.animal_id == animal_id,)
    return PhotoListOut(now=seed.demo_now().isoformat(), photos=rows(db, *where), scores=t["scores"], approved_by_vet=t["approved_by_vet"])


@router.get("/stool-photos/{photo_id}/image")
def image(photo_id: int, db: Db, _: Vet) -> Response:
    jpeg = db.scalar(select(StoolPhoto.jpeg).where(StoolPhoto.id == photo_id))
    if jpeg is None:
        raise HTTPException(404, "找不到這張照片")
    return Response(jpeg, media_type="image/jpeg", headers={"Cache-Control": "no-store"})


class ScoreIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    score: float


@router.put("/stool-photos/{photo_id}/score")
def set_score(photo_id: int, body: ScoreIn, db: Db, user: Vet) -> PhotoOut:
    """獸醫改分數。改高會先暫停；改低不會解除暫停，要到案件按「可以放風」。"""
    if (action := action_of(body.score)) is None:
        raise HTTPException(422, "沒有這個分數")
    serialize(db)
    photo = db.get(StoolPhoto, photo_id, populate_existing=True)
    if photo is None:
        raise HTTPException(404, "找不到這張照片")
    if photo.vet_score != body.score:
        audit(db, user, "stool.score", f"stool:{photo.id}", {"ai": photo.ai_score, "vet": photo.vet_score}, {"vet": body.score})
        photo.vet_score, photo.vet_id = body.score, user.id
        if action == "diarrhea" and not photo.treated:
            as_diarrhea(db, photo, user, f"{user.name}看便便照片判 {body.score:g} 分", "獸醫看過照片，先當成拉稀")
    db.flush()
    out = rows(db, StoolPhoto.id == photo_id)[0]
    db.commit()
    return out
