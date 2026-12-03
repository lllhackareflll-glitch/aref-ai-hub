"""Council-code auto-activation API tests (Item 1a).

Covers POST /council/codes/register (bot-only), GET
/council/codes/pending and POST /council/codes/consume, plus the
pure CB- validation in app.council.codes.

The test secret here ("test-council-secret") is TEST-ONLY and is
never the real COUNCIL_SECRET: codes are generated in this file
with an independent re-implementation of the bot's formula
(FNV-1a + base32, same epoch), so the server is checked against
code text it did not produce itself. Cross-compatibility with the
real bot generator (make_council_key) was verified manually
outside this repo: a bot-issued code for a test device parses to
the right plan and expiry, and the same code for another device
is rejected.
"""
from datetime import date, timedelta

import pytest
from fastapi.testclient import TestClient

from app.config import settings
from app.council import codes as cb
from app.database import get_db
from app.main import app

client = TestClient(app)

TEST_BOT_SECRET = "test-bot-secret"
TEST_COUNCIL_SECRET = "test-council-secret"
DEVICE = "TEST-DEVICE-001"
OTHER_DEVICE = "OTHER-DEVICE-999"


@pytest.fixture(autouse=True)
def _isolate_db(session_factory, monkeypatch):
    """Temp DB + test-only secrets (set on the settings object, which
    the router reads at request time)."""
    db = session_factory()

    def _override():
        try:
            yield db
        finally:
            pass

    app.dependency_overrides[get_db] = _override
    monkeypatch.setattr(settings, "council_bot_secret", TEST_BOT_SECRET)
    monkeypatch.setattr(settings, "council_secret", TEST_COUNCIL_SECRET)
    yield
    app.dependency_overrides.pop(get_db, None)
    db.close()


def _fnv1a(data: bytes) -> int:
    h = 2166136261
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def _b32(value: int, length: int = 8) -> str:
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
    if value == 0:
        return "A" * length
    chars = []
    v = value
    while v > 0:
        chars.append(alphabet[v % 32])
        v //= 32
    return "".join(reversed(chars)).rjust(length, "A")


def _make_code(plan: int, device: str, issue: date | None = None) -> str:
    """Independent re-implementation of make_council_key (bot)."""
    issue = issue or date.today()
    expiry_days = (issue + timedelta(days=30) - cb.EPOCH).days
    payload = _b32(plan * 100000 + expiry_days, 8)
    h = _fnv1a((TEST_COUNCIL_SECRET + payload + device).encode("utf-8"))
    raw = payload + format(h & 0xFFFF, "04X")
    return "CB-%s-%s-%s" % (raw[0:4], raw[4:8], raw[8:12])


def _register(code, device=DEVICE, secret=TEST_BOT_SECRET, **extra):
    headers = {"X-Bot-Secret": secret} if secret is not None else {}
    body = {"code": code, "deviceId": device}
    body.update(extra)
    return client.post("/council/codes/register", json=body, headers=headers)


def test_fnv1a_known_vectors():
    assert cb.fnv1a32(b"") == 0x811C9DC5
    assert cb.fnv1a32(b"a") == 0xE40C292C


def test_parse_code_generated_independently():
    plan, expiry = cb.parse_council_code(
        _make_code(3, DEVICE), DEVICE, TEST_COUNCIL_SECRET)
    assert plan == "3"
    assert expiry == date.today() + timedelta(days=30)
    with pytest.raises(ValueError):
        cb.parse_council_code(
            _make_code(3, OTHER_DEVICE), DEVICE, TEST_COUNCIL_SECRET)


def test_register_happy_path_and_pending_pickup():
    code = _make_code(3, DEVICE)
    r = _register(code)
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["ok"] is True and body["plan"] == "3"
    assert body["code"] == code and body["deviceId"] == DEVICE
    assert body["status"] == "pending"

    r = client.get("/council/codes/pending", params={"deviceId": DEVICE})
    assert r.status_code == 200, r.text
    assert r.json()["code"] == code
    assert r.json()["plan"] == "3"

    # Another device sees nothing — the code is not theirs.
    r = client.get("/council/codes/pending",
                   params={"deviceId": OTHER_DEVICE})
    assert r.status_code == 404


def test_register_requires_bot_secret():
    code = _make_code(1, DEVICE)
    assert _register(code, secret=None).status_code == 401
    assert _register(code, secret="wrong-secret").status_code == 401
    # Nothing was stored by the rejected calls.
    assert client.get("/council/codes/pending",
                      params={"deviceId": DEVICE}).status_code == 404


def test_register_rejects_malformed_and_wrong_device():
    assert _register("CB-XXXX").status_code == 400
    assert _register("not-a-code-at-all").status_code == 400
    # A well-formed code issued for another device: checksum fails.
    assert _register(_make_code(5, OTHER_DEVICE)).status_code == 400
    # A tampered checksum (last char changed) is malformed for us.
    good = _make_code(5, DEVICE)
    tampered = good[:-1] + ("0" if good[-1] != "0" else "1")
    assert _register(tampered).status_code == 400
    # Plan / expiry cross-checks must agree with the code itself.
    assert _register(_make_code(3, DEVICE), plan="5").status_code == 400
    assert _register(_make_code(3, DEVICE),
                     expiresAt="2030-01-01").status_code == 400
    assert _register(_make_code(3, DEVICE), plan=3,
                     expiresAt=(date.today() + timedelta(days=30)
                                ).isoformat()).status_code == 201


def test_register_duplicate_same_code_is_idempotent():
    code = _make_code(10, DEVICE)
    assert _register(code).status_code == 201
    r = _register(code)
    assert r.status_code == 200, r.text
    assert r.json()["duplicate"] is True
    # Still exactly one pending row for the device.
    assert client.get("/council/codes/pending",
                      params={"deviceId": DEVICE}).json()["code"] == code


def test_register_second_code_conflicts_409():
    assert _register(_make_code(1, DEVICE)).status_code == 201
    r = _register(_make_code(3, DEVICE))
    assert r.status_code == 409, r.text
    # The first code is still the pending one (not replaced).
    assert client.get("/council/codes/pending",
                      params={"deviceId": DEVICE}).json()["plan"] == "1"


def test_consume_is_atomic_and_single_use():
    code = _make_code(5, DEVICE)
    assert _register(code).status_code == 201
    r = client.post("/council/codes/consume",
                    json={"deviceId": DEVICE, "code": code})
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True, "consumed": True}
    # Second consume fails: the code cannot be claimed twice, by
    # this device or any other.
    r = client.post("/council/codes/consume",
                    json={"deviceId": DEVICE, "code": code})
    assert r.status_code == 404
    r = client.post("/council/codes/consume",
                    json={"deviceId": OTHER_DEVICE, "code": code})
    assert r.status_code == 404
    # And it no longer shows up as pending.
    assert client.get("/council/codes/pending",
                      params={"deviceId": DEVICE}).status_code == 404
    # After consumption a new code can be registered for the device.
    assert _register(_make_code(3, DEVICE)).status_code == 201


def test_expired_code_is_never_pending():
    # Issued 60 days ago: expired 30 days ago (plans last 30 days).
    code = _make_code(3, DEVICE, issue=date.today() - timedelta(days=60))
    # Registration accepts the format (it is a real code) but the
    # row is already past expiry, so pickup never returns it — and
    # it does not block a fresh registration either.
    assert _register(code).status_code == 201
    assert client.get("/council/codes/pending",
                      params={"deviceId": DEVICE}).status_code == 404
    assert client.post("/council/codes/consume",
                       json={"deviceId": DEVICE, "code": code}
                       ).status_code == 404
    assert _register(_make_code(1, DEVICE)).status_code == 201


def test_register_fails_closed_without_secrets(monkeypatch):
    monkeypatch.setattr(settings, "council_bot_secret", "")
    assert _register(_make_code(1, DEVICE)).status_code == 503
    monkeypatch.setattr(settings, "council_bot_secret", TEST_BOT_SECRET)
    monkeypatch.setattr(settings, "council_secret", "")
    assert _register(_make_code(1, DEVICE)).status_code == 503
