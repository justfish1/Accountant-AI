from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_frontend_origin_is_allowed_for_preflight():
    response = client.options(
        "/v1/organizations",
        headers={
            "Origin": "http://localhost:3000",
            "Access-Control-Request-Method": "GET",
            "Access-Control-Request-Headers": "authorization,content-type",
        },
    )
    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == "http://localhost:3000"
    assert response.headers["access-control-allow-credentials"] == "false"
