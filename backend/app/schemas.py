"""Pydantic schemas for the API (no secrets in responses)."""
from pydantic import BaseModel, Field


class AccountCreate(BaseModel):
    provider_slug: str = Field(..., examples=["muse"])
    display_name: str = Field(..., min_length=1, max_length=200)
    region: str = "US-TX"


class AccountOut(BaseModel):
    id: str
    provider_slug: str
    display_name: str
    status: str
    region: str
    last_activity_at: str | None = None


class TaskCreate(BaseModel):
    title: str = Field(..., min_length=1, max_length=500)
    instruction: str = Field(..., min_length=1)


class TaskOut(BaseModel):
    id: str
    account_id: str
    title: str
    status: str


class ProviderOut(BaseModel):
    slug: str
    display_name: str
    website_url: str
    webview_supported: bool
    has_public_api: bool
    notes: str
