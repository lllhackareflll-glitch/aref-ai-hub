"""Security helpers: password hashing (PBKDF2, stdlib) and Fernet session encryption.

No plaintext passwords are ever stored. Session payloads are encrypted with
a Fernet key from SESSION_ENCRYPTION_KEY and never written to logs or Git.
"""
import base64
import hashlib
import hmac
import os
import secrets

from cryptography.fernet import Fernet, InvalidToken

from .config import settings


def hash_password(password: str, salt: bytes | None = None) -> str:
    salt = salt or os.urandom(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, 200_000)
    return f"pbkdf2_sha256$200000${base64.b64encode(salt).decode()}${base64.b64encode(dk).decode()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        _, _, salt_b64, hash_b64 = stored.split("$")
        salt = base64.b64decode(salt_b64)
        expected = base64.b64decode(hash_b64)
        dk = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, 200_000)
        return hmac.compare_digest(dk, expected)
    except Exception:
        return False


_EPHEMERAL_KEY: str | None = None


def _fernet() -> Fernet:
    global _EPHEMERAL_KEY
    key = settings.session_encryption_key
    if not key:
        # Dev-only ephemeral key, generated ONCE per process: sessions do NOT
        # survive a restart, by design. (Previously a fresh key was generated
        # on every call, which made decryption impossible — fixed 2026-11-28.)
        if _EPHEMERAL_KEY is None:
            _EPHEMERAL_KEY = Fernet.generate_key().decode()
        key = _EPHEMERAL_KEY
    return Fernet(key.encode())


def encrypt_session(payload: bytes) -> bytes:
    return _fernet().encrypt(payload)


def decrypt_session(token: bytes) -> bytes:
    try:
        return _fernet().decrypt(token)
    except InvalidToken as exc:
        raise ValueError("session token is invalid or was encrypted with another key") from exc


def new_device_token() -> str:
    return secrets.token_urlsafe(32)
