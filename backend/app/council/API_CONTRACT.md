# AREF AI COUNCIL — API Contract (shared with the Flutter client)

Base: the same FastAPI backend as the rest of AREF AI HUB. Polling is the
base contract. SSE exists as a bonus; if it ever fails, polling works.

Auth: the app has no auth middleware yet (existing routers `/accounts`,
`/conferences` are open). The council follows that convention. The admin
backup endpoint additionally requires header `X-Admin-Token` **when**
env `COUNCIL_ADMIN_TOKEN` is set — set it in production. Never send an
inference API key to any endpoint.

## Endpoints

### `GET /council/health`
→ `{"status": "ok"|"degraded", "providers": [{"name", "configured": bool,
"status": "ok"|"no_key"|"invalid_key"|"rate_limited", "dailyUsed": int,
"dailyLimit": int}], "version": string}`

`status` is `ok` when at least one provider is configured and `ok`,
otherwise `degraded`. `invalid_key` is reported only after a real
401/403 was observed — health never spends quota on probe calls.
`rate_limited` means the daily budget is exhausted or a 429 was seen in
the last 60s. `dailyUsed`/`dailyLimit` units differ per provider:

| provider | unit | dailyLimit (default) |
|---|---|---|
| groq | tokens | 600,000 (3 models × 200k) |
| gemini | requests | 250 (varies per project; approximate) |
| openrouter | requests | 50 (all `:free` models together) |
| cloudflare | requests | 150 (~10,000 neurons/day free) |
| pollinations | requests | 1,920 (1 req / 45s per IP) |
| ollama | tokens | 0 = no daily cap; **paid per token** |

Pollinations is labelled in health only by its name; clients should
treat it as the emergency fallback. Ollama appears as `no_key` unless
both `OLLAMA_API_KEY` is set **and** `COUNCIL_ENABLE_OLLAMA=true`.

### `POST /council/sessions` (201)
Body: `{"title": string, "message": string, "agentIds"?: [string],
"agents"?: [{"id": string, "name": string, "role": string,
"systemPrompt": string}], "settings": {"maxRounds": 1..5 (default 5),
"tokenBudget": int (default 60000), "enableOllama": bool (default false)}}`
→ `{"sessionId": string, "status": "running"}`

`agents` (when present) takes precedence over `agentIds`: each spec's
`role` (`manager` | `chief` = chair | `supervisor` | `researcher` |
`analyst` | `specialist`) and `systemPrompt` — the prompt the user
sees and can edit in the app — are used live by the orchestrator
instead of the backend's built-in role prompt (truncated to 4000
chars; the shared rules — Persian, concise, no fake consensus — are
always appended). `agentIds` is still sent alongside, so an older
backend ignores `agents` and resolves from the ids. Plain ids also
resolve: `council-agent-<role>` (the app's form) and bare
`manager`/`chair`/… both map to their role; unknown ids become
specialist members named by their id.

Default roster when `agentIds` is omitted: مدیر کل (`manager`), رئیس
شورا (`chair`), ناظر ارشد (`supervisor`), پژوهشگر (`researcher`),
تحلیلگر (`analyst`), عضو متخصص (`specialist`). Unknown ids become
specialist members named by their id. The orchestrator runs in a
background thread; poll `GET /council/sessions/{id}` for progress.

### `GET /council/sessions/{id}` (200)
→ `{"sessionId", "title", "status": "running"|"done"|"failed"|
"cancelled"|"interrupted", "currentRound": int, "messages": [{"id",
"agentId", "agentName", "role", "content", "round": int, "type":
"user"|"agent"|"system"|"vote"|"final", "createdAt": string,
"tokensUsed": int}], "votes": [{"agentId", "agentName", "choice",
"reason"}], "summary": {"requestSummary", "research", "bestSolution",
"reasons", "dissent", "risks", "confidence", "nextSteps"} | null,
"tokenUsage": {"total": int, "budget": int}, "isArchived": bool}`

**Deviation from the draft contract:** `status` also includes
`"interrupted"` — a session that was `running` when the server
restarted. It can be resumed (see below); it is never silently
completed or auto-resumed. Cancellation stores `"cancelled"` (not
`"done"`); a system message `جلسه توسط کاربر لغو شد.` is appended.

### `GET /council/sessions?archived=bool` (200)
→ list of `{"sessionId", "title", "status", "currentRound",
"isArchived", "createdAt"}`. Without the query param, all sessions.

### `POST /council/sessions/{id}/messages` (200)
Body `{"content": string}` → `{"ok": true, "messageId": string}`.
Optional header `Idempotency-Key`: re-posting the same key for the same
session returns `{"ok": true, "duplicate": true, "messageId": ...}`
without storing a second message.

### `POST /council/sessions/{id}/cancel` (200)
→ `{"status": "cancelled"}`. Idempotent; already-terminal sessions stay
as they are and still return `cancelled`.

### `POST /council/sessions/{id}/archive` / `/restore` (200)
→ `{"ok": true, "isArchived": true|false}`.

### `POST /council/sessions/{id}/resume` (200) — extension
Only for `interrupted` sessions; otherwise 400. Re-runs the
orchestrator from the stored round. → `{"sessionId", "status": "running"}`.

### `GET /council/sessions/{id}/events` (SSE) — implemented
Streams each new message as `data: {message-json}` for up to 30s, then
an `event: done` (terminal status) or `event: timeout`. Polling remains
the supported fallback; SSE is best-effort.

### `POST /council/admin/backup` (200)
Copies the SQLite file to `backups/council-<UTC timestamp>.db`.
→ `{"ok": true, "path": string, "size": int}`. With PostgreSQL
(`DATABASE_URL` non-SQLite) returns 501 — use `pg_dump` instead.

### Council-code auto-activation (Item 1a) — `POST /council/codes/register`, `GET /council/codes/pending`, `POST /council/codes/consume`

Flow: the Telegram bot issues a CB- code with `make_council_key()`
and **immediately** registers it here, **before** sending the code
to the user. The app, when the council section opens (and on launch
via the same load path), asks for its own device's pending code,
validates it locally (checksum + device binding + expiry, same as
manual entry), activates it offline, then marks it consumed. Manual
entry stays the fallback — if registration ever fails, the bot still
sends the code to the user, who types it into the CB- field.

- `POST /council/codes/register` (201; duplicate re-registration
  of the same code returns 200 `{"duplicate": true}`).
  Bot-only: header `X-Bot-Secret: <COUNCIL_BOT_SECRET>` (shared
  secret, in the backend `.env` and the bot `.env`, never committed;
  while unset, 503 — fail closed, never open). Body:
  `{"code": "CB-XXXX-XXXX-XXXX", "deviceId": string,
  "plan"?: "1"|"3"|"5"|"10", "expiresAt"?: ISO date}`. The server
  re-validates the CB- checksum itself (FNV-1a over
  `COUNCIL_SECRET + payload + deviceId`, same value the bot holds
  as `COUNCIL_SECRET`; while unset, 503 instead of accepting a code
  on format alone) and derives plan + expiry from the code — a
  `plan`/`expiresAt` that disagrees with the code is 400. 401
  without/invalid secret; 400 on a malformed code or a code not
  issued for this device; **409 when a DIFFERENT pending code
  already exists for this device** (the existing code is NOT
  replaced; the bot must still send the new code to the user).
  → `{"ok": true, "duplicate": bool, "code", "deviceId", "plan",
  "expiresAt", "status": "pending", "createdAt"}`.
- `GET /council/codes/pending?deviceId=…` (200 or 404). No secret
  needed: it returns at most one row, only for the device id in the
  query, only while `status == 'pending'` and unexpired (pending
  codes expire with the plan, 30 days; expired rows are never
  returned and never block a new registration). 404 = "nothing to
  auto-activate" (normal case).
- `POST /council/codes/consume` (200 or 404). Body:
  `{"deviceId": string, "code": "CB-…"}`. No secret: the code itself
  is the credential (only a device that holds it and passed the
  local checksum can consume it). One atomic
  `UPDATE … WHERE status='pending'` (plus device, code, unexpired):
  exactly one caller can ever succeed, so a code can never be
  claimed by a second device. 404 = already consumed / expired /
  never registered (the app treats that as fine — its local
  activation already stands). → `{"ok": true, "consumed": true}`.
  Rows live in table `council_pending_codes`
  (`device_id`, `code`, `plan`, `expires_at`, `status`,
  `created_at`). The full bot-side spec (exact URL, headers,
  payload example, retry rule, error handling) is in
  `~/workspace/turkbot-round5/bot-spec.md` (not in this repo).

## Orchestrator cycle (exact)

1. Validation (title/message, `maxRounds` 1–5, `tokenBudget` ≥ 1000).
2. Round 1: all agents in parallel, max 3 concurrent.
3. Rounds 2–`maxRounds`: sequential; early stop when any message
   contains the literal phrase `اجماع: بله`.
4. Voting: each agent writes `رأی: <نام>`; self-votes are void; a tie is
   broken by the council chair (رئیس شورا).
5. Supervisor: at most 1 extra round of review by ناظر ارشد.
6. Manager (مدیر کل) writes the 8-section summary; session → `done`.

Budget: default 60,000 tokens; a system warning message is added at
80%; at 100% the run hard-stops and finishes `done` with a partial
summary flagged in `risks`. One member's error never kills the session.
Artificial agreement is forbidden — real dissent is preserved in the
summary's `dissent` section.

## Inference chain (free by default, automatic failover on 429/402)

Groq → Gemini → OpenRouter `:free` → Cloudflare Workers AI →
Pollinations (emergency fallback only, no key). Ollama Cloud is
**paid** ($0.15 in / $0.50 out per 1M tokens, model `glm-5.3-flash`)
and is used only when `COUNCIL_ENABLE_OLLAMA=true` **and** the session
sets `enableOllama: true`. Model lists are fetched live from each
provider at runtime; the lists in `providers.py` are fallbacks only.

Reference math (one full council ≈ 36 calls, ~3,000 input + ~500
output tokens each ≈ 108k input tokens):
- Groq (3 models × 200k tokens/day) ≈ 5 councils/day
- OpenRouter (50 req/day, all free models together) ≈ 1 council/day
- Cloudflare (~10,000 neurons/day) ≈ 2–4 councils/day
- Pollinations (1 req / 45s) ≈ 27 minutes for one council

Gemini free-tier note: data sent on the free tier may be used by Google
to improve its products; access from Iran must be tested over VPN.
Free-tier limits for Gemini vary per project.

Never added (rejected providers): Mistral, Hugging Face Inference,
Together, DeepInfra, Cerebras, NVIDIA NIM, DeepSeek, GitHub Models.

## Keys (never stored, never logged)

Keys are read from the process environment at call time only:
`GROQ_API_KEY`, `GEMINI_API_KEY` (or `GOOGLE_AI_STUDIO_API_KEY`),
`OPENROUTER_API_KEY`, `CLOUDFLARE_API_TOKEN` +
`CLOUDFLARE_ACCOUNT_ID`, `OLLAMA_API_KEY` (paid, opt-in only).
**The keys the user sent are untested** — this backend never claims a
key works; with no/invalid key, `/council/health` reports `no_key` /
`invalid_key` (after a real 401/403) and a session fails honestly with
`status: "failed"` instead of returning a fake answer. Mock answers
exist only inside the tests and are labelled as mocks.

## Memory

Per-agent memory + shared council memory, keyed by
`(sessionId, agentId)` in table `council_memory` (agent NULL = shared).
Each agent's last position per round, the votes, the tie-break and the
final summary are stored there.
