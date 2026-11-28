from app.config import Settings


def test_production_requires_encryption_key():
    s = Settings(app_env="production", session_encryption_key="", app_secret_key="x")
    assert "SESSION_ENCRYPTION_KEY" in " ".join(s.validate_production())


def test_dev_config_loads():
    s = Settings()
    assert s.default_region == "US-TX"
    assert s.cloud_region == "us-texas"
    assert isinstance(s.cors_origin_list, list)
