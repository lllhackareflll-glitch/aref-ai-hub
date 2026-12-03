"""App-account + encrypted backup endpoints.

- POST /account/signup — create an account, returns a session token.
- POST /account/signin — returns a session token.
- GET  /account/me    — the signed-in account + backup metadata.
- POST /account/signout — revoke the current token.
- POST /backup        — upload (upsert) the encrypted blob.
- GET  /backup        — download the encrypted blob.
- DELETE /backup      — delete the stored backup.

Auth: ``Authorization: Bearer <token>``. A missing, unknown or
expired token is 401. The server never sees backup plaintext: the
blob is stored exactly as uploaded and returned exactly as stored.
"""
import base64
import binascii
import datetime as dt

from fastapi import APIRouter, Depends, Header, HTTPException
from sqlalchemy.orm import Session

from ..database import get_db
from .models import AppAccount, AppBackup, AppSession
from .schemas import (
    AccountAuthIn,
    AccountAuthOut,
    AccountMeOut,
    BackupMetaOut,
    BackupOut,
    BackupUploadIn,
)
from .security import hash_password, hash_token, new_session_token, verify_password

router = APIRouter(tags=["app-account-backup"])

# The client must never upload a blob bigger than this: the free
# PythonAnywhere tier has a 512 MB disk cap shared by the whole
# backend, and the app caps its own plaintext backup at the same
# size (10 MiB) before encrypting. The base64 form is ~4/3 larger.
MAX_BACKUP_BYTES = 10 * 1024 * 1024

# Session lifetime: 30 days. The app re-asks for the password when
# the token is gone or expired (e.g. after reinstall, when secure
# storage is wiped with the app).
SESSION_TTL_DAYS = 30


def _issue_session(db: Session, account: AppAccount) -> AccountAuthOut:
    token = new_session_token()
    now = dt.datetime.utcnow()
    db.add(
        AppSession(
            account_id=account.id,
            token_hash=hash_token(token),
            expires_at=now + dt.timedelta(days=SESSION_TTL_DAYS),
            created_at=now,
        )
    )
    db.commit()
    return AccountAuthOut(
        id=account.id,
        email=account.email,
        token=token,
        expires_at=(now + dt.timedelta(days=SESSION_TTL_DAYS)).isoformat() + "Z",
    )


def _bearer_token(authorization: str | None) -> str:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="missing session token")
    token = authorization[len("Bearer "):].strip()
    if not token:
        raise HTTPException(status_code=401, detail="missing session token")
    return token


def get_current_account(
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> AppAccount:
    """Resolve the Bearer token to its account, or 401."""
    token = _bearer_token(authorization)
    session = (
        db.query(AppSession)
        .filter(AppSession.token_hash == hash_token(token))
        .first()
    )
    if session is None or session.expires_at < dt.datetime.utcnow():
        raise HTTPException(status_code=401, detail="invalid or expired session")
    account = (
        db.query(AppAccount).filter(AppAccount.id == session.account_id).first()
    )
    if account is None:
        raise HTTPException(status_code=401, detail="invalid or expired session")
    session.last_used_at = dt.datetime.utcnow()
    db.commit()
    return account


@router.post("/account/signup", response_model=AccountAuthOut, status_code=201)
def signup(payload: AccountAuthIn, db: Session = Depends(get_db)):
    existing = (
        db.query(AppAccount).filter(AppAccount.email == payload.email).first()
    )
    if existing is not None:
        # Same message as a failed sign-in would give an attacker
        # nothing to enumerate with; the 409 status is the signal
        # the app uses to say "this email is already registered".
        raise HTTPException(status_code=409, detail="email already registered")
    account = AppAccount(
        email=payload.email, password_hash=hash_password(payload.password)
    )
    db.add(account)
    db.commit()
    db.refresh(account)
    return _issue_session(db, account)


@router.post("/account/signin", response_model=AccountAuthOut)
def signin(payload: AccountAuthIn, db: Session = Depends(get_db)):
    account = (
        db.query(AppAccount).filter(AppAccount.email == payload.email).first()
    )
    # Unknown email and wrong password give the same 401, so the
    # endpoint cannot be used to enumerate registered emails.
    if account is None or not verify_password(
        payload.password, account.password_hash
    ):
        raise HTTPException(status_code=401, detail="invalid email or password")
    return _issue_session(db, account)


@router.get("/account/me", response_model=AccountMeOut)
def me(account: AppAccount = Depends(get_current_account), db: Session = Depends(get_db)):
    backup = (
        db.query(AppBackup).filter(AppBackup.account_id == account.id).first()
    )
    meta = None
    if backup is not None:
        meta = {
            "size_bytes": backup.size_bytes,
            "version": backup.version,
            "updated_at": backup.updated_at.isoformat() + "Z",
        }
    return AccountMeOut(
        id=account.id,
        email=account.email,
        created_at=account.created_at.isoformat() + "Z",
        backup=meta,
    )


@router.post("/account/signout", status_code=204)
def signout(
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
):
    token = _bearer_token(authorization)
    session = (
        db.query(AppSession)
        .filter(AppSession.token_hash == hash_token(token))
        .first()
    )
    if session is not None:
        db.delete(session)
        db.commit()
    return None


@router.post("/backup", response_model=BackupMetaOut, status_code=201)
def upload_backup(
    payload: BackupUploadIn,
    account: AppAccount = Depends(get_current_account),
    db: Session = Depends(get_db),
):
    try:
        blob = base64.b64decode(payload.blob_b64, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail="blob_b64 is not valid base64")
    if len(blob) == 0:
        raise HTTPException(status_code=400, detail="backup blob is empty")
    if len(blob) > MAX_BACKUP_BYTES:
        raise HTTPException(
            status_code=413, detail="backup is too large (max 10 MB)"
        )
    now = dt.datetime.utcnow()
    existing = (
        db.query(AppBackup).filter(AppBackup.account_id == account.id).first()
    )
    if existing is None:
        db.add(
            AppBackup(
                account_id=account.id,
                blob_b64=payload.blob_b64,
                size_bytes=len(blob),
                version=payload.version,
                updated_at=now,
            )
        )
    else:
        existing.blob_b64 = payload.blob_b64
        existing.size_bytes = len(blob)
        existing.version = payload.version
        existing.updated_at = now
    db.commit()
    return BackupMetaOut(
        size_bytes=len(blob), version=payload.version, updated_at=now.isoformat() + "Z"
    )


@router.get("/backup", response_model=BackupOut)
def download_backup(
    account: AppAccount = Depends(get_current_account),
    db: Session = Depends(get_db),
):
    backup = (
        db.query(AppBackup).filter(AppBackup.account_id == account.id).first()
    )
    if backup is None:
        raise HTTPException(status_code=404, detail="no backup stored yet")
    return BackupOut(
        blob_b64=backup.blob_b64,
        size_bytes=backup.size_bytes,
        version=backup.version,
        updated_at=backup.updated_at.isoformat() + "Z",
    )


@router.delete("/backup", status_code=204)
def delete_backup(
    account: AppAccount = Depends(get_current_account),
    db: Session = Depends(get_db),
):
    backup = (
        db.query(AppBackup).filter(AppBackup.account_id == account.id).first()
    )
    if backup is not None:
        db.delete(backup)
        db.commit()
    return None
