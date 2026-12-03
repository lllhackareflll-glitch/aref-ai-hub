"""bcrypt password hashing + opaque session tokens for app accounts.

Nothing here ever logs or returns a password or a raw token. Only
the bcrypt hash of a password and the SHA-256 hash of a session
token are stored.
"""
import hashlib
import secrets

import bcrypt

# bcrypt cost factor. 12 is the current recommended default; raising
# it later only affects newly created / re-hashed passwords.
BCRYPT_ROUNDS = 12

# bcrypt silently truncates passwords longer than 72 bytes, so the
# API must reject them instead of hashing a prefix of the password.
BCRYPT_MAX_PASSWORD_BYTES = 72


def hash_password(password: str) -> str:
    """bcrypt-hash ``password``. Raises ValueError if too long."""
    raw = password.encode("utf-8")
    if len(raw) > BCRYPT_MAX_PASSWORD_BYTES:
        raise ValueError("password is too long (bcrypt limit: 72 bytes)")
    return bcrypt.hashpw(raw, bcrypt.gensalt(rounds=BCRYPT_ROUNDS)).decode("utf-8")


def verify_password(password: str, password_hash: str) -> bool:
    """Constant-time-ish bcrypt check; False on any malformed input."""
    try:
        return bcrypt.checkpw(
            password.encode("utf-8"), password_hash.encode("utf-8")
        )
    except Exception:
        return False


def new_session_token() -> str:
    """A random, unguessable session token (returned to the client once)."""
    return secrets.token_urlsafe(48)


def hash_token(token: str) -> str:
    """SHA-256 hex of a session token — what is stored server-side."""
    return hashlib.sha256(token.encode("utf-8")).hexdigest()
