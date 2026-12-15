from functools import lru_cache

from pydantic import AnyHttpUrl, Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(extra="ignore")

    supabase_url: AnyHttpUrl | None = None
    supabase_publishable_key: str | None = Field(default=None, min_length=1)
    frontend_origins: str = "http://localhost:3000"


@lru_cache
def get_settings() -> Settings:
    return Settings()
