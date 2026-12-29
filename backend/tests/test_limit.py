"""很多畫面同時連線時，不會互相卡住。"""
import asyncio

from app.db import MAX_REQUESTS, engine
from app.limit import LimitRequests


def test_fewer_requests_than_connections():
    assert MAX_REQUESTS < engine.pool.size() + engine.pool._max_overflow


def run(app, n):
    async def go():
        limited = LimitRequests(app)

        async def send(_):
            pass

        return await asyncio.wait_for(
            asyncio.gather(*(limited({"type": "http"}, None, send) for _ in range(n)), return_exceptions=True), 5)

    return asyncio.run(go())


def test_never_more_than_the_limit_and_everyone_gets_served():
    now = most = served = 0

    async def app(scope, receive, send):
        nonlocal now, most, served
        now += 1
        most = max(most, now)
        await asyncio.sleep(0.001)
        now -= 1
        served += 1
        await send({"type": "http.response.body"})

    run(app, MAX_REQUESTS * 5)
    assert most == MAX_REQUESTS and served == MAX_REQUESTS * 5


def test_background_work_does_not_hold_a_slot():
    answered = 0

    async def app(scope, receive, send):
        nonlocal answered
        await send({"type": "http.response.body"})
        answered += 1
        while answered < MAX_REQUESTS * 2:  # 背景工作要等所有人都回覆了才做完
            await asyncio.sleep(0)

    run(app, MAX_REQUESTS * 2)
    assert answered == MAX_REQUESTS * 2


def test_a_crash_gives_the_slot_back():
    async def app(scope, receive, send):
        raise RuntimeError

    assert len(run(app, MAX_REQUESTS * 3)) == MAX_REQUESTS * 3
