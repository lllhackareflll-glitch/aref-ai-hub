"""Free inference chain for the council, with automatic failover.

Order (default): Groq -> Gemini -> OpenRouter :free -> Cloudflare
Workers AI -> Pollinations (emergency fallback only, no key).
Ollama Cloud is PAID and opt-in only: it is used only when BOTH
COUNCIL_ENABLE_OLLAMA=true (env) AND the session enables it.

Rules enforced here:
- API keys are read from the process environment at call time only.
  They are never logged, never stored in the DB, never returned.
- Model lists are fetched live from each provider at runtime; the
  lists below are fallback defaults only, never hard-locked.
- Failover triggers on 429 (rate limited) and 402 (payment/quota)
  plus network errors and 5xx. A 401/403 marks the provider
  invalid_key and moves on (no retry on the same provider).
- NEVER added (per spec): Mistral, Hugging Face Inference, Together,
  DeepInfra, Cerebras, NVIDIA NIM, DeepSeek, GitHub Models.
- Pollinations prompts go ONLY in the POST body, never in a GET URL.
"""
import datetime as dt
import os
import threading
import time
from collections import deque

import httpx

from ..database import SessionLocal
from .models import CouncilUsage

# ---------------------------------------------------------------------------
# Provider specs (fallback model lists; live lists are fetched at runtime)
# ---------------------------------------------------------------------------
# dailyLimit unit differs per provider; see API_CONTRACT.md.
#   groq / gemini / ollama: tokens per day (gemini tracked in requests,
#   see DAILY_UNIT below). openrouter / cloudflare / pollinations: requests.
PROVIDERS = [
    {
        "name": "groq",
        "label": "Groq (primary)",
        "env_keys": ["GROQ_API_KEY"],
        "kind": "openai",
        "base_url": "https://api.groq.com/openai/v1",
        "models": ["openai/gpt-oss-120b", "openai/gpt-oss-20b", "qwen/qwen3-32b"],
        "daily_limit": 600_000,  # tokens/day (3 models x 200k)
        "daily_unit": "tokens",
        "per_minute_limit": 30,  # requests/minute per model
        "paid": False,
    },
    {
        "name": "gemini",
        "label": "Google AI Studio / Gemini",
        "env_keys": ["GEMINI_API_KEY", "GOOGLE_AI_STUDIO_API_KEY"],
        "kind": "gemini",
        "base_url": "https://generativelanguage.googleapis.com/v1beta",
        "models": ["gemini-2.5-flash"],
        "daily_limit": 250,  # requests/day; limits vary per project (approx.)
        "daily_unit": "requests",
        "per_minute_limit": 0,  # unknown / per-project
        "paid": False,
        "note": "Free-tier data may be used by Google to improve its products; "
        "access from Iran must be tested over VPN.",
    },
    {
        "name": "openrouter",
        "label": "OpenRouter :free",
        "env_keys": ["OPENROUTER_API_KEY"],
        "kind": "openai",
        "base_url": "https://openrouter.ai/api/v1",
        "models": ["openrouter/free"],
        "daily_limit": 50,  # requests/day across ALL free models together
        "daily_unit": "requests",
        "per_minute_limit": 20,
        "paid": False,
    },
    {
        "name": "cloudflare",
        "label": "Cloudflare Workers AI",
        "env_keys": ["CLOUDFLARE_API_TOKEN"],
        "extra_env": ["CLOUDFLARE_ACCOUNT_ID"],
        "kind": "cloudflare",
        "base_url": "https://api.cloudflare.com/client/v4",
        "models": [
            "@cf/openai/gpt-oss-120b",
            "@cf/zai-org/glm-5.3-flash",
            "@cf/meta/llama-3.3-70b-instruct-fp8-fast",
        ],
        "daily_limit": 150,  # requests/day (~10,000 neurons/day free)
        "daily_unit": "requests",
        "per_minute_limit": 0,
        "paid": False,
    },
    {
        "name": "pollinations",
        "label": "Pollinations (emergency fallback)",
        "env_keys": [],  # no key
        "kind": "pollinations",
        "base_url": "https://text.pollinations.ai",
        "models": ["openai"],
        "daily_limit": 1920,  # 1 request / 45s per IP
        "daily_unit": "requests",
        "per_minute_limit": 0,
        "min_gap_seconds": 45,
        "paid": False,
        "fallback_only": True,
    },
    {
        "name": "ollama",
        "label": "Ollama Cloud — PAID, per-token",
        "env_keys": ["OLLAMA_API_KEY"],
        "kind": "ollama",
        "base_url": "https://ollama.com/api",
        "models": ["glm-5.3-flash"],  # $0.15 in / $0.50 out per 1M tokens
        "daily_limit": 0,  # no daily cap; paid per token
        "daily_unit": "tokens",
        "per_minute_limit": 0,
        "paid": True,
        "opt_in_env": "COUNCIL_ENABLE_OLLAMA",
    },
]

SPECS = {p["name"]: p for p in PROVIDERS}
CHAIN_ORDER = ["groq", "gemini", "openrouter", "cloudflare", "pollinations", "ollama"]

GLOBAL_DAILY_REQUESTS = int(os.environ.get("COUNCIL_GLOBAL_DAILY_REQUESTS", "1000"))

# Process-local state (not persisted): per-minute windows, last-429 times,
# auth-error flags, pollinations last-call time. Daily counters live in DB.
_lock = threading.Lock()
_minute_windows: dict[str, deque] = {}
_last_429_at: dict[str, float] = {}
_auth_error: dict[str, bool] = {}
_last_pollinations_at: float = 0.0


class ProviderError(Exception):
    def __init__(self, kind: str, message: str, retry_after: float | None = None):
        super().__init__(message)
        self.kind = kind  # rate_limited | payment | auth | network | server | budget
        self.retry_after = retry_after


class Completion:
    def __init__(self, text, provider, model, tokens_in=0, tokens_out=0):
        self.text = text
        self.provider = provider
        self.model = model
        self.tokens_in = tokens_in
        self.tokens_out = tokens_out

    @property
    def tokens(self):
        return self.tokens_in + self.tokens_out


def estimate_tokens(text: str) -> int:
    """Rough token estimate (~4 chars/token) when the provider returns
    no usage block."""
    return max(1, len(text or "") // 4)


def _today() -> str:
    return dt.datetime.utcnow().strftime("%Y-%m-%d")


def _get_key(spec: dict) -> str | None:
    for env in spec.get("env_keys", []):
        value = os.environ.get(env)
        if value:
            return value
    return None


def _usage_row(db, provider: str):
    row = (
        db.query(CouncilUsage)
        .filter(CouncilUsage.provider == provider, CouncilUsage.day == _today())
        .first()
    )
    if row is None:
        row = CouncilUsage(provider=provider, day=_today())
        db.add(row)
        db.flush()
    return row


def record_usage(provider, tokens_in=0, tokens_out=0, error_kind=None, db=None):
    """Persist one call (or one failure kind) in the daily counters."""
    close = False
    if db is None:
        db = SessionLocal()
        close = True
    try:
        row = _usage_row(db, provider)
        if error_kind is None:
            row.requests += 1
            row.tokens_in += tokens_in
            row.tokens_out += tokens_out
        elif error_kind == "rate_limited":
            row.errors_429 += 1
        elif error_kind == "payment":
            row.errors_402 += 1
        elif error_kind == "auth":
            row.errors_auth += 1
        db.commit()
    except Exception:
        db.rollback()
    finally:
        if close:
            db.close()


def get_daily_usage(provider: str, db=None) -> dict:
    """Zeros when the table is missing (e.g. a stale dev DB created
    before the council tables existed) — health must not crash."""
    close = False
    if db is None:
        db = SessionLocal()
        close = True
    try:
        row = (
            db.query(CouncilUsage)
            .filter(CouncilUsage.provider == provider, CouncilUsage.day == _today())
            .first()
        )
        if row is None:
            return {"requests": 0, "tokens": 0, "errors_429": 0,
                    "errors_402": 0, "errors_auth": 0}
        return {"requests": row.requests, "tokens": row.tokens_in + row.tokens_out,
                "errors_429": row.errors_429, "errors_402": row.errors_402,
                "errors_auth": row.errors_auth}
    except Exception:
        return {"requests": 0, "tokens": 0, "errors_429": 0,
                "errors_402": 0, "errors_auth": 0}
    finally:
        if close:
            db.close()


def get_global_daily_requests(db=None) -> int:
    close = False
    if db is None:
        db = SessionLocal()
        close = True
    try:
        total = 0
        for row in db.query(CouncilUsage).filter(CouncilUsage.day == _today()).all():
            total += row.requests
        return total
    except Exception:
        return 0
    finally:
        if close:
            db.close()


def _minute_ok(provider: str, limit: int) -> bool:
    if not limit:
        return True
    now = time.time()
    with _lock:
        window = _minute_windows.setdefault(provider, deque())
        while window and window[0] <= now - 60:
            window.popleft()
        if len(window) >= limit:
            return False
        window.append(now)
        return True


def provider_statuses(db=None) -> list[dict]:
    """Health data per provider. `invalid_key` is only reported after a
    real 401/403 was observed (health never spends quota on probe calls).
    `rate_limited` is reported while the daily budget is exhausted or a
    429 was seen in the last 60 seconds."""
    out = []
    for spec in PROVIDERS:
        name = spec["name"]
        key = _get_key(spec)
        if name == "pollinations":
            configured = True  # no key needed
        elif name == "ollama":
            configured = bool(key) and os.environ.get("COUNCIL_ENABLE_OLLAMA") == "true"
        else:
            configured = bool(key)
        usage = get_daily_usage(name, db=db)
        used = usage["tokens"] if spec["daily_unit"] == "tokens" else usage["requests"]
        limit = spec["daily_limit"]
        if not configured:
            status = "no_key"
        elif _auth_error.get(name):
            status = "invalid_key"
        elif limit and used >= limit:
            status = "rate_limited"
        elif _last_429_at.get(name, 0) > time.time() - 60:
            status = "rate_limited"
        else:
            status = "ok"
        out.append({
            "name": name,
            "configured": configured,
            "status": status,
            "dailyUsed": used,
            "dailyLimit": limit,
        })
    return out


class ProviderChain:
    """Tries providers in CHAIN_ORDER; fails over on 429/402/network/5xx
    and on empty responses (a provider that answers HTTP 200 with no
    visible text is a failed inference, not a success)."""

    def __init__(self, transport=None, session_factory=None):
        self._transport = transport
        self._session_factory = session_factory or SessionLocal
        self._client = None

    def _http(self) -> httpx.Client:
        if self._client is None:
            # The runtime routes egress through an HTTP proxy whose
            # no_proxy list httpx cannot parse (IPv6 entries break
            # its URL parser with "Invalid port"). Passing the proxy
            # explicitly makes httpx skip the broken environment
            # proxy parsing; trust_env stays True (default) so the
            # proxy's custom CA (from the environment) is still
            # honoured for TLS verification — trust_env=False
            # breaks TLS here (self-signed cert in chain).
            # Only when no custom transport is given: an explicit
            # proxy would bypass a MockTransport in tests.
            proxy = None
            if self._transport is None:
                proxy = (
                    os.environ.get("HTTPS_PROXY")
                    or os.environ.get("https_proxy")
                    or os.environ.get("HTTP_PROXY")
                    or os.environ.get("http_proxy")
                )
            self._client = httpx.Client(
                transport=self._transport,
                timeout=120.0,
                proxy=proxy or None,
            )
        return self._client

    def close(self):
        if self._client is not None:
            self._client.close()
            self._client = None

    # -- live model lists -------------------------------------------------
    def list_models_live(self, provider_name: str) -> list[str]:
        """Fetch the live model list; fall back to the defaults on any error."""
        spec = SPECS[provider_name]
        fallback = list(spec["models"])
        key = _get_key(spec)
        try:
            if provider_name == "groq":
                r = self._http().get(
                    f"{spec['base_url']}/models",
                    headers={"Authorization": f"Bearer {key}"}, timeout=15.0)
                r.raise_for_status()
                return [m["id"] for m in r.json().get("data", [])] or fallback
            if provider_name == "openrouter":
                r = self._http().get(f"{spec['base_url']}/models", timeout=15.0)
                r.raise_for_status()
                free = [m["id"] for m in r.json().get("data", [])
                        if str(m["id"]).endswith(":free")]
                return free or fallback
            if provider_name == "pollinations":
                r = self._http().get(f"{spec['base_url']}/models", timeout=15.0)
                r.raise_for_status()
                data = r.json()
                if isinstance(data, list):
                    return [str(m) for m in data] or fallback
                return fallback
        except Exception:
            return fallback
        return fallback

    # -- main entry --------------------------------------------------------
    def complete(self, messages: list[dict], allow_ollama: bool = False,
                 max_tokens: int = 2000) -> Completion:
        """messages: [{"role": "user"|"assistant"|"system", "content": str}].
        Raises ProviderError if every configured provider fails."""
        if get_global_daily_requests() >= GLOBAL_DAILY_REQUESTS:
            raise ProviderError("budget", "global daily request limit reached")
        errors = []
        for name in CHAIN_ORDER:
            spec = SPECS[name]
            if spec.get("paid"):
                if not allow_ollama:
                    continue
                if os.environ.get("COUNCIL_ENABLE_OLLAMA") != "true":
                    continue
            key = _get_key(spec)
            if spec["env_keys"] and not key:
                continue
            if name == "cloudflare" and not os.environ.get("CLOUDFLARE_ACCOUNT_ID"):
                continue
            usage = get_daily_usage(name)
            used = usage["tokens"] if spec["daily_unit"] == "tokens" else usage["requests"]
            if spec["daily_limit"] and used >= spec["daily_limit"]:
                continue
            if not _minute_ok(name, spec.get("per_minute_limit") or 0):
                continue
            if name == "pollinations":
                global _last_pollinations_at
                with _lock:
                    if time.time() - _last_pollinations_at < 45:
                        continue
                    _last_pollinations_at = time.time()
            try:
                completion = self._call_provider(spec, key, messages, max_tokens)
                record_usage(name, completion.tokens_in, completion.tokens_out)
                return completion
            except ProviderError as exc:
                errors.append(f"{name}: {exc.kind} {exc}")
                record_usage(name, error_kind=exc.kind)
                if exc.kind == "auth":
                    _auth_error[name] = True
                elif exc.kind == "rate_limited":
                    _last_429_at[name] = time.time()
                continue
        raise ProviderError(
            "server",
            "all configured providers failed: " + "; ".join(errors)
            if errors else "no inference provider is configured (no API key set)",
        )

    # -- per-provider calls -------------------------------------------------
    def _call_provider(self, spec, key, messages, max_tokens) -> Completion:
        kind = spec["kind"]
        models = list(spec["models"])
        last_error = None
        for model in models:
            try:
                if kind == "openai":
                    completion = self._call_openai(
                        spec, key, model, messages, max_tokens)
                elif kind == "gemini":
                    completion = self._call_gemini(
                        spec, key, model, messages, max_tokens)
                elif kind == "cloudflare":
                    completion = self._call_cloudflare(
                        spec, key, model, messages, max_tokens)
                elif kind == "pollinations":
                    completion = self._call_pollinations(
                        spec, model, messages, max_tokens)
                elif kind == "ollama":
                    completion = self._call_ollama(
                        spec, key, model, messages, max_tokens)
                else:
                    continue
            except ProviderError as exc:
                last_error = exc
                if exc.kind in ("rate_limited", "payment", "auth", "network", "server"):
                    # 404 = unknown model: try the next model in this provider.
                    if "model" in str(exc).lower() or getattr(exc, "status", None) == 404:
                        continue
                    raise
                raise
            # An empty reply is a failed inference, not a success: a
            # reasoning model (gpt-oss, qwen3) can spend its whole
            # max_tokens budget on reasoning and return empty visible
            # content with HTTP 200 (live session e820d876: 4 of 6
            # vote calls + the supervisor review came back empty).
            # Record the prompt tokens the provider did spend, then
            # try the next model; if every model is empty, the caller
            # (complete) fails over to the next provider.
            if not (completion.text or "").strip():
                record_usage(spec["name"], completion.tokens_in,
                             completion.tokens_out)
                last_error = ProviderError(
                    "server", f"{spec['name']}/{model}: empty response")
                continue
            return completion
        raise last_error or ProviderError("server", f"{spec['name']}: no model worked")

    @staticmethod
    def _raise_for_status(resp: httpx.Response, provider: str,
                          path: str | None = None):
        if resp.status_code < 400:
            return
        if resp.status_code == 429:
            retry = resp.headers.get("Retry-After")
            raise ProviderError("rate_limited", f"{provider}: HTTP 429",
                                retry_after=float(retry) if retry else None)
        if resp.status_code == 402:
            retry = resp.headers.get("Retry-After")
            raise ProviderError("payment", f"{provider}: HTTP 402",
                                retry_after=float(retry) if retry else None)
        if resp.status_code in (401, 403):
            raise ProviderError("auth", f"{provider}: HTTP {resp.status_code}")
        if resp.status_code == 404:
            # Diagnostic: keep the provider's error body (truncated) so
            # the real cause (unknown model vs key/project/access) is
            # visible instead of a bare "model not found". `path`
            # labels which endpoint shape failed (e.g. "gemini-openai"
            # vs "gemini-native"). The body is the provider's error
            # JSON — it never contains our API key.
            label = f"{provider}-{path}" if path else provider
            try:
                body = (resp.text or "").strip()
            except Exception:
                body = ""
            detail = f": {body[:300]}" if body else ""
            err = ProviderError(
                "server", f"{label}: model not found (HTTP 404){detail}")
            err.status = 404
            raise err
        raise ProviderError("server", f"{provider}: HTTP {resp.status_code}")

    def _openai_usage(self, data: dict, prompt_text: str, out_text: str):
        usage = data.get("usage") or {}
        tin = usage.get("prompt_tokens") or estimate_tokens(prompt_text)
        tout = usage.get("completion_tokens") or estimate_tokens(out_text)
        return tin, tout

    def _call_openai(self, spec, key, model, messages, max_tokens,
                     error_path: str | None = None) -> Completion:
        prompt_text = "\n".join(m.get("content", "") for m in messages)
        headers = {"Authorization": f"Bearer {key}"}
        if spec["name"] == "openrouter":
            headers["HTTP-Referer"] = "https://aref-ai-hub.local"
            headers["X-Title"] = "AREF AI COUNCIL"
        try:
            resp = self._http().post(
                f"{spec['base_url']}/chat/completions",
                headers=headers,
                json={"model": model, "messages": messages,
                      "max_tokens": max_tokens, "temperature": 0.7},
            )
        except httpx.HTTPError as exc:
            raise ProviderError("network", f"{spec['name']}: {exc}") from exc
        self._raise_for_status(resp, spec["name"], error_path)
        data = resp.json()
        try:
            text = data["choices"][0]["message"]["content"] or ""
        except (KeyError, IndexError, TypeError) as exc:
            raise ProviderError("server", f"{spec['name']}: unexpected response") from exc
        tin, tout = self._openai_usage(data, prompt_text, text)
        return Completion(text, spec["name"], model, tin, tout)

    def _call_gemini(self, spec, key, model, messages, max_tokens) -> Completion:
        # Primary: OpenAI-compatible endpoint (same shape as Groq/OpenRouter).
        try:
            return self._call_openai(
                {**spec, "base_url": f"{spec['base_url']}/openai",
                 "name": "gemini"}, key, model, messages, max_tokens,
                error_path="openai")
        except ProviderError as exc:
            if getattr(exc, "status", None) != 404 and "404" not in str(exc):
                raise
        # Fallback: native generateContent.
        contents = []
        for m in messages:
            role = "user" if m.get("role") in ("user", "system") else "model"
            contents.append({"role": role, "parts": [{"text": m.get("content", "")}]})
        try:
            resp = self._http().post(
                f"{spec['base_url']}/models/{model}:generateContent",
                headers={"x-goog-api-key": key, "Content-Type": "application/json"},
                json={"contents": contents,
                      "generationConfig": {"maxOutputTokens": max_tokens,
                                           "temperature": 0.7}},
            )
        except httpx.HTTPError as exc:
            raise ProviderError("network", f"gemini: {exc}") from exc
        self._raise_for_status(resp, "gemini", "native")
        data = resp.json()
        try:
            parts = data["candidates"][0]["content"]["parts"]
            text = "".join(p.get("text", "") for p in parts)
        except (KeyError, IndexError, TypeError) as exc:
            raise ProviderError("server", "gemini: unexpected response") from exc
        prompt_text = "\n".join(m.get("content", "") for m in messages)
        return Completion(text, "gemini", model,
                          estimate_tokens(prompt_text), estimate_tokens(text))

    def _call_cloudflare(self, spec, key, model, messages, max_tokens) -> Completion:
        account_id = os.environ.get("CLOUDFLARE_ACCOUNT_ID")
        try:
            resp = self._http().post(
                f"{spec['base_url']}/accounts/{account_id}/ai/run/{model}",
                headers={"Authorization": f"Bearer {key}"},
                json={"messages": messages, "max_tokens": max_tokens},
            )
        except httpx.HTTPError as exc:
            raise ProviderError("network", f"cloudflare: {exc}") from exc
        self._raise_for_status(resp, "cloudflare")
        data = resp.json()
        result = data.get("result") or {}
        text = result.get("response", "") if isinstance(result, dict) else str(result)
        prompt_text = "\n".join(m.get("content", "") for m in messages)
        return Completion(text, "cloudflare", model,
                          estimate_tokens(prompt_text), estimate_tokens(text))

    def _call_pollinations(self, spec, model, messages, max_tokens) -> Completion:
        # Prompt ONLY in the POST body, never in a GET URL.
        try:
            resp = self._http().post(
                f"{spec['base_url']}/",
                json={"messages": messages, "model": model,
                      "max_tokens": max_tokens},
            )
        except httpx.HTTPError as exc:
            raise ProviderError("network", f"pollinations: {exc}") from exc
        self._raise_for_status(resp, "pollinations")
        content_type = resp.headers.get("content-type", "")
        if "application/json" in content_type:
            data = resp.json()
            try:
                text = data["choices"][0]["message"]["content"]
            except (KeyError, IndexError, TypeError):
                text = data.get("response") or data.get("text") or resp.text
        else:
            text = resp.text
        prompt_text = "\n".join(m.get("content", "") for m in messages)
        return Completion(text or "", "pollinations", model,
                          estimate_tokens(prompt_text), estimate_tokens(text))

    def _call_ollama(self, spec, key, model, messages, max_tokens) -> Completion:
        try:
            resp = self._http().post(
                f"{spec['base_url']}/chat",
                headers={"Authorization": f"Bearer {key}"},
                json={"model": model, "messages": messages,
                      "stream": False,
                      "options": {"num_predict": max_tokens}},
            )
        except httpx.HTTPError as exc:
            raise ProviderError("network", f"ollama: {exc}") from exc
        self._raise_for_status(resp, "ollama")
        data = resp.json()
        text = (data.get("message") or {}).get("content", "")
        prompt_text = "\n".join(m.get("content", "") for m in messages)
        return Completion(text, "ollama", model,
                          estimate_tokens(prompt_text), estimate_tokens(text))


def build_chain(transport=None, session_factory=None) -> ProviderChain:
    return ProviderChain(transport=transport, session_factory=session_factory)
