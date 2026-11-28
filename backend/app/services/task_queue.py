"""Redis task queue (thin wrapper; the worker consumes `aref:tasks`)."""
import json

try:
    import redis
except ImportError:  # redis is optional for unit tests
    redis = None

from ..config import settings

QUEUE_KEY = "aref:tasks"


def get_client():
    if redis is None:
        return None
    return redis.Redis.from_url(settings.redis_url, decode_responses=True)


def enqueue_task(task_id: str, account_id: str) -> bool:
    client = get_client()
    if client is None:
        return False
    client.rpush(QUEUE_KEY, json.dumps({"task_id": task_id, "account_id": account_id}))
    return True
