""" ChatGPT adapter."""
from adapters.base import BaseAdapter, Capability

ADAPTER = BaseAdapter(
    slug="chatgpt",
    display_name="ChatGPT",
    website_url="https://chatgpt.com/",
    capability=Capability(
        webview_embed="untested",
        system_browser_fallback="supported",
        official_api="partial",
        manual_login="supported",
        file_upload="untested",
        notes="Official API exists for some features; full website workspace still needs manual login.",
    ),
)
