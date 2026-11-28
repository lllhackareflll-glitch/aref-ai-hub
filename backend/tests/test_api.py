from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_health():
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json()["status"] in ("ok", "degraded")


def test_providers_list():
    r = client.get("/providers")
    assert r.status_code == 200
    slugs = [p["slug"] for p in r.json()]
    assert "muse" in slugs and "grok" in slugs and "chatgpt" in slugs
    muse = [p for p in r.json() if p["slug"] == "muse"][0]
    assert muse["has_public_api"] is False  # honest: no public API
