import json
from typing import Any

import httpx

from app.core.config import Settings, get_settings


class AIProviderNotConfigured(RuntimeError):
    """Raised when an external model has not been explicitly enabled."""


class AIProviderError(RuntimeError):
    """Raised when the configured model provider cannot return valid JSON."""


def _provider_config(settings: Settings) -> tuple[str, str, str]:
    if not settings.ai_enabled or not settings.ai_data_processing_approved:
        raise AIProviderNotConfigured("External AI is disabled or data processing is not approved")
    if not settings.ai_base_url or not settings.ai_api_key or not settings.ai_model:
        raise AIProviderNotConfigured("AI provider URL, API key, and model must be configured")
    return (
        str(settings.ai_base_url).rstrip("/") + "/chat/completions",
        settings.ai_api_key.get_secret_value(),
        settings.ai_model,
    )


async def generate_json(
    *,
    system_prompt: str,
    user_payload: dict[str, Any],
    settings: Settings | None = None,
    transport: httpx.AsyncBaseTransport | None = None,
) -> dict[str, Any]:
    config = settings or get_settings()
    endpoint, api_key, model = _provider_config(config)
    timeout = httpx.Timeout(config.ai_timeout_seconds)

    try:
        async with httpx.AsyncClient(timeout=timeout, transport=transport) as client:
            response = await client.post(
                endpoint,
                headers={"Authorization": f"Bearer {api_key}", "Content-Type": "application/json"},
                json={
                    "model": model,
                    "temperature": 0.1,
                    "response_format": {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": system_prompt},
                        {"role": "user", "content": json.dumps(user_payload, ensure_ascii=False)},
                    ],
                },
            )
            response.raise_for_status()
            body = response.json()
            content = body["choices"][0]["message"]["content"]
            parsed = json.loads(content)
    except AIProviderNotConfigured:
        raise
    except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError) as exc:
        raise AIProviderError("AI provider request failed or returned invalid JSON") from exc

    if not isinstance(parsed, dict):
        raise AIProviderError("AI provider must return a JSON object")
    return parsed
