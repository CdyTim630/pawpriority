"""真的呼叫 Gemini。只有這個檔案可以 import google.genai。只能送 mock data。"""
import base64

from google import genai
from google.genai import types

from ..config import settings
from . import TIMEOUT_S, facts, prompts, sheet, stool, summary, wording

class GeminiProvider:
    def __init__(self) -> None:
        key = settings.gemini_api_key.get_secret_value()
        if not key:
            raise RuntimeError("AI_MODE=gemini 但沒有設定 GEMINI_API_KEY")
        self.client = genai.Client(
            api_key=key,
            # 重試由 app/ai/__init__.py 控制，SDK 不要自己再重試
            http_options=types.HttpOptions(retry_options=types.HttpRetryOptions(attempts=1)),
        )

    def _ask(self, content: list[dict], **more) -> str:
        got = self.client.interactions.create(
            model=settings.gemini_model,
            input=content,
            generation_config={"thinking_level": "low"},
            store=False,  # 不留在 Google 的互動紀錄裡
            timeout=TIMEOUT_S,
            **more,
        )
        return got.output_text or ""

    def transcribe(self, wav: bytes, dogs: list[str], people: list[str]) -> str:
        audio = {"type": "audio", "data": base64.b64encode(wav).decode(), "mime_type": "audio/wav"}
        return self._ask([{"type": "text", "text": prompts.HEAR + prompts.names_for_hearing(dogs, people)}, audio])

    def parse(self, text: str, names: dict[int, str], hint: int | None) -> str:
        return self._json(prompts.parsing(text, names, hint), facts.schema())

    def fill_sheet(self, text: str, names: dict[int, str], animal_id: int) -> str:
        return self._json(sheet.prompt(text, names, animal_id), sheet.schema())

    def summarize(self, lines: list[str], name: str) -> str:
        return self._json(prompts.summarizing(lines, name), summary.schema())

    def reword(self, text: str) -> str:
        return self._json(prompts.rewording(text), wording.schema())

    def score_stool(self, jpeg: bytes) -> str:
        photo = {"type": "image", "data": base64.b64encode(jpeg).decode(), "mime_type": "image/jpeg"}
        return self._json(stool.prompt(), stool.schema(), photo)

    def _json(self, prompt: str, schema: dict, *more: dict) -> str:
        return self._ask(
            [{"type": "text", "text": prompt}, *more],
            response_format={"type": "text", "mime_type": "application/json", "schema": schema},
        )
