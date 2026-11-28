"""Base adapter: every provider declares what it can actually do.

An adapter must never claim a capability that has not been tested.
`check()` returns the verified status; the UI shows exactly that.
"""
from dataclasses import dataclass, field


@dataclass
class Capability:
    webview_embed: str = "untested"      # verified | blocked | untested
    system_browser_fallback: str = "supported"
    official_api: str = "none"          # none | partial | full
    manual_login: str = "supported"
    file_upload: str = "untested"
    notes: str = ""


@dataclass
class BaseAdapter:
    slug: str
    display_name: str
    website_url: str
    capability: Capability = field(default_factory=Capability)

    def check(self) -> Capability:
        return self.capability

    def workspace_url(self) -> str:
        return self.website_url
