""" Grok adapter."""
from adapters.base import BaseAdapter, Capability

ADAPTER = BaseAdapter(
    slug="grok",
    display_name="Grok",
    website_url="https://grok.com/",
    capability=Capability(
        webview_embed="untested",
        system_browser_fallback="supported",
        official_api="none",
        manual_login="supported",
        file_upload="untested",
        notes="Embedded access not verified; system-browser fallback until tested.",
    ),
)
