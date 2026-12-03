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

    # Council code auto-activation (Item 1a). Both are optional and
    # have NO committed default: set them in backend/.env (and the
    # same COUNCIL_BOT_SECRET in the bot's .env). Never commit a
    # value here or anywhere in a repo.
    # - council_bot_secret: shared secret the Telegram bot sends as
    #   X-Bot-Secret on POST /council/codes/register. While unset,
    #   registration answers 503 (fail closed, never open).
    # - council_secret: the CB- checksum secret (the same value the
    #   bot holds as COUNCIL_SECRET). The backend re-validates the
    #   FNV-1a checksum with it; while unset, registration answers
    #   503 instead of accepting a code on format alone.
    council_bot_secret: str = ""
    council_secret: str = ""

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
