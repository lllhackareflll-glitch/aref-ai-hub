"""AREF AI HUB backend — FastAPI entrypoint."""
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .config import settings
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
app.include_router(conferences.router)

SEED_PROVIDERS = [
    ("muse", "Muse Meta", "https://muse.ai/"),
    ("grok", "Grok", "https://grok.com/"),
    ("chatgpt", "ChatGPT", "https://chatgpt.com/"),
    ("generic", "Other AI", ""),
]


@app.on_event("startup")
def seed():
    Base.metadata.create_all(bind=engine)
    from .database import SessionLocal
    db = SessionLocal()
    try:
        for slug, name, url in SEED_PROVIDERS:
            if not db.query(Provider).filter(Provider.slug == slug).first():
                db.add(Provider(slug=slug, display_name=name, website_url=url))
        db.commit()
    finally:
        db.close()


@app.get("/health")
def health():
    problems = settings.validate_production()
    return {
        "status": "ok" if not problems else "degraded",
        "version": "0.1.0",
        "cloud_region": settings.cloud_region,
        "config_problems": problems,
    }
