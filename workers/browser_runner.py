"""Local Windows worker — isolated browser contexts (Playwright).

One Playwright browser context per AgentAccount.profile_key, stored under
a per-account profile directory that is excluded from Git. CAPTCHA, MFA
and bot checks are never bypassed: the user completes them in the
workspace, and the worker only continues after a successful login.
"""
from pathlib import Path

PROFILE_ROOT = Path.home() / ".aref-ai-hub" / "browser-profiles"


def profile_dir(profile_key: str) -> Path:
    return PROFILE_ROOT / profile_key


def launch_context(playwright, profile_key: str):
    """Return a persistent Playwright context for one account only."""
    return playwright.chromium.launch_persistent_context(
        str(profile_dir(profile_key)),
        headless=False,
        viewport={"width": 1280, "height": 800},
    )
