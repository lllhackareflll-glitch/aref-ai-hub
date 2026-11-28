# API — AREF AI HUB backend

Base: `http://localhost:8000` — interactive docs at `/docs`.

| Method | Path | Description |
|---|---|---|
| GET | `/health` | Health + config problems |
| GET | `/providers` | Provider catalogue with honest capabilities |
| GET | `/accounts` | List accounts |
| POST | `/accounts` | Create account `{provider_slug, display_name, region}` |
| DELETE | `/accounts/{id}` | Remove account |
| POST | `/tasks/accounts/{id}` | Queue a task for one account |
| GET | `/tasks/accounts/{id}` | List that account's tasks |

Auth (production): JWT + device token. In this 0.1.0 skeleton the account
routes use a placeholder user id; see `docs/SECURITY.md` and `TEST_REPORT.md`.
