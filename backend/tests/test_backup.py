"""App-account + encrypted backup API (Item 2).

Uses an isolated temp SQLite DB per test (dependency override of
``get_db``) so nothing touches the dev database. The backup blob
here is arbitrary bytes — the tests prove the server stores and
returns the blob byte-identical without ever looking inside it;
client-side encryption is the Flutter side's job (see
``android/lib/services/backup_crypto.dart``).
"""
import base64

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from app.backup import models as backup_models  # noqa: F401
from app.database import Base, get_db
from app.main import app

EMAIL = "backup-user@example.com"
PASSWORD = "correct horse battery staple"


@pytest.fixture()
def client(tmp_path):
    path = tmp_path / "backup_test.db"
    engine = create_engine(
        f"sqlite:///{path}", connect_args={"check_same_thread": False}
    )
    Base.metadata.create_all(bind=engine)
    factory = sessionmaker(bind=engine, autocommit=False, autoflush=False)

    def override_get_db():
        db = factory()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db
    with TestClient(app) as c:
        yield c
    app.dependency_overrides.clear()
    engine.dispose()


def _signup(client, email=EMAIL, password=PASSWORD):
    return client.post(
        "/account/signup", json={"email": email, "password": password}
    )


def _auth_header(client, email=EMAIL, password=PASSWORD):
    r = _signup(client, email, password)
    assert r.status_code == 201, r.text
    return {"Authorization": f"Bearer {r.json()['token']}"}


def test_signup_returns_token_and_me_works(client):
    r = _signup(client)
    assert r.status_code == 201
    body = r.json()
    assert body["email"] == EMAIL
    assert body["token"]
    assert "password" not in body
    assert body["token"] not in str(body.get("id", ""))

    me = client.get("/account/me", headers={"Authorization": f"Bearer {body['token']}"})
    assert me.status_code == 200
    assert me.json()["email"] == EMAIL
    assert me.json()["backup"] is None


def test_signup_duplicate_email_rejected(client):
    assert _signup(client).status_code == 201
    r = _signup(client)
    assert r.status_code == 409


def test_signin_wrong_password_rejected(client):
    assert _signup(client).status_code == 201
    r = client.post(
        "/account/signin", json={"email": EMAIL, "password": "wrong password"}
    )
    assert r.status_code == 401
    # Unknown email gives the same 401 (no enumeration).
    r = client.post(
        "/account/signin",
        json={"email": "nobody@example.com", "password": PASSWORD},
    )
    assert r.status_code == 401


def test_signin_correct_password_returns_new_token(client):
    assert _signup(client).status_code == 201
    r = client.post(
        "/account/signin", json={"email": EMAIL, "password": PASSWORD}
    )
    assert r.status_code == 200
    assert r.json()["token"]


def test_signup_rejects_short_password_and_bad_email(client):
    assert client.post(
        "/account/signup", json={"email": EMAIL, "password": "short"}
    ).status_code == 422
    assert client.post(
        "/account/signup", json={"email": "not-an-email", "password": PASSWORD}
    ).status_code == 422


def test_signout_revokes_token(client):
    headers = _auth_header(client)
    assert client.get("/account/me", headers=headers).status_code == 200
    assert client.post("/account/signout", headers=headers).status_code == 204
    assert client.get("/account/me", headers=headers).status_code == 401


def test_backup_requires_auth(client):
    blob = base64.b64encode(b"opaque-ciphertext").decode()
    assert client.post("/backup", json={"blob_b64": blob}).status_code == 401
    assert client.get("/backup").status_code == 401
    assert client.delete("/backup").status_code == 401
    assert client.get("/account/me").status_code == 401
    # A made-up token is 401 too.
    bad = {"Authorization": "Bearer definitely-not-a-token"}
    assert client.get("/backup", headers=bad).status_code == 401


def test_backup_upload_download_roundtrip_blob_identical(client):
    headers = _auth_header(client)
    assert client.get("/backup", headers=headers).status_code == 404

    raw = bytes(range(256)) * 40  # arbitrary opaque bytes
    blob_b64 = base64.b64encode(raw).decode()
    up = client.post(
        "/backup", json={"blob_b64": blob_b64, "version": 1}, headers=headers
    )
    assert up.status_code == 201, up.text
    assert up.json()["size_bytes"] == len(raw)

    down = client.get("/backup", headers=headers)
    assert down.status_code == 200
    assert base64.b64decode(down.json()["blob_b64"]) == raw
    assert down.json()["size_bytes"] == len(raw)

    # Upload again replaces (upsert), never duplicates.
    raw2 = b"second-backup"
    up2 = client.post(
        "/backup",
        json={"blob_b64": base64.b64encode(raw2).decode(), "version": 1},
        headers=headers,
    )
    assert up2.status_code == 201
    down2 = client.get("/backup", headers=headers)
    assert base64.b64decode(down2.json()["blob_b64"]) == raw2

    # Delete removes it.
    assert client.delete("/backup", headers=headers).status_code == 204
    assert client.get("/backup", headers=headers).status_code == 404


def test_backup_rejects_empty_bad_and_oversize_blob(client):
    headers = _auth_header(client)
    assert client.post(
        "/backup", json={"blob_b64": ""}, headers=headers
    ).status_code in (400, 422)
    assert client.post(
        "/backup", json={"blob_b64": "!!!not-base64!!!"}, headers=headers
    ).status_code == 400
    big = base64.b64encode(b"x" * (10 * 1024 * 1024 + 1)).decode()
    assert client.post(
        "/backup", json={"blob_b64": big}, headers=headers
    ).status_code == 413


def test_two_accounts_backups_are_isolated(client):
    h1 = _auth_header(client, "one@example.com", PASSWORD)
    h2 = _auth_header(client, "two@example.com", PASSWORD)
    blob1 = base64.b64encode(b"account-one-blob").decode()
    assert client.post("/backup", json={"blob_b64": blob1}, headers=h1).status_code == 201
    # The second account sees no backup and cannot read the first's.
    assert client.get("/backup", headers=h2).status_code == 404
    assert client.get("/backup", headers=h1).status_code == 200
