"""Council HTTP API. Polling is the base contract; SSE is a bonus.

Auth: this app has no auth middleware yet (existing routers are open,
e.g. /accounts, /conferences). The council follows the same convention.
POST /council/admin/backup additionally requires the X-Admin-Token
header when the COUNCIL_ADMIN_TOKEN env var is set; set it in
production. Never send an API key to any endpoint here.
"""
import json
import os
import shutil
import time
from datetime import datetime

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from fastapi.responses import StreamingResponse
from sqlalchemy.orm import Session

from ..config import settings
from ..database import SessionLocal, get_db
from . import orchestrator
from .models import CouncilMessage, CouncilSession, CouncilVote
from .providers import provider_statuses
from .schemas import (
    CouncilHealthOut,
    CouncilMessageCreate,
    CouncilMessageOut,
    CouncilProviderHealth,
    CouncilSessionCreate,
    CouncilSessionListItem,
    CouncilSessionOut,
    CouncilSummaryOut,
    CouncilVoteOut,
)

router = APIRouter(prefix="/council", tags=["council"])
VERSION = "0.1.0"


def _msg_out(m: CouncilMessage) -> CouncilMessageOut:
    return CouncilMessageOut(
        id=m.id,
        agentId=m.agent_id,
        agentName=m.agent_name or "",
        role=m.role or "",
        content=m.content or "",
        round=m.round or 0,
        type=m.type or "agent",
        createdAt=m.created_at.isoformat() if m.created_at else "",
        tokensUsed=m.tokens_used or 0,
    )


def _session_out(db: Session, s: CouncilSession) -> CouncilSessionOut:
    msgs = (
        db.query(CouncilMessage)
        .filter(CouncilMessage.session_id == s.id)
        .order_by(CouncilMessage.created_at, CouncilMessage.id)
        .all()
    )
    votes = (
        db.query(CouncilVote)
        .filter(CouncilVote.session_id == s.id)
        .order_by(CouncilVote.created_at)
        .all()
    )
    summary = None
    if s.summary_json:
        try:
            data = json.loads(s.summary_json)
            summary = CouncilSummaryOut(**{k: str(data.get(k, "")) for k in
                                           CouncilSummaryOut.model_fields})
        except Exception:
            summary = None
    return CouncilSessionOut(
        sessionId=s.id,
        title=s.title or "",
        status=s.status,
        currentRound=s.current_round or 0,
        messages=[_msg_out(m) for m in msgs],
        votes=[CouncilVoteOut(agentId=v.agent_id, agentName=v.agent_name,
                              choice=v.choice, reason=v.reason or "")
               for v in votes],
        summary=summary,
        tokenUsage={"total": s.tokens_used or 0, "budget": s.token_budget or 60000},
        isArchived=bool(s.is_archived),
    )


def _get_or_404(db: Session, session_id: str) -> CouncilSession:
    s = db.query(CouncilSession).filter(CouncilSession.id == session_id).first()
    if s is None:
        raise HTTPException(status_code=404, detail="council session not found")
    return s


@router.get("/health", response_model=CouncilHealthOut)
def council_health(db: Session = Depends(get_db)):
    providers = provider_statuses(db=db)
    ok = any(p["configured"] and p["status"] == "ok" for p in providers)
    return CouncilHealthOut(
        status="ok" if ok else "degraded",
        providers=[CouncilProviderHealth(**p) for p in providers],
        version=VERSION,
    )


@router.post("/sessions", status_code=201)
def create_session(payload: CouncilSessionCreate, db: Session = Depends(get_db)):
    settings_in = payload.settings
    max_rounds = settings_in.maxRounds if settings_in else 5
    token_budget = settings_in.tokenBudget if settings_in else 60000
    settings_json = json.dumps(
        settings_in.model_dump() if settings_in else {}, ensure_ascii=False)
    agent_ids = payload.agentIds or []
    session = CouncilSession(
        title=payload.title or "",
        status="running",
        current_round=0,
        max_rounds=max_rounds,
        token_budget=token_budget,
        agent_ids_json=json.dumps(agent_ids),
        settings_json=settings_json,
    )
    db.add(session)
    db.commit()
    db.refresh(session)
    db.add(CouncilMessage(session_id=session.id, agent_id=None,
                          agent_name="کاربر", role="user",
                          content=payload.message, round=0, type="user"))
    db.commit()
    orchestrator.run_session_in_background(session.id)
    return {"sessionId": session.id, "status": "running"}


@router.get("/sessions", response_model=list[CouncilSessionListItem])
def list_sessions(archived: bool | None = None, db: Session = Depends(get_db)):
    q = db.query(CouncilSession)
    if archived is not None:
        q = q.filter(CouncilSession.is_archived == archived)
    rows = q.order_by(CouncilSession.created_at.desc()).all()
    return [CouncilSessionListItem(
        sessionId=s.id, title=s.title or "", status=s.status,
        currentRound=s.current_round or 0, isArchived=bool(s.is_archived),
        createdAt=s.created_at.isoformat() if s.created_at else "")
        for s in rows]


@router.get("/sessions/{session_id}", response_model=CouncilSessionOut)
def get_session(session_id: str, db: Session = Depends(get_db)):
    return _session_out(db, _get_or_404(db, session_id))


@router.post("/sessions/{session_id}/messages")
def add_message(session_id: str, payload: CouncilMessageCreate,
                db: Session = Depends(get_db),
                idempotency_key: str | None = Header(default=None,
                                                     alias="Idempotency-Key")):
    session = _get_or_404(db, session_id)
    if idempotency_key:
        existing = (
            db.query(CouncilMessage)
            .filter(CouncilMessage.session_id == session_id,
                    CouncilMessage.idempotency_key == idempotency_key)
            .first()
        )
        if existing is not None:
            return {"ok": True, "duplicate": True, "messageId": existing.id}
    msg = CouncilMessage(session_id=session.id, agent_id=None,
                         agent_name="کاربر", role="user",
                         content=payload.content, round=session.current_round,
                         type="user", idempotency_key=idempotency_key)
    db.add(msg)
    db.commit()
    db.refresh(msg)
    return {"ok": True, "messageId": msg.id}


@router.post("/sessions/{session_id}/cancel")
def cancel_session(session_id: str, db: Session = Depends(get_db)):
    session = _get_or_404(db, session_id)
    if session.status not in ("done", "failed", "cancelled"):
        session.status = "cancelled"
        session.completed_at = datetime.utcnow()
        db.commit()
        db.add(CouncilMessage(session_id=session.id, agent_id=None,
                              agent_name="سیستم", role="system",
                              content="جلسه توسط کاربر لغو شد.",
                              round=session.current_round, type="system"))
        db.commit()
    return {"status": "cancelled"}


@router.post("/sessions/{session_id}/archive")
def archive_session(session_id: str, db: Session = Depends(get_db)):
    session = _get_or_404(db, session_id)
    session.is_archived = True
    db.commit()
    return {"ok": True, "isArchived": True}


@router.post("/sessions/{session_id}/restore")
def restore_session(session_id: str, db: Session = Depends(get_db)):
    session = _get_or_404(db, session_id)
    session.is_archived = False
    db.commit()
    return {"ok": True, "isArchived": False}


@router.post("/sessions/{session_id}/resume")
def resume_session(session_id: str, db: Session = Depends(get_db)):
    """Resume a session interrupted by a server restart (status=interrupted).
    Extension beyond the base contract; see API_CONTRACT.md."""
    session = _get_or_404(db, session_id)
    if session.status != "interrupted":
        raise HTTPException(
            status_code=400,
            detail=f"only interrupted sessions can be resumed (status={session.status})")
    session.status = "running"
    db.commit()
    orchestrator.run_session_in_background(session.id)
    return {"sessionId": session.id, "status": "running"}


@router.get("/sessions/{session_id}/events")
def session_events(session_id: str, request: Request,
                   db: Session = Depends(get_db)):
    """SSE stream of new council messages (bonus; polling also works).
    Streams for up to 30s or until the session reaches a terminal state."""
    _get_or_404(db, session_id)

    def _gen():
        seen: set[str] = set()
        deadline = time.time() + 30
        while time.time() < deadline:
            if request.client is not None and False:
                break
            sdb = SessionLocal()
            try:
                s = sdb.query(CouncilSession).filter(
                    CouncilSession.id == session_id).first()
                if s is None:
                    yield 'event: error\ndata: {"error": "session not found"}\n\n'
                    return
                msgs = (
                    sdb.query(CouncilMessage)
                    .filter(CouncilMessage.session_id == session_id)
                    .order_by(CouncilMessage.created_at, CouncilMessage.id)
                    .all()
                )
                for m in msgs:
                    if m.id in seen:
                        continue
                    seen.add(m.id)
                    yield f"data: {json.dumps(_msg_out(m).model_dump(), ensure_ascii=False)}\n\n"
                if s.status in ("done", "failed", "cancelled"):
                    yield (f"event: done\ndata: "
                           f"{json.dumps({'status': s.status})}\n\n")
                    return
            finally:
                sdb.close()
            time.sleep(0.5)
        yield 'event: timeout\ndata: {"status": "timeout"}\n\n'

    return StreamingResponse(_gen(), media_type="text/event-stream")


@router.post("/admin/backup")
def backup_database(request: Request, db: Session = Depends(get_db)):
    """Copy the SQLite file with a timestamp. PostgreSQL: not supported
    (use pg_dump); returns 501. Requires X-Admin-Token when
    COUNCIL_ADMIN_TOKEN is set."""
    admin_token = os.environ.get("COUNCIL_ADMIN_TOKEN")
    if admin_token:
        token = request.headers.get("X-Admin-Token")
        if token != admin_token:
            raise HTTPException(status_code=401, detail="admin token required")
    url = settings.database_url
    if not url.startswith("sqlite"):
        raise HTTPException(
            status_code=501,
            detail="backup endpoint supports SQLite only; use pg_dump for PostgreSQL")
    path = url.split("sqlite:///", 1)[-1].split("?", 1)[0]
    if not os.path.isabs(path):
        path = os.path.join(os.getcwd(), path)
    if not os.path.exists(path):
        raise HTTPException(status_code=404, detail="sqlite file not found")
    backup_dir = os.path.join(os.path.dirname(path), "backups")
    os.makedirs(backup_dir, exist_ok=True)
    stamp = datetime.utcnow().strftime("%Y%m%dT%H%M%SZ")
    dest = os.path.join(backup_dir, f"council-{stamp}.db")
    shutil.copy2(path, dest)
    return {"ok": True, "path": dest, "size": os.path.getsize(dest)}
