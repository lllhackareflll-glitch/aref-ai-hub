"""Council HTTP API. Polling is the base contract; SSE is a bonus.

Auth: this app has no auth middleware yet (existing routers are open,
e.g. /accounts, /conferences). The council follows the same convention.
POST /council/admin/backup additionally requires the X-Admin-Token
header when the COUNCIL_ADMIN_TOKEN env var is set; set it in
production. Never send an API key to any endpoint here.

Council-code auto-activation (Item 1a) is the one authenticated
corner: POST /council/codes/register requires the X-Bot-Secret
header (shared secret COUNCIL_BOT_SECRET, in the backend .env and
the bot .env — never committed). GET /council/codes/pending needs
no secret: it returns at most one code, only for the device id in
the query, and only while it is pending and unexpired. POST
/council/codes/consume needs no secret either: the code itself is
the credential (only a device that holds it and passed the local
checksum can consume it), and consumption is one atomic UPDATE …
WHERE status='pending', so a code can never be claimed twice.
"""
import json
import os
import shutil
import time
from datetime import datetime

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.responses import JSONResponse, StreamingResponse
from sqlalchemy.orm import Session

from ..config import settings
from ..database import SessionLocal, get_db
from . import orchestrator
from .codes import (
    expiry_end_of_day,
    format_code,
    normalise_code,
    parse_council_code,
)
from .models import CouncilMessage, CouncilPendingCode, CouncilSession, CouncilVote
from .providers import provider_statuses
from .schemas import (
    CouncilCodeConsume,
    CouncilCodeRegister,
    CouncilHealthOut,
    CouncilMessageCreate,
    CouncilMessageOut,
    CouncilPendingCodeOut,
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
        content=(m.content or "").split("\n[تصویر پیوست: ")[0] + ("\n🖼 تصویر پیوست" if "\n[تصویر پیوست: " in (m.content or "") else ""),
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


# ---------------- Council-code auto-activation (Item 1a) ----------------
# Flow: bot issues a CB- code with make_council_key() -> immediately
# POSTs it here (BEFORE sending the code to the user) -> the app,
# when the council section opens, GETs its own device's pending code,
# validates it locally (checksum + device binding + expiry, the same
# check as manual entry), activates it offline, then POSTs /consume.
# Manual entry stays the fallback: if registration ever fails, the
# bot still sends the code to the user and the user types it in.

def _require_bot_secret(request: Request) -> None:
    """Bot-only auth for POST /council/codes/register, following the
    X-Admin-Token pattern of /council/admin/backup. Fail closed:
    while COUNCIL_BOT_SECRET is unset, registration is unavailable
    (503), never open."""
    secret = settings.council_bot_secret
    if not secret:
        raise HTTPException(
            status_code=503, detail="council bot secret not configured")
    if request.headers.get("X-Bot-Secret") != secret:
        raise HTTPException(status_code=401, detail="bot secret required")


def _pending_code_out(row: CouncilPendingCode) -> CouncilPendingCodeOut:
    return CouncilPendingCodeOut(
        code=row.code,
        deviceId=row.device_id,
        plan=row.plan,
        expiresAt=row.expires_at.isoformat() if row.expires_at else "",
        status=row.status,
        createdAt=row.created_at.isoformat() if row.created_at else "",
    )


@router.post("/codes/register", status_code=201)
def register_pending_code(
        payload: CouncilCodeRegister, request: Request,
        db: Session = Depends(get_db)):
    """Bot-only: store a freshly issued CB- code as pending for one
    device. 401 without/invalid X-Bot-Secret, 503 while the bot
    secret or the CB- checksum secret is unconfigured, 400 on a
    malformed code / a code not issued for this device / a plan or
    expiry that disagrees with the code, 409 when a DIFFERENT
    pending code already exists for this device (the bot must still
    send the new code to the user — manual entry is the fallback).
    Re-registering the SAME code for the same device is idempotent
    (200, duplicate=true) so a bot retry after a timeout is safe.
    Expired pending rows never block a new registration."""
    _require_bot_secret(request)
    if not settings.council_secret:
        raise HTTPException(
            status_code=503, detail="council secret not configured")
    try:
        plan, expiry = parse_council_code(
            payload.code, payload.deviceId, settings.council_secret)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    if payload.plan is not None and str(payload.plan) != plan:
        raise HTTPException(
            status_code=400,
            detail="plan does not match the code")
    if payload.expiresAt:
        try:
            given = datetime.fromisoformat(
                payload.expiresAt.replace("Z", "+00:00"))
        except ValueError:
            raise HTTPException(
                status_code=400, detail="expiresAt is not a valid date")
        if given.date() != expiry:
            raise HTTPException(
                status_code=400,
                detail="expiresAt does not match the code")
    formatted = format_code(normalise_code(payload.code))
    now = datetime.utcnow()
    existing = (
        db.query(CouncilPendingCode)
        .filter(CouncilPendingCode.device_id == payload.deviceId,
                CouncilPendingCode.status == "pending",
                CouncilPendingCode.expires_at > now)
        .order_by(CouncilPendingCode.created_at.desc())
        .first()
    )
    if existing is not None:
        if existing.code == formatted:
            # Idempotent retry: same code, same device — 200, not
            # the decorator's 201 (a new row was NOT created).
            return JSONResponse(
                status_code=200,
                content={"ok": True, "duplicate": True,
                         **_pending_code_out(existing).model_dump()})
        raise HTTPException(
            status_code=409,
            detail="a pending council code already exists for this device")
    row = CouncilPendingCode(
        device_id=payload.deviceId,
        code=formatted,
        plan=plan,
        expires_at=expiry_end_of_day(expiry),
        status="pending",
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return {"ok": True, "duplicate": False,
            **_pending_code_out(row).model_dump()}


@router.get("/codes/pending", response_model=CouncilPendingCodeOut)
def get_pending_code(deviceId: str = Query(..., min_length=1),
                     db: Session = Depends(get_db)):
    """The app's pickup call: the one pending, unexpired code for
    this device id, or 404 when there is none. No secret needed —
    the row is only ever returned for the device id in the query,
    and the app still has to pass its own local checksum check
    before the code activates. Expired rows are never returned."""
    now = datetime.utcnow()
    row = (
        db.query(CouncilPendingCode)
        .filter(CouncilPendingCode.device_id == deviceId,
                CouncilPendingCode.status == "pending",
                CouncilPendingCode.expires_at > now)
        .order_by(CouncilPendingCode.created_at.desc())
        .first()
    )
    if row is None:
        raise HTTPException(
            status_code=404, detail="no pending council code for this device")
    return _pending_code_out(row)


@router.post("/codes/consume")
def consume_pending_code(payload: CouncilCodeConsume,
                         db: Session = Depends(get_db)):
    """Mark a pending code consumed after the app activated it
    locally. One atomic UPDATE … WHERE status='pending' (and
    unexpired, same device, same code): exactly one caller can
    ever succeed, so a code cannot be claimed by a second device.
    404 when there is no such pending row (already consumed,
    expired, or never registered) — the app treats that as fine,
    its local activation already stands."""
    formatted = format_code(normalise_code(payload.code))
    now = datetime.utcnow()
    updated = (
        db.query(CouncilPendingCode)
        .filter(CouncilPendingCode.device_id == payload.deviceId,
                CouncilPendingCode.code == formatted,
                CouncilPendingCode.status == "pending",
                CouncilPendingCode.expires_at > now)
        .update({"status": "consumed"}, synchronize_session=False)
    )
    db.commit()
    if updated == 0:
        raise HTTPException(
            status_code=404, detail="no pending council code found")
    return {"ok": True, "consumed": True}


@router.post("/sessions", status_code=201)
def create_session(payload: CouncilSessionCreate, db: Session = Depends(get_db)):
    settings_in = payload.settings
    max_rounds = settings_in.maxRounds if settings_in else 5
    token_budget = settings_in.tokenBudget if settings_in else 60000
    settings_json = json.dumps(
        settings_in.model_dump() if settings_in else {}, ensure_ascii=False)
    agent_ids = payload.agentIds or []
    # Full agent specs (id + name + role + user-editable systemPrompt)
    # take precedence: they are what makes the app's prompts live.
    # agentIds is still stored/sent as well, so an older backend that
    # ignores the new `agents` field keeps working from the ids.
    stored_roster: list = (
        [a.model_dump() for a in payload.agents]
        if payload.agents else agent_ids)
    session = CouncilSession(
        title=payload.title or "",
        status="running",
        current_round=0,
        max_rounds=max_rounds,
        token_budget=token_budget,
        agent_ids_json=json.dumps(stored_roster),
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
    content = payload.content
    img = (payload.imageDataUrl or "").strip()
    if img.startswith("data:image/") and ";base64," in img:
        content = f"{content}\n[تصویر پیوست: {img}]"
    msg = CouncilMessage(session_id=session.id, agent_id=None,
                         agent_name="کاربر", role="user",
                         content=content, round=session.current_round,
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
