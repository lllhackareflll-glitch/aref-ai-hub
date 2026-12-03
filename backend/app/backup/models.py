"""App-account tables: accounts, sessions, one encrypted backup each.

These live in the same database as the rest of the app (SQLite by
default, PostgreSQL when DATABASE_URL is set). The backup blob is
opaque ciphertext — see ``app/backup/__init__.py``.
"""
import datetime as dt
import uuid

from sqlalchemy import Column, DateTime, ForeignKey, Integer, String, Text

from ..database import Base


def _uuid():
    return str(uuid.uuid4())


def _now():
    return dt.datetime.utcnow()


class AppAccount(Base):
    """One app-level account (email + bcrypt password hash)."""

    __tablename__ = "app_accounts"
    id = Column(String(36), primary_key=True, default=_uuid)
    email = Column(String(320), unique=True, nullable=False)  # lowercased
    password_hash = Column(String(200), nullable=False)  # bcrypt, never plaintext
    created_at = Column(DateTime, default=_now, nullable=False)


class AppSession(Base):
    """One issued session token. Only its SHA-256 hash is stored."""

    __tablename__ = "app_sessions"
    id = Column(String(36), primary_key=True, default=_uuid)
    account_id = Column(String(36), ForeignKey("app_accounts.id"), nullable=False)
    token_hash = Column(String(64), unique=True, nullable=False)  # sha256 hex
    expires_at = Column(DateTime, nullable=False)
    created_at = Column(DateTime, default=_now, nullable=False)
    last_used_at = Column(DateTime, nullable=True)


class AppBackup(Base):
    """One encrypted backup blob per account (upsert on upload).

    ``blob_b64`` is base64 of the client's AES-256-GCM envelope —
    opaque to this server. ``size_bytes`` is the decoded blob size.
    """

    __tablename__ = "app_backups"
    account_id = Column(
        String(36), ForeignKey("app_accounts.id"), primary_key=True
    )
    blob_b64 = Column(Text, nullable=False)
    size_bytes = Column(Integer, nullable=False)
    version = Column(Integer, nullable=False, default=1)
    updated_at = Column(DateTime, default=_now, nullable=False)
