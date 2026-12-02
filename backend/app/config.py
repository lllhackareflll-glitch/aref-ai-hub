"""Application configuration. Secrets come only from the environment."""
from dotenv import load_dotenv
from pydantic_settings import BaseSettings, SettingsConfigDict

# Export .env into os.environ: pydantic Settings reads .env for its
# own fields only, but the council providers read API keys straight
# from os.environ — without this, keys placed in backend/.env were
# silently ignored (health kept reporting no_key).
load_dotenv()


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    app_env: str = "development"
    app_secret_key: str = "change-me-to-a-long-random-string"
    session_encryption_key: str = ""  # Fernet key, base64. Required in production.
    database_url: str = "sqlite:///./aref_ai_hub.db"
    redis_url: str = "redis://localhost:6379/0"
    backend_host: str = "0.0.0.0"
    backend_port: int = 8000
    cors_origins: str = "http://localhost:3000,http://localhost:8080"
    default_region: str = "US-TX"
    cloud_region: str = "us-texas"

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]

    def validate_production(self) -> list[str]:
        """Return a list of blocking configuration problems."""
        problems = []
        if self.app_env == "production":
            if not self.session_encryption_key:
                problems.append("SESSION_ENCRYPTION_KEY is required in production")
            if self.app_secret_key.startswith("change-me"):
                problems.append("APP_SECRET_KEY must be changed in production")
            if "sqlite" in self.database_url:
                problems.append("PostgreSQL is required in production, not SQLite")
        return problems


settings = Settings()
