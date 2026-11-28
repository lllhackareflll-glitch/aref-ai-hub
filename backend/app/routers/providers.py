"""Provider catalogue — capabilities are facts, not promises."""
from fastapi import APIRouter

from ..schemas import ProviderOut

router = APIRouter(prefix="/providers", tags=["providers"])

PROVIDERS = [
    ProviderOut(
        slug="muse", display_name="Muse Meta",
        website_url="https://www.meta.ai/",
        webview_supported=False,
        has_public_api=False,
        notes="No public API. Real website workspace via WebView where permitted; "
              "system-browser fallback where blocked. Manual login required.",
    ),
    ProviderOut(
        slug="grok", display_name="Grok",
        website_url="https://grok.com/",
        webview_supported=False,
        has_public_api=False,
        notes="Embedded access not verified; use system-browser fallback until tested.",
    ),
    ProviderOut(
        slug="chatgpt", display_name="ChatGPT",
        website_url="https://chatgpt.com/",
        webview_supported=False,
        has_public_api=True,
        notes="Official API exists for some features, but the full website workspace "
              "still requires manual login; embedded access not verified.",
    ),
    ProviderOut(
        slug="generic", display_name="Other AI",
        website_url="",
        webview_supported=False,
        has_public_api=False,
        notes="Generic WebView container; capability is checked per provider.",
    ),
]


@router.get("", response_model=list[ProviderOut])
def list_providers():
    return PROVIDERS
