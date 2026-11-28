"""Redis task worker: consumes aref:tasks sequentially, one run at a time.

The worker does NOT drive a provider website by itself. A task run is
executed by the local Windows worker inside the account's isolated
browser profile, or handed to the official API where one exists.
Unsupported executions are marked failed with a clear reason, never faked.
"""
import json
import logging
import time

logging.basicConfig(level=logging.INFO)
log = logging.getLogger("aref-worker")


def handle_task(payload: dict) -> str:
    task_id = payload.get("task_id")
    account_id = payload.get("account_id")
    log.info("task %s for account %s: queued for browser-profile execution", task_id, account_id)
    # Real execution happens in workers/browser_runner.py (Playwright, isolated
    # context per profile_key). Until a provider adapter reports a supported
    # execution path, the run is marked unsupported, not faked.
    return "unsupported: no verified execution path for this provider yet"


def main() -> None:
    try:
        import redis
        from backend.app.config import settings
        client = redis.Redis.from_url(settings.redis_url, decode_responses=True)
        log.info("worker listening on aref:tasks")
        while True:
            _, raw = client.blpop("aref:tasks", timeout=5)
            if raw:
                handle_task(json.loads(raw))
    except Exception as exc:  # Redis unavailable in dev without docker
        log.warning("worker idle (redis unavailable): %s", exc)
        time.sleep(5)


if __name__ == "__main__":
    main()
