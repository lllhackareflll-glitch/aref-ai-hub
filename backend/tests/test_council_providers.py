"""Provider chain tests with httpx MockTransport (no real network)."""
import json

import httpx
import pytest

from app.council import providers
from app.council.providers import ProviderChain, ProviderError


def _openai_ok(model="openai/gpt-oss-120b"):
    def handler(request):
        return httpx.Response(200, json={
            "choices": [{"message": {"content": "پاسخ تست"}}],
            "usage": {"prompt_tokens": 100, "completion_tokens": 50},
        })
    return handler


def _transport(handler):
    return httpx.MockTransport(handler)


@pytest.fixture(autouse=True)
def _clean_provider_state(session_factory, monkeypatch):
    providers._auth_error.clear()
    providers._last_429_at.clear()
    providers._minute_windows.clear()
    providers._last_pollinations_at = 0.0  # reset the 45s per-IP gap
    # Usage counters go to the temp test DB, never the dev DB.
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    yield
    providers._auth_error.clear()
    providers._last_429_at.clear()
    providers._minute_windows.clear()
    providers._last_pollinations_at = 0.0


@pytest.fixture()
def no_keys(monkeypatch):
    for k in ("GROQ_API_KEY", "GEMINI_API_KEY", "GOOGLE_AI_STUDIO_API_KEY",
              "OPENROUTER_API_KEY", "CLOUDFLARE_API_TOKEN",
              "CLOUDFLARE_ACCOUNT_ID", "OLLAMA_API_KEY"):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.delenv("COUNCIL_ENABLE_OLLAMA", raising=False)


def test_no_keys_falls_back_to_pollinations(monkeypatch, no_keys):
    """With no API key at all, the keyless Pollinations fallback still
    answers (emergency fallback). A second immediate call hits the
    45s gap, so then the chain honestly reports no provider available."""
    chain = ProviderChain(transport=_transport(_openai_ok()))
    out = chain.complete([{"role": "user", "content": "سلام"}])
    assert out.provider == "pollinations"
    with pytest.raises(ProviderError, match="no inference provider"):
        chain.complete([{"role": "user", "content": "سلام"}])


def test_failover_429_then_402_then_success(monkeypatch, session_factory,
                                            no_keys):
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    monkeypatch.setenv("GROQ_API_KEY", "test-groq")
    monkeypatch.setenv("GEMINI_API_KEY", "test-gemini")
    monkeypatch.setenv("OPENROUTER_API_KEY", "test-or")

    def handler(request):
        url = str(request.url)
        if "groq" in url:
            return httpx.Response(429, json={"error": "rate limited"})
        if "generativelanguage" in url:
            return httpx.Response(402, json={"error": "quota"})
        if "openrouter" in url:
            return httpx.Response(200, json={
                "choices": [{"message": {"content": "پاسخ اوپن‌روتر"}}],
                "usage": {"prompt_tokens": 10, "completion_tokens": 5},
            })
        return httpx.Response(404, json={})

    chain = ProviderChain(transport=_transport(handler))
    out = chain.complete([{"role": "user", "content": "سلام"}])
    assert out.provider == "openrouter"
    assert out.text == "پاسخ اوپن‌روتر"
    # Usage was recorded durably for the provider that answered.
    usage = providers.get_daily_usage("openrouter", db=session_factory())
    assert usage["requests"] == 1
    assert usage["tokens"] == 15


def test_auth_error_marks_invalid_key(monkeypatch, session_factory, no_keys):
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    monkeypatch.setenv("GROQ_API_KEY", "bad-key")

    def handler(request):
        return httpx.Response(401, json={"error": "invalid key"})

    chain = ProviderChain(transport=_transport(handler))
    with pytest.raises(ProviderError):
        chain.complete([{"role": "user", "content": "سلام"}])
    statuses = {p["name"]: p for p in providers.provider_statuses(db=session_factory())}
    assert statuses["groq"]["status"] == "invalid_key"
    assert statuses["groq"]["configured"] is True


def test_health_no_key(monkeypatch, session_factory, no_keys):
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    statuses = {p["name"]: p for p in providers.provider_statuses(db=session_factory())}
    assert statuses["groq"]["status"] == "no_key"
    assert statuses["groq"]["configured"] is False
    assert statuses["gemini"]["status"] == "no_key"
    assert statuses["openrouter"]["status"] == "no_key"
    # Pollinations needs no key; ollama is paid + opt-in only.
    assert statuses["pollinations"]["configured"] is True
    assert statuses["ollama"]["configured"] is False


def test_ollama_never_used_without_opt_in(monkeypatch, session_factory, no_keys):
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    monkeypatch.setenv("OLLAMA_API_KEY", "test-ollama")
    # COUNCIL_ENABLE_OLLAMA is NOT set -> ollama must be skipped; the
    # keyless Pollinations fallback answers instead.
    calls = []

    def handler(request):
        calls.append(str(request.url))
        return httpx.Response(200, json={"message": {"content": "ollama!"}})

    chain = ProviderChain(transport=_transport(handler))
    out = chain.complete([{"role": "user", "content": "سلام"}])
    assert out.provider == "pollinations"
    assert not any("ollama.com" in u for u in calls)


def test_live_model_list_falls_back(monkeypatch, no_keys):
    monkeypatch.setenv("GROQ_API_KEY", "test-groq")

    def handler(request):
        return httpx.Response(500, json={})

    chain = ProviderChain(transport=_transport(handler))
    models = chain.list_models_live("groq")
    assert models == ["openai/gpt-oss-120b", "openai/gpt-oss-20b",
                      "qwen/qwen3-32b"]


def test_live_model_list_openrouter_free_filter(monkeypatch, no_keys):
    def handler(request):
        return httpx.Response(200, json={"data": [
            {"id": "meta-llama/llama-3.3-70b-instruct:free"},
            {"id": "openai/gpt-4o"},  # paid: must be filtered out
            {"id": "deepseek/deepseek-r1:free"},
        ]})

    chain = ProviderChain(transport=_transport(handler))
    models = chain.list_models_live("openrouter")
    assert models == ["meta-llama/llama-3.3-70b-instruct:free",
                      "deepseek/deepseek-r1:free"]


def test_pollinations_prompt_never_in_url(monkeypatch, session_factory, no_keys):
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    seen = []

    def handler(request):
        seen.append(request)
        return httpx.Response(200, text="پاسخ پولینیشن",
                              headers={"content-type": "text/plain"})

    chain = ProviderChain(transport=_transport(handler))
    out = chain.complete([{"role": "user", "content": "SECRET-PROMPT-XYZ"}])
    assert out.provider == "pollinations"
    assert out.text == "پاسخ پولینیشن"
    assert len(seen) == 1
    assert seen[0].method == "POST"
    assert "SECRET-PROMPT-XYZ" not in str(seen[0].url)
    assert "SECRET-PROMPT-XYZ" in seen[0].content.decode()


def test_empty_response_fails_over_to_next_provider(
        monkeypatch, session_factory, no_keys):
    """Fix 3 (defect A): a provider that answers HTTP 200 with empty
    content is a failed inference, not a success. Live session
    e820d876: Groq's gpt-oss returned empty content for 4 of 6 vote
    calls (a reasoning model can spend its whole max_tokens budget
    on reasoning), and the chain returned the empty completion as if
    it had succeeded. The chain must try the next model/provider
    instead — and must record the prompt tokens the empty call did
    spend."""
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    monkeypatch.setenv("GROQ_API_KEY", "test-groq")
    monkeypatch.setenv("GEMINI_API_KEY", "test-gemini")

    def handler(request):
        url = str(request.url)
        if "groq" in url:
            return httpx.Response(200, json={
                "choices": [{"message": {"content": ""}}],
                "usage": {"prompt_tokens": 100, "completion_tokens": 0},
            })
        if "generativelanguage" in url:
            return httpx.Response(200, json={
                "choices": [{"message": {"content": "پاسخ جمینای"}}],
                "usage": {"prompt_tokens": 10, "completion_tokens": 5},
            })
        return httpx.Response(404, json={})

    chain = ProviderChain(transport=_transport(handler))
    out = chain.complete([{"role": "user", "content": "سلام"}])
    assert out.provider == "gemini"
    assert out.text == "پاسخ جمینای"
    # All three Groq models were tried and came back empty; the
    # prompt tokens they spent are recorded honestly.
    groq_usage = providers.get_daily_usage("groq", db=session_factory())
    assert groq_usage["requests"] == 3
    # 3 x (100 prompt tokens + 1 token: completion_tokens 0 falls
    # through to estimate_tokens("") == 1 in _openai_usage).
    assert groq_usage["tokens"] == 303
    gemini_usage = providers.get_daily_usage("gemini", db=session_factory())
    assert gemini_usage["requests"] == 1
    assert gemini_usage["tokens"] == 15


def test_all_providers_empty_raises(monkeypatch, session_factory, no_keys):
    """Fix 3 (defect A): when every configured provider returns an
    empty response, the chain must raise an honest ProviderError —
    never return a silent empty completion for the orchestrator to
    mistake for a failure with no cause."""
    monkeypatch.setattr(providers, "SessionLocal", session_factory)
    monkeypatch.setenv("GROQ_API_KEY", "test-groq")
    monkeypatch.setenv("GEMINI_API_KEY", "test-gemini")

    def handler(request):
        url = str(request.url)
        if "groq" in url or "generativelanguage" in url:
            return httpx.Response(200, json={
                "choices": [{"message": {"content": "   "}}],
                "usage": {"prompt_tokens": 10, "completion_tokens": 0},
            })
        if "text.pollinations.ai" in url:
            return httpx.Response(200, json={
                "choices": [{"message": {"content": ""}}],
            })
        return httpx.Response(404, json={})

    chain = ProviderChain(transport=_transport(handler))
    with pytest.raises(ProviderError, match="empty"):
        chain.complete([{"role": "user", "content": "سلام"}])
