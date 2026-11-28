# TEST REPORT — AREF AI HUB v0.1.0

Date: 2026-11-28. Environment: Linux VM, Python 3.12.3, fresh venv,
FastAPI 0.115.6, SQLite (dev fallback). No Flutter, no Docker, no Windows
machine in this environment.

## What was actually run

| # | Test | Result |
|---|---|---|
| 1 | `python -m compileall` (backend, workers, adapters, tests) | ✅ PASS |
| 2 | `node --check frontend/app.js` | ✅ PASS |
| 3 | YAML parse of all `.github/workflows/*.yml` + `docker-compose.yml` | ✅ PASS |
| 4 | Backend unit tests (`backend/tests/`, 8 tests: config, security, models, API) | ✅ **8 passed** (after fixing 3 failures — see below) |
| 5 | Repo smoke tests (`tests/test_smoke.py`, 3 tests: no `.env`, `.gitignore` blocks secrets, README honesty) | ✅ **3 passed** |
| 6 | Live backend startup (uvicorn, port 8123) | ✅ PASS |
| 7 | `GET /health` → `{"status":"ok","version":"0.1.0","cloud_region":"us-texas"}` | ✅ PASS |
| 8 | `GET /providers` → muse / grok / chatgpt / generic, `muse.has_public_api=false` | ✅ PASS |
| 9 | `POST /accounts` (Muse, "Muse 1 - personal") → 201, `status=needs_login`, `region=US-TX` | ✅ PASS |
| 10 | `GET /accounts` → returns the created account | ✅ PASS |
| 11 | `POST /accounts` with unknown provider → 404 `unknown provider: nope` | ✅ PASS |
| 12 | Adapter capability checks (muse/grok/chatgpt: api none/none/partial, webview `untested`) | ✅ PASS |
| 13 | Session vault encrypt/decrypt round-trip | ✅ PASS |
| 14 | Frontend static server (`python3 -m http.server`) → HTTP 200, Persian menu + guide strings present | ✅ PASS |

## Failures found and fixed during testing (honest record)

1. **Session encryption bug (real bug):** `_fernet()` generated a fresh
   ephemeral key on every call when `SESSION_ENCRYPTION_KEY` was unset, so
   `decrypt_session()` always failed. Fixed by caching one ephemeral key per
   process (`backend/app/security.py`). Test now passes.
2. **Model defaults:** SQLAlchemy `Column(default=...)` applies only at INSERT,
   so in-memory `AgentAccount().status` was `None`. Fixed with Python-side
   `__init__` defaults in `AgentAccount` and `Provider`. Tests now pass.

## NOT tested (not fabricated)

- **Android APK build:** Flutter is not installed here. `android/` code is
  written but never compiled. Workflow `.github/workflows/android.yml` exists
  but was not run.
- **Windows EXE / installer:** no Windows machine, no Flutter SDK here.
  `windows/installer.iss` was never executed.
- **Docker build:** Docker is not installed here; `docker-compose.yml` was
  only YAML-validated, never run. PostgreSQL/Redis were not started.
- **PostgreSQL migrations:** `001_initial.sql` was written but never applied
  to a real PostgreSQL instance (tests used SQLite).
- **Provider logins / WebView embedding:** no real Muse/Grok/ChatGPT account
  credentials were available. No provider website was opened in a WebView.
  `webview_embed` stays `untested` for all providers.
- **GitHub:** repo creation via API failed twice with
  `403 Resource not accessible by integration`; browser GitHub login was
  rejected as `Incorrect username or password`. No `aref-ai-hub` repo exists
  yet and nothing was pushed. See `docs/PROVIDER_COMPATIBILITY.md`.

## Known limitations (by design)

- Account routes use a placeholder user id in v0.1.0; production auth
  (JWT + device token) is documented in `docs/SECURITY.md` and not yet wired.
- FastAPI `on_event("startup")` is deprecated (warning only, works).
- The worker marks task execution `unsupported` until a provider adapter
  reports a verified execution path — it never fakes a run.
