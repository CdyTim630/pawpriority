from collections.abc import Callable
from typing import Annotated

from fastapi import Depends, Header, HTTPException
from sqlalchemy.orm import Session

from .config import settings
from .db import get_db
from .models import User

# scope="function"：回覆送出前就關掉交易。預設會等背景工作（問 AI）做完才關，資料表會一直被佔住
Db = Annotated[Session, Depends(get_db, scope="function")]

ROLE_NAMES = {"volunteer": "志工", "lead": "帶班者", "vet": "獸醫"}


def current_user(db: Db, x_demo_user: Annotated[int | None, Header()] = None) -> User:
    """示範用登入：標頭帶使用者 id。正式版換成真的登入。"""
    user = db.get(User, x_demo_user) if settings.demo_mode and x_demo_user is not None else None
    if user is None:
        raise HTTPException(401, "請先選擇身分")
    return user


CurrentUser = Annotated[User, Depends(current_user)]


def only(*roles: str) -> Callable[[User], User]:
    def check(user: CurrentUser) -> User:
        if user.role not in roles:
            raise HTTPException(403, f"只有{'和'.join(ROLE_NAMES[r] for r in roles)}可以使用")
        return user

    return check


Lead = Annotated[User, Depends(only("lead"))]
Vet = Annotated[User, Depends(only("vet"))]
Staff = Annotated[User, Depends(only("lead", "vet"))]
Volunteer = Annotated[User, Depends(only("volunteer"))]


def demo_only() -> None:
    if not settings.demo_mode:
        raise HTTPException(404)
