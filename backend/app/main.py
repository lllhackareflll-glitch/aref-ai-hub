"""AREF AI HUB backend — FastAPI entrypoint."""
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .backup import models as backup_models  # noqa: F401  (registers tables)
from .backup.router import router as backup_router
from .config import settings
from .council import models as council_models  # noqa: F401  (registers tables)
from .council.router import router as council_router
from .database import Base, engine
from .models import Provider
from .routers import accounts, conferences, providers, tasks

app = FastAPI(title="AREF AI HUB", version="0.1.0", docs_url="/docs")
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
app.include_router(providers.router)
app.include_router(accounts.router)
app.include_router(tasks.router)
app.include_router(conferences.router)  # local conferences: untouched
app.include_router(backup_router)  # app account + encrypted backup
app.include_router(council_router)  # hosted AREF AI COUNCIL

SEED_PROVIDERS = [
    ("muse", "Muse Meta", "https://muse.ai/"),
    ("grok", "Grok", "https://grok.com/"),
    ("chatgpt", "ChatGPT", "https://chatgpt.com/"),
    ("generic", "Other AI", ""),
]


@app.on_event("startup")
def seed():
    Base.metadata.create_all(bind=engine)
    # Council recovery: sessions stuck in `running` after a restart become
    # `interrupted` (resumable via POST /council/sessions/{id}/resume).
    from .council import recover_interrupted_sessions

    recover_interrupted_sessions()
    from .database import SessionLocal

    db = SessionLocal()
    try:
        for slug, name, url in SEED_PROVIDERS:
            if not db.query(Provider).filter(Provider.slug == slug).first():
                db.add(Provider(slug=slug, display_name=name, website_url=url))
        db.commit()
    finally:
        db.close()


@app.get("/")
def root():
    # HF Spaces (and other hosts) health-check the root path; keep it tiny.
    return {"status": "ok", "service": "turkbot-council"}


@app.get("/health")
def health():
    problems = settings.validate_production()
    return {
        "status": "ok" if not problems else "degraded",
        "version": "0.1.0",
        "cloud_region": settings.cloud_region,
        "config_problems": problems,
    }
