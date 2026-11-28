""" Muse Meta adapter."""
from adapters.base import BaseAdapter, Capability

ADAPTER = BaseAdapter(
    slug="muse",
    display_name="Muse Meta",
    website_url="https://www.meta.ai/",
    capability=Capability(
        webview_embed="untested",
        system_browser_fallback="supported",
        official_api="none",
        manual_login="supported",
        file_upload="untested",
        notes="No public API. WebView embedding is NOT verified and may be blocked; system-browser fallback is the supported path until tested with a real account.",
    ),
)
