"""資料表。欄位名稱和 mock/*.json 相同；其他表在用到的里程碑再加。"""
from datetime import date, datetime, time
from uuid import UUID

from sqlalchemy import CheckConstraint, PrimaryKeyConstraint, DateTime, ForeignKey, Index, UniqueConstraint, text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from .db import Base


def one_of(column: str, *values: str) -> CheckConstraint:
    return CheckConstraint(f"{column} IN ({', '.join(repr(v) for v in values)})", name=f"ck_{column}")


class Animal(Base):
    __tablename__ = "animals"
    id: Mapped[int] = mapped_column(primary_key=True)
    shelter_no: Mapped[str] = mapped_column(unique=True)  # 格式見 shelter_no.py
    name: Mapped[str]
    species: Mapped[str]
    sex: Mapped[str]
    zone: Mapped[str]
    cage: Mapped[str]
    last_walk: Mapped[date | None]
    note: Mapped[str | None]
    breed: Mapped[str]
    coat: Mapped[str]
    birth_year: Mapped[int]  # 估計值，畫面寫「約」
    weight_kg: Mapped[float]
    neutered: Mapped[bool]
    intake_date: Mapped[date]
    intake_from: Mapped[str]


class User(Base):
    __tablename__ = "users"
    __table_args__ = (one_of("role", "volunteer", "lead", "vet"),)
    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str]
    role: Mapped[str]
    senior: Mapped[bool]


class Round(Base):
    __tablename__ = "rounds"
    __table_args__ = (UniqueConstraint("date", "seq"),)
    id: Mapped[int] = mapped_column(primary_key=True)
    date: Mapped[date]
    seq: Mapped[int]
    start: Mapped[time]
    end: Mapped[time]
    capacity: Mapped[int]


class Shift(Base):
    """志工某一天從幾點待到幾點。排班只會用整輪都在這段時間內的人。"""
    __tablename__ = "shifts"
    __table_args__ = (PrimaryKeyConstraint("user_id", "date"), CheckConstraint('"start" < "end"', name="ck_shift_order"))
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    date: Mapped[date]
    start: Mapped[time]
    end: Mapped[time]
    absent: Mapped[bool] = mapped_column(default=False)  # 原本會來，後來說不來；時段留著，方便改回來


class Rule(Base):
    __tablename__ = "rules"
    __table_args__ = (
        one_of("type", "needs", "conflict", "handler"),
        one_of("status", "held", "pending", "active", "rejected", "lifted"),
        CheckConstraint("(type IN ('needs', 'conflict')) = (with_id IS NOT NULL)", name="ck_with_id"),
        CheckConstraint("(type = 'handler') = (handler IS NOT NULL)", name="ck_handler"),
    )
    id: Mapped[int] = mapped_column(primary_key=True)
    type: Mapped[str]
    animal_id: Mapped[int] = mapped_column(ForeignKey("animals.id"))
    with_id: Mapped[int | None] = mapped_column(ForeignKey("animals.id"))
    handler: Mapped[str | None]
    status: Mapped[str]
    source: Mapped[str]
    quote: Mapped[str | None]
    confirmed_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"))


class HealthEvent(Base):
    __tablename__ = "health_events"
    __table_args__ = (
        one_of("level", "red", "orange", "yellow", "green"),
        one_of("status", "waiting", "in_care", "at_hospital", "released", "closed_paused", "withdrawn"),
        CheckConstraint("(status = 'released') = (released_at IS NOT NULL)", name="ck_released"),
    )
    id: Mapped[int] = mapped_column(primary_key=True)
    animal_id: Mapped[int | None] = mapped_column(ForeignKey("animals.id"))
    symptoms: Mapped[list[str]] = mapped_column(JSONB)
    level: Mapped[str]
    infectious: Mapped[bool]
    status: Mapped[str]
    opened_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    report_quotes: Mapped[list[str]] = mapped_column(JSONB)
    manual_order: Mapped[int | None]  # 獸醫排過的位置；null 是照級別自動排
    summary: Mapped[dict | None] = mapped_column(JSONB(none_as_null=True))  # AI 整理的，格式見 ai/summary.py
    summary_key: Mapped[str | None]  # 摘要是根據哪些紀錄寫的；對不上就是舊的
    released_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    released_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"))


class Report(Base):
    """志工的一次回報。原文永遠保留。"""
    __tablename__ = "reports"
    __table_args__ = (one_of("ai_status", "pending", "done", "needs_human"),)
    id: Mapped[int] = mapped_column(primary_key=True)
    client_id: Mapped[UUID] = mapped_column(unique=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    animal_hint_id: Mapped[int | None] = mapped_column(ForeignKey("animals.id"))
    text: Mapped[str]
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ai_status: Mapped[str] = mapped_column(default="pending")
    emergency: Mapped[bool] = mapped_column(default=False)
    results: Mapped[list[dict]] = mapped_column(JSONB, default=list)  # 給志工看的處理結果
    resolved_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"))  # needs_human 由帶班者處理完
    disputed: Mapped[bool] = mapped_column(default=False)  # 志工說 AI 聽錯了


class StoolPhoto(Base):
    """志工拍的便便。結果接在同一筆 Report 上。"""
    __tablename__ = "stool_photos"
    __table_args__ = (one_of("loose", "yes", "no", "unsure"), one_of("state", "pending", "scored", "unclear", "failed"))
    id: Mapped[int] = mapped_column(primary_key=True)
    client_id: Mapped[UUID] = mapped_column(unique=True)
    report_id: Mapped[int] = mapped_column(ForeignKey("reports.id"), unique=True)
    animal_id: Mapped[int] = mapped_column(ForeignKey("animals.id"), index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    taken_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    jpeg: Mapped[bytes]  # 已縮小、已去掉拍攝地點
    loose: Mapped[str]  # 志工回答「是不是稀的？」
    state: Mapped[str]  # AI 判分到哪了；unclear 是看不清楚
    ai_score: Mapped[float | None]
    vet_score: Mapped[float | None]
    vet_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    treated: Mapped[bool]  # 已經因為這張照片當成拉稀處理


class WoundPhoto(Base):
    """志工拍的傷口，AI 不看。部位和大小的代號在 mock/wound_form.json；是哪個案件看 report_id。"""
    __tablename__ = "wound_photos"
    id: Mapped[int] = mapped_column(primary_key=True)
    report_id: Mapped[int] = mapped_column(ForeignKey("reports.id"), unique=True)
    animal_id: Mapped[int] = mapped_column(ForeignKey("animals.id"), index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    taken_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    jpeg: Mapped[bytes]  # 已縮小、已去掉拍攝地點
    part: Mapped[str]
    size: Mapped[str]
    clear: Mapped[bool]  # 夠不夠清楚


class RuleSource(Base):
    """這條規則是誰說的。同一條規則可以有很多次回報。"""
    __tablename__ = "rule_sources"
    rule_id: Mapped[int] = mapped_column(ForeignKey("rules.id"), primary_key=True)
    report_id: Mapped[int] = mapped_column(ForeignKey("reports.id"), primary_key=True)
    quote: Mapped[str]
    basis: Mapped[str]


class EvaluationRequest(Base):
    """有人覺得規則可以放寬。規則不變，等資深志工評估。"""
    __tablename__ = "evaluation_requests"
    __table_args__ = (CheckConstraint("(report_id IS NULL) <> (question_id IS NULL)", name="ck_one_origin"),)
    id: Mapped[int] = mapped_column(primary_key=True)
    rule_id: Mapped[int] = mapped_column(ForeignKey("rules.id"), unique=True)
    report_id: Mapped[int | None] = mapped_column(ForeignKey("reports.id"))  # 說話回報來的
    question_id: Mapped[int | None] = mapped_column(ForeignKey("questions.id"))  # 回答提問來的
    quote: Mapped[str]


class HealthEventReport(Base):
    __tablename__ = "health_event_reports"
    health_event_id: Mapped[int] = mapped_column(ForeignKey("health_events.id"), primary_key=True)
    report_id: Mapped[int] = mapped_column(ForeignKey("reports.id"), primary_key=True)


class EmergencyAlert(Base):
    __tablename__ = "emergency_alerts"
    id: Mapped[int] = mapped_column(primary_key=True)
    client_id: Mapped[UUID] = mapped_column(unique=True)
    health_event_id: Mapped[int] = mapped_column(ForeignKey("health_events.id"))
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    acked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    acked_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"))


class Question(Base):
    __tablename__ = "questions"
    __table_args__ = (
        one_of("kind", "triage", "rule"),
        CheckConstraint("(kind = 'rule') = (rule_id IS NOT NULL AND schedule_id IS NOT NULL)", name="ck_rule"),
    )
    id: Mapped[int] = mapped_column(primary_key=True)
    kind: Mapped[str]
    asked_to: Mapped[int] = mapped_column(ForeignKey("users.id"))
    report_id: Mapped[int | None] = mapped_column(ForeignKey("reports.id"))
    health_event_id: Mapped[int | None] = mapped_column(ForeignKey("health_events.id"))
    symptom: Mapped[str | None]  # kind = triage：針對哪個症狀
    rule_id: Mapped[int | None] = mapped_column(ForeignKey("rules.id"))  # kind = rule：問哪一條
    schedule_id: Mapped[int | None] = mapped_column(ForeignKey("schedules.id"), unique=True)  # 一份班表最多一題
    more_dogs: Mapped[int | None]  # 放寬的話，多幾隻狗出門
    text: Mapped[str]
    options: Mapped[list[str]] = mapped_column(JSONB)
    answer: Mapped[str | None]


class Schedule(Base):
    """id 就是版本號。同時最多一份草稿、一份已發布。"""
    __tablename__ = "schedules"
    __table_args__ = (
        one_of("status", "draft", "published", "superseded"),
        Index("uq_schedule_live", "status", unique=True, postgresql_where=text("status IN ('draft', 'published')")),
    )
    id: Mapped[int] = mapped_column(primary_key=True)
    status: Mapped[str]
    values: Mapped[dict[str, int]] = mapped_column(JSONB)
    unscheduled: Mapped[dict[str, str]] = mapped_column(JSONB)
    basis: Mapped[dict] = mapped_column(JSONB)  # 排班當下看到的資料，見 basis.py
    created_by: Mapped[int] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    published_by: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Assignment(Base):
    __tablename__ = "assignments"
    __table_args__ = (UniqueConstraint("schedule_id", "round_id", "animal_id"),)
    schedule_id: Mapped[int] = mapped_column(ForeignKey("schedules.id"), primary_key=True)
    round_id: Mapped[int] = mapped_column(ForeignKey("rounds.id"), primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), primary_key=True)
    animal_id: Mapped[int] = mapped_column(ForeignKey("animals.id"))


class CorridorClear(Base):
    """這一輪的狗都回籠、走道清空了。"""
    __tablename__ = "corridor_clears"
    schedule_id: Mapped[int] = mapped_column(ForeignKey("schedules.id"), primary_key=True)
    round_id: Mapped[int] = mapped_column(ForeignKey("rounds.id"), primary_key=True)
    cleared_by: Mapped[int] = mapped_column(ForeignKey("users.id"))
    cleared_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))


class Walk(Base):
    """放風單上的一格：帶出門了沒、回籠了沒。沒有這一筆就是還沒出門。"""
    __tablename__ = "walks"
    round_id: Mapped[int] = mapped_column(ForeignKey("rounds.id"), primary_key=True)
    animal_id: Mapped[int] = mapped_column(ForeignKey("animals.id"), primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    out_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    back_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_walk_before: Mapped[date | None]  # 按錯時，把上次出門的日期改回來


class WalkRecord(Base):
    """一隻狗走完一次的放風單。AI 填的先放 draft，志工按「沒問題」才成為 cells。格子的格式見 walk_form.py。"""
    __tablename__ = "walk_records"
    __table_args__ = (
        UniqueConstraint("round_id", "animal_id"),
        one_of("ai_state", "none", "filling", "filled", "failed"),
        CheckConstraint("(confirmed_at IS NULL) = (cells IS NULL)", name="ck_confirmed"),
    )
    id: Mapped[int] = mapped_column(primary_key=True)
    round_id: Mapped[int | None] = mapped_column(ForeignKey("rounds.id"))  # null 是匯入的舊紀錄
    animal_id: Mapped[int] = mapped_column(ForeignKey("animals.id"), index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))  # 帶的人，也是簽名的人
    date: Mapped[date]
    out_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))  # 送出時照出門、回籠的勾填
    back_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    report_ids: Mapped[list[int]] = mapped_column(JSONB, default=list)  # 根據哪幾次回報填的
    ai_state: Mapped[str]
    draft: Mapped[dict | None] = mapped_column(JSONB(none_as_null=True))
    cells: Mapped[dict | None] = mapped_column(JSONB(none_as_null=True))
    note: Mapped[str]
    confirmed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class DemoShelter(Base):
    """現在示範的是哪一間收容所。只有一列。"""
    __tablename__ = "demo_shelter"

    size: Mapped[str] = mapped_column(primary_key=True)


class AuditLog(Base):
    __tablename__ = "audit_log"
    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    action: Mapped[str]
    target: Mapped[str]
    before: Mapped[dict | None] = mapped_column(JSONB)
    after: Mapped[dict | None] = mapped_column(JSONB)
