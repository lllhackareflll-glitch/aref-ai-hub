"""Account management: unlimited accounts, one isolated profile each."""
import uuid

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ..database import get_db
from ..models import AgentAccount, Provider
from ..schemas import AccountCreate, AccountOut

router = APIRouter(prefix="/accounts", tags=["accounts"])


def _provider_slug(account: AgentAccount) -> str:
    return account.provider.slug if account.provider else ""


@router.get("", response_model=list[AccountOut])
def list_accounts(db: Session = Depends(get_db)):
    accounts = db.query(AgentAccount).all()
    return [
        AccountOut(
            id=a.id, provider_slug=_provider_slug(a), display_name=a.display_name,
            status=a.status, region=a.region,
            last_activity_at=a.last_activity_at.isoformat() if a.last_activity_at else None,
        )
        for a in accounts
    ]


@router.post("", response_model=AccountOut, status_code=201)
def create_account(payload: AccountCreate, db: Session = Depends(get_db)):
    provider = db.query(Provider).filter(Provider.slug == payload.provider_slug).first()
    if provider is None:
        raise HTTPException(status_code=404, detail=f"unknown provider: {payload.provider_slug}")
    # NOTE: demo user id — real auth (JWT + device token) is wired in main.py
    # middleware in production; see docs/SECURITY.md.
    account = AgentAccount(
        display_name=payload.display_name,
        provider_id=provider.id,
        user_id="00000000-0000-0000-0000-000000000000",
        profile_key=f"profile-{uuid.uuid4().hex[:12]}",
        status="needs_login",
        region=payload.region,
    )
    db.add(account)
    db.commit()
    db.refresh(account)
    return AccountOut(
        id=account.id, provider_slug=provider.slug, display_name=account.display_name,
        status=account.status, region=account.region, last_activity_at=None,
    )


@router.delete("/{account_id}", status_code=204)
def remove_account(account_id: str, db: Session = Depends(get_db)):
    account = db.query(AgentAccount).filter(AgentAccount.id == account_id).first()
    if account is None:
        raise HTTPException(status_code=404, detail="account not found")
    db.delete(account)
    db.commit()
    return None
