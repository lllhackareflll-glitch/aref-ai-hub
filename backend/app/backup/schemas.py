"""Pydantic schemas for the app-account + backup API.

No schema ever carries a password hash, a raw token hash, or the
decrypted backup contents. The backup blob travels as base64 text
because the client encrypts raw bytes (the AES-GCM envelope).
"""
import re

from pydantic import BaseModel, Field, field_validator

_EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


class AccountAuthIn(BaseModel):
    email: str = Field(..., min_length=3, max_length=320)
    password: str = Field(..., min_length=8, max_length=72)

    @field_validator("email")
    @classmethod
    def _normalise_email(cls, v: str) -> str:
        email = v.strip().lower()
        if not _EMAIL_RE.match(email):
            raise ValueError("invalid email address")
        return email

    @field_validator("password")
    @classmethod
    def _password_bytes(cls, v: str) -> str:
        # bcrypt's 72-byte limit: reject instead of truncating.
        if len(v.encode("utf-8")) > 72:
            raise ValueError("password is too long (max 72 bytes)")
        return v


class AccountAuthOut(BaseModel):
    id: str
    email: str
    token: str  # session token — shown once, store it in secure storage
    expires_at: str


class AccountMeOut(BaseModel):
    id: str
    email: str
    created_at: str
    backup: dict | None = None  # {size_bytes, updated_at, version} or null


class BackupUploadIn(BaseModel):
    blob_b64: str = Field(..., min_length=1)
    version: int = Field(default=1, ge=1)


class BackupOut(BaseModel):
    blob_b64: str
    size_bytes: int
    version: int
    updated_at: str


class BackupMetaOut(BaseModel):
    size_bytes: int
    version: int
    updated_at: str
