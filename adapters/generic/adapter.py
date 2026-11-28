""" Other AI adapter."""
from adapters.base import BaseAdapter, Capability

ADAPTER = BaseAdapter(
    slug="generic",
    display_name="Other AI",
    website_url="",
    capability=Capability(
        webview_embed="untested",
        system_browser_fallback="supported",
        official_api="none",
        manual_login="supported",
        file_upload="untested",
        notes="Generic container; capability is checked per provider at runtime.",
    ),
)
