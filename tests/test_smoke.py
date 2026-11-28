"""Top-level smoke tests: repo hygiene (no secrets, no fake accounts)."""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent


def test_no_env_file_committed():
    assert not (ROOT / ".env").exists()


def test_gitignore_blocks_secrets():
    gi = (ROOT / ".gitignore").read_text(encoding="utf-8")
    for token in (".env", "*.key", "sessions/", "browser-profiles/"):
        assert token in gi


def test_readme_states_muse_has_no_public_api():
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    assert "no public API" in readme.lower() or "هیچ API عمومی" in readme
