"""同時處理的請求數要有上限，而且比資料庫連線少。

每個請求查完身分後會握著連線，再等執行緒繼續做。同時來太多時，執行緒全在等連線，
握著連線的又等不到執行緒，就會一起卡到逾時（後端重啟、所有畫面同時重新連線時發生過）。
超過上限的先排隊，不佔連線。
"""
import asyncio

from .db import MAX_REQUESTS


class LimitRequests:
    def __init__(self, app):
        self.app = app
        self.slots = asyncio.Semaphore(MAX_REQUESTS)

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        await self.slots.acquire()
        held = True

        def free():
            nonlocal held
            if held:
                held = False
                self.slots.release()

        async def send_then_free(message):
            await send(message)
            # 回覆送完就讓位，不等背景工作（問 AI 要好幾秒）
            if message["type"] == "http.response.body" and not message.get("more_body"):
                free()

        try:
            await self.app(scope, receive, send_then_free)
        finally:
            free()
