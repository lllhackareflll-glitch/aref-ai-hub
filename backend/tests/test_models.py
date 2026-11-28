from app.models import AgentAccount, Provider, User


def test_account_isolation_fields():
    a = AgentAccount(display_name="Muse 01", profile_key="profile-abc123")
    b = AgentAccount(display_name="Muse 02", profile_key="profile-def456")
    assert a.profile_key != b.profile_key
    assert a.status == "needs_login"
    assert a.region == "US-TX"


def test_provider_flags_are_honest():
    p = Provider(slug="muse", display_name="Muse Meta", website_url="https://www.meta.ai/")
    assert p.has_public_api is False
    assert p.webview_supported is False
