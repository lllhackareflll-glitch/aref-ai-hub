"""Persistent council memory: per-agent + shared, keyed by session+agent."""
import datetime as dt

from sqlalchemy.orm import Session

from .models import CouncilMemory


def remember(db: Session, session_id: str, agent_id: str | None,
             key: str, value: str) -> None:
    row = (
        db.query(CouncilMemory)
        .filter(CouncilMemory.session_id == session_id,
                CouncilMemory.agent_id == agent_id,
                CouncilMemory.key == key)
        .first()
    )
    if row is None:
        row = CouncilMemory(session_id=session_id, agent_id=agent_id, key=key)
        db.add(row)
    row.value = value
    row.updated_at = dt.datetime.utcnow()
    db.commit()


def recall(db: Session, session_id: str, agent_id: str | None = None) -> dict:
    """All memory for one agent (or shared memory when agent_id is None)."""
    rows = (
        db.query(CouncilMemory)
        .filter(CouncilMemory.session_id == session_id,
                CouncilMemory.agent_id == agent_id)
        .all()
    )
    return {r.key: r.value for r in rows}


def recall_all(db: Session, session_id: str) -> dict:
    """{agent_id or 'shared': {key: value}} for the whole session."""
    rows = db.query(CouncilMemory).filter(
        CouncilMemory.session_id == session_id).all()
    out: dict = {}
    for r in rows:
        out.setdefault(r.agent_id or "shared", {})[r.key] = r.value
    return out
