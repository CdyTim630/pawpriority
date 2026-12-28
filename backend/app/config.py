from pathlib import Path
from typing import Literal

from pydantic import SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict

ROOT = Path(__file__).resolve().parents[2]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=ROOT / ".env", extra="ignore")

    database_url: str = "postgresql+psycopg://paw:paw@localhost:5433/paw"
    mock_dir: Path = ROOT / "mock"
    demo_mode: bool = True
    ai_mode: Literal["mock", "gemini"] = "mock"
    gemini_api_key: SecretStr = SecretStr("")
    gemini_model: str = "gemini-3.5-flash-lite"
    groq_api_key: SecretStr = SecretStr("")  # 有填才會啟用備援
    groq_model: str = "openai/gpt-oss-120b"
    groq_voice_model: str = "whisper-large-v3"


settings = Settings()
