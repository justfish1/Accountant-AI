from fastapi import FastAPI

app = FastAPI(
    title="ACCOUNTANT AI API",
    version="0.1.0",
    description="Initial API foundation for the ACCOUNTANT AI platform.",
)


@app.get("/health", tags=["system"])
def health_check() -> dict[str, str]:
    """Minimal liveness response without exposing infrastructure details."""
    return {"status": "ok", "service": "accountant-ai-api"}


@app.get("/", tags=["system"])
def root() -> dict[str, str]:
    return {
        "name": "ACCOUNTANT AI",
        "status": "foundation",
        "message": "Accounting functionality is not yet enabled.",
    }
