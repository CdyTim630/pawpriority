"""備援：Gemini 失敗時改用 Groq。只能送 mock data。"""
import httpx

from ..config import settings
from . import TIMEOUT_S, facts, prompts, sheet, summary, wording

URL = "https://api.groq.com/openai/v1"


class GroqError(Exception):
    """只帶狀態碼。回應內容可能含有志工說的話，不往外傳。"""

    def __init__(self, status_code: int) -> None:
        super().__init__(status_code)
        self.status_code = status_code


class GroqProvider:
    def __init__(self, transport: httpx.BaseTransport | None = None) -> None:
        key = settings.groq_api_key.get_secret_value()
        if not key:
            raise RuntimeError("沒有設定 GROQ_API_KEY")
        self.http = httpx.Client(base_url=URL, headers={"Authorization": f"Bearer {key}"}, timeout=TIMEOUT_S, transport=transport)

    def _post(self, path: str, **body) -> dict:
        r = self.http.post(path, **body)
        if r.status_code != 200:
            raise GroqError(r.status_code)
        return r.json()

    def transcribe(self, wav: bytes, dogs: list[str], people: list[str]) -> str:
        got = self._post(
            "/audio/transcriptions",
            files={"file": ("voice.wav", wav, "audio/wav")},
            data={
                "model": settings.groq_voice_model,
                "language": "zh",
                "temperature": "0",
                # Whisper 不聽指示，只會模仿這段字：用繁體字和狗名引導
                "prompt": f"以下是台灣繁體中文，狗收容所志工的回報。{prompts.names_for_hearing(dogs, people)}",
            },
        )
        return got["text"]

    def parse(self, text: str, names: dict[int, str], hint: int | None) -> str:
        return self._json(prompts.parsing(text, names, hint), "facts", facts.schema())

    def fill_sheet(self, text: str, names: dict[int, str], animal_id: int) -> str:
        return self._json(sheet.prompt(text, names, animal_id), "sheet", sheet.schema())

    def summarize(self, lines: list[str], name: str) -> str:
        return self._json(prompts.summarizing(lines, name), "summary", summary.schema())

    def reword(self, text: str) -> str:
        return self._json(prompts.rewording(text), "wording", wording.schema())

    def _json(self, prompt: str, name: str, schema: dict) -> str:
        got = self._post(
            "/chat/completions",
            json={
                "model": settings.groq_model,
                "messages": [{"role": "user", "content": prompt}],
                "reasoning_effort": "low",
                "include_reasoning": False,
                "response_format": {"type": "json_schema", "json_schema": {"name": name, "strict": True, "schema": schema}},
            },
        )
        return got["choices"][0]["message"]["content"] or ""
