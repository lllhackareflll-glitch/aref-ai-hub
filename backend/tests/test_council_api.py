"""Council API tests (mock chain only — see fake_chain.py)."""
import json
import time

import pytest
from fastapi.testclient import TestClient

from app.council import orchestrator, providers
from app.database import get_db
from app.main import app
from tests.fake_chain import FakeChain

client = TestClient(app)


@pytest.fixture(autouse=True)
def _isolate_db(session_factory, monkeypatch):
    """Route request-scoped DB and the orchestrator thread to the temp DB,
    and the provider chain to the mock (no real network, no real keys)."""
    db = session_factory()

    def _override():
        try:
            yield db
        finally:
            pass

    app.dependency_overrides[get_db] = _override
    monkeypatch.setattr(orchestrator, "SessionLocal", session_factory)
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    from app.council import router as council_router
    monkeypatch.setattr(council_router, "SessionLocal", session_factory)
    monkeypatch.setattr(orchestrator, "build_chain", lambda: FakeChain())
    for k in ("GROQ_API_KEY", "GEMINI_API_KEY", "OPENROUTER_API_KEY",
              "CLOUDFLARE_API_TOKEN", "OLLAMA_API_KEY"):
        monkeypatch.delenv(k, raising=False)
    yield
    app.dependency_overrides.pop(get_db, None)
    db.close()


def _poll_done(session_id, timeout=15):
    deadline = time.time() + timeout
    while time.time() < deadline:
        r = client.get(f"/council/sessions/{session_id}")
        assert r.status_code == 200, r.text
        if r.json()["status"] in ("done", "failed", "cancelled"):
            return r.json()
        time.sleep(0.2)
    raise AssertionError(f"session {session_id} did not finish in {timeout}s")


def test_health_shape():
    r = client.get("/council/health")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] in ("ok", "degraded")
    assert body["version"]
    names = {p["name"] for p in body["providers"]}
    assert {"groq", "gemini", "openrouter", "cloudflare",
            "pollinations", "ollama"} <= names
    groq = next(p for p in body["providers"] if p["name"] == "groq")
    assert groq["status"] == "no_key"  # no key set in this test env
    assert groq["configured"] is False
    for p in body["providers"]:
        assert p["status"] in ("ok", "no_key", "invalid_key", "rate_limited")
        assert isinstance(p["dailyUsed"], int)
        assert isinstance(p["dailyLimit"], int)


def test_create_and_run_full_session():
    r = client.post("/council/sessions", json={
        "title": "تست API",
        "message": "بهترین راه افزایش فروش چیست؟",
        "settings": {"maxRounds": 1, "tokenBudget": 60000},
    })
    assert r.status_code == 201, r.text
    sid = r.json()["sessionId"]
    assert r.json()["status"] == "running"
    body = _poll_done(sid)
    assert body["status"] == "done"
    assert body["title"] == "تست API"
    assert body["tokenUsage"]["budget"] == 60000
    assert body["tokenUsage"]["total"] > 0
    assert body["summary"] is not None
    for key in ("requestSummary", "research", "bestSolution", "reasons",
                "dissent", "risks", "confidence", "nextSteps"):
        assert key in body["summary"]
    assert body["votes"], "votes must be recorded"
    types = {m["type"] for m in body["messages"]}
    assert {"user", "agent", "vote", "final"} <= types
    assert body["isArchived"] is False


def test_list_and_archive_filter():
    r1 = client.post("/council/sessions", json={
        "title": "A", "message": "m",
        "settings": {"maxRounds": 1, "tokenBudget": 60000}})
    sid = r1.json()["sessionId"]
    _poll_done(sid)
    r = client.get("/council/sessions")
    assert r.status_code == 200
    assert any(s["sessionId"] == sid for s in r.json())
    r = client.post(f"/council/sessions/{sid}/archive")
    assert r.json() == {"ok": True, "isArchived": True}
    archived = client.get("/council/sessions?archived=true").json()
    assert any(s["sessionId"] == sid for s in archived)
    active = client.get("/council/sessions?archived=false").json()
    assert not any(s["sessionId"] == sid for s in active)
    r = client.post(f"/council/sessions/{sid}/restore")
    assert r.json() == {"ok": True, "isArchived": False}


def test_message_idempotency():
    r = client.post("/council/sessions", json={
        "title": "idem", "message": "m",
        "settings": {"maxRounds": 1, "tokenBudget": 60000}})
    sid = r.json()["sessionId"]
    headers = {"Idempotency-Key": "key-123"}
    r1 = client.post(f"/council/sessions/{sid}/messages",
                     json={"content": "پیام تکراری"}, headers=headers)
    assert r1.json()["ok"] is True
    r2 = client.post(f"/council/sessions/{sid}/messages",
                     json={"content": "پیام تکراری"}, headers=headers)
    assert r2.json()["duplicate"] is True
    assert r2.json()["messageId"] == r1.json()["messageId"]
    body = client.get(f"/council/sessions/{sid}").json()
    assert sum(1 for m in body["messages"]
               if m["content"] == "پیام تکراری") == 1
    _poll_done(sid)


def test_cancel_session():
    r = client.post("/council/sessions", json={
        "title": "cancel", "message": "m",
        "settings": {"maxRounds": 5, "tokenBudget": 60000}})
    sid = r.json()["sessionId"]
    r = client.post(f"/council/sessions/{sid}/cancel")
    assert r.status_code == 200
    assert r.json() == {"status": "cancelled"}
    body = client.get(f"/council/sessions/{sid}").json()
    assert body["status"] == "cancelled"
    assert any("لغو شد" in m["content"] for m in body["messages"])


def test_get_unknown_session_404():
    assert client.get("/council/sessions/nope").status_code == 404
    assert client.post("/council/sessions/nope/cancel").status_code == 404


def test_sse_stream_done_session():
    r = client.post("/council/sessions", json={
        "title": "sse", "message": "m",
        "settings": {"maxRounds": 1, "tokenBudget": 60000}})
    sid = r.json()["sessionId"]
    _poll_done(sid)
    with client.stream("GET", f"/council/sessions/{sid}/events") as resp:
        assert resp.status_code == 200
        assert "text/event-stream" in resp.headers["content-type"]
        text = resp.read().decode()
    assert "data:" in text
    assert "event: done" in text


def test_create_session_with_agent_specs_uses_them():
    """H2 wiring (API level): POST with `agents` stores the specs and
    the run uses their roles/prompts instead of the bare ids — the
    app's `council-agent-<role>` ids resolve to real roles, not
    specialist, and the vote + summary cycle completes."""
    r = client.post("/council/sessions", json={
        "title": "تست", "message": "بهترین راه برای افزایش فروش چیست؟",
        "agentIds": ["council-agent-manager", "council-agent-chief"],
        "agents": [
            {"id": "council-agent-manager", "name": "مدیر کل",
             "role": "manager", "systemPrompt": "پرامپت سفارشی مدیر"},
            {"id": "council-agent-chief", "name": "رئیس شورا",
             "role": "chief", "systemPrompt": "پرامپت سفارشی رئیس"},
        ],
        "settings": {"maxRounds": 1, "tokenBudget": 60000},
    })
    assert r.status_code == 201, r.text
    sid = r.json()["sessionId"]
    body = _poll_done(sid)
    assert body["status"] == "done"
    assert {m["agentId"] for m in body["messages"] if m["type"] == "agent"} <= {
        "council-agent-manager", "council-agent-chief"}
    assert body["summary"] is not None
    assert "مخالف" in body["summary"]["dissent"]  # dissent preserved


def test_backup_sqlite(tmp_path, monkeypatch):
    from app.config import settings
    db_path = tmp_path / "council_test.db"
    db_path.write_bytes(b"fake-sqlite-bytes")
    monkeypatch.setattr(settings, "database_url", f"sqlite:///{db_path}")
    r = client.post("/council/admin/backup")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["ok"] is True
    assert body["size"] == len(b"fake-sqlite-bytes")
    import os
    assert os.path.exists(body["path"])
    os.remove(body["path"])
