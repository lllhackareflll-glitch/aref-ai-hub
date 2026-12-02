"""AREF AI COUNCIL — hosted multi-agent council (server-side orchestration).

Tables live in the same database as the rest of the app (SQLite by
default, PostgreSQL when DATABASE_URL is set). No API key is ever stored
here; keys are read from the process environment at call time only.
"""
import datetime as dt
import uuid

from sqlalchemy import Boolean, Column, DateTime, ForeignKey, Integer, String, Text

from ..database import Base


def _uuid():
    return str(uuid.uuid4())


def _now():
    return dt.datetime.utcnow()


class CouncilSession(Base):
    __tablename__ = "council_sessions"
    id = Column(String(36), primary_key=True, default=_uuid)
    title = Column(String(500), nullable=False, default="")
    status = Column(
        String(20), nullable=False, default="running"
    )  # running | done | failed | cancelled | interrupted
    current_round = Column(Integer, nullable=False, default=0)
    max_rounds = Column(Integer, nullable=False, default=5)
    token_budget = Column(Integer, nullable=False, default=60000)
    tokens_used = Column(Integer, nullable=False, default=0)
    budget_warned = Column(Boolean, nullable=False, default=False)
    agent_ids_json = Column(Text, nullable=False, default="[]")
    settings_json = Column(Text, nullable=False, default="{}")
    summary_json = Column(Text, nullable=True)
    error = Column(Text, nullable=True)
    is_archived = Column(Boolean, nullable=False, default=False)
    created_at = Column(DateTime, default=_now, nullable=False)
    updated_at = Column(DateTime, default=_now, nullable=False)
    completed_at = Column(DateTime, nullable=True)


class CouncilMessage(Base):
    __tablename__ = "council_messages"
    id = Column(String(36), primary_key=True, default=_uuid)
    session_id = Column(String(36), ForeignKey("council_sessions.id"), nullable=False)
    agent_id = Column(String(100), nullable=True)  # None for user/system
    agent_name = Column(String(200), nullable=False, default="")
    role = Column(String(50), nullable=False, default="agent")
    content = Column(Text, nullable=False, default="")
    round = Column(Integer, nullable=False, default=0)
    type = Column(String(20), nullable=False, default="agent")
    # user | agent | system | vote | final
    tokens_used = Column(Integer, nullable=False, default=0)
    idempotency_key = Column(String(200), nullable=True)
    created_at = Column(DateTime, default=_now, nullable=False)


class CouncilVote(Base):
    __tablename__ = "council_votes"
    id = Column(String(36), primary_key=True, default=_uuid)
    session_id = Column(String(36), ForeignKey("council_sessions.id"), nullable=False)
    agent_id = Column(String(100), nullable=False)
    agent_name = Column(String(200), nullable=False, default="")
    choice = Column(String(200), nullable=False)  # agent id/name voted for
    reason = Column(Text, nullable=False, default="")
    created_at = Column(DateTime, default=_now, nullable=False)


class CouncilMemory(Base):
    """Persistent memory. agent_id NULL = shared council memory;
    otherwise per-agent memory. Keyed by (session_id, agent_id, key)."""

    __tablename__ = "council_memory"
    id = Column(String(36), primary_key=True, default=_uuid)
    session_id = Column(String(36), ForeignKey("council_sessions.id"), nullable=False)
    agent_id = Column(String(100), nullable=True)
    key = Column(String(200), nullable=False)
    value = Column(Text, nullable=False, default="")
    updated_at = Column(DateTime, default=_now, nullable=False)


class CouncilUsage(Base):
    """Durable per-provider, per-day counters (rate limiting + health)."""

    __tablename__ = "council_usage"
    id = Column(String(36), primary_key=True, default=_uuid)
    provider = Column(String(50), nullable=False)
    day = Column(String(10), nullable=False)  # YYYY-MM-DD (UTC)
    requests = Column(Integer, nullable=False, default=0)
    tokens_in = Column(Integer, nullable=False, default=0)
    tokens_out = Column(Integer, nullable=False, default=0)
    errors_429 = Column(Integer, nullable=False, default=0)
    errors_402 = Column(Integer, nullable=False, default=0)
    errors_auth = Column(Integer, nullable=False, default=0)
