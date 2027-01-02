from functools import lru_cache

from pydantic import AnyHttpUrl, Field, SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(extra="ignore")

    supabase_url: AnyHttpUrl | None = None
    supabase_publishable_key: str | None = Field(default=None, min_length=1)
    # Server-only key for trusted ETA evidence persistence; never expose to clients.
    supabase_service_role_key: SecretStr | None = None
    frontend_origins: str = "http://localhost:3000"
    # Interactive API documentation is for development; keep it off when hosted.
    api_docs_enabled: bool = False

    # External AI remains disabled unless an operator explicitly configures
    # the provider and approves data processing for the selected service.
    ai_enabled: bool = False
    ai_data_processing_approved: bool = False
    ai_base_url: AnyHttpUrl | None = None
    ai_api_key: SecretStr | None = None
    ai_model: str | None = Field(default=None, min_length=1, max_length=160)
    ai_timeout_seconds: int = Field(default=25, ge=5, le=60)

    # ETA PreProd only; credentials remain server-side.
    eta_preprod_client_id: str | None = Field(default=None, min_length=1, max_length=256)
    eta_preprod_client_secret: SecretStr | None = None
    eta_preprod_intermediary_mode: bool = False
    eta_preprod_timeout_seconds: int = Field(default=20, ge=5, le=60)


@lru_cache
def get_settings() -> Settings:
    return Settings()
