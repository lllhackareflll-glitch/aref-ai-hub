"""Database entities (see migrations/001_initial.sql for the DDL).

Every provider account is isolated by (user_id, provider, profile_key):
two accounts never share a browser profile, cookie jar or session row.
"""
import datetime as dt
import uuid

from sqlalchemy import Boolean, Column, DateTime, ForeignKey, Integer, String, Text
from sqlalchemy.dialects.postgresql import UUID as PG_UUID
from sqlalchemy.orm import relationship

from .database import Base


def _uuid():
    return str(uuid.uuid4())


class User(Base):
    __tablename__ = "users"
    id = Column(String(36), primary_key=True, default=_uuid)
    display_name = Column(String(200), nullable=False)
    email = Column(String(320), unique=True, nullable=False)
    password_hash = Column(String(500), nullable=False)  # PBKDF2, never plaintext
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    devices = relationship("Device", back_populates="user")
    accounts = relationship("AgentAccount", back_populates="user")


class Device(Base):
    __tablename__ = "devices"
    id = Column(String(36), primary_key=True, default=_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    name = Column(String(200), nullable=False)
    platform = Column(String(50), nullable=False)  # android | windows
    device_token_hash = Column(String(500), nullable=False)
    last_seen_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    user = relationship("User", back_populates="devices")


class Provider(Base):
    __tablename__ = "providers"

    def __init__(self, **kwargs):
        kwargs.setdefault("webview_supported", False)
        kwargs.setdefault("has_public_api", False)
        super().__init__(**kwargs)

    id = Column(String(36), primary_key=True, default=_uuid)
    slug = Column(String(50), unique=True, nullable=False)  # muse | grok | chatgpt | generic
    display_name = Column(String(200), nullable=False)
    website_url = Column(String(500), nullable=False)
    webview_supported = Column(Boolean, default=False, nullable=False)
    has_public_api = Column(Boolean, default=False, nullable=False)
    notes = Column(Text, default="", nullable=False)
    accounts = relationship("AgentAccount", back_populates="provider")


class AgentAccount(Base):
    __tablename__ = "agent_accounts"

    def __init__(self, **kwargs):
        # Python-side defaults: SQLAlchemy Column(default=...) only applies
        # at INSERT time, so an in-memory instance would otherwise read None.
        kwargs.setdefault("status", "needs_login")
        kwargs.setdefault("region", "US-TX")
        super().__init__(**kwargs)

    id = Column(String(36), primary_key=True, default=_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    provider_id = Column(String(36), ForeignKey("providers.id"), nullable=False)
    display_name = Column(String(200), nullable=False)
    profile_key = Column(String(100), unique=True, nullable=False)  # isolated browser profile id
    status = Column(String(50), default="needs_login", nullable=False)
    region = Column(String(20), default="US-TX", nullable=False)
    last_activity_at = Column(DateTime, nullable=True)
    session_expires_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    user = relationship("User", back_populates="accounts")
    provider = relationship("Provider", back_populates="accounts")
    sessions = relationship("EncryptedSession", back_populates="account")
    tasks = relationship("Task", back_populates="account")


class EncryptedSession(Base):
    __tablename__ = "encrypted_sessions"
    id = Column(String(36), primary_key=True, default=_uuid)
    account_id = Column(String(36), ForeignKey("agent_accounts.id"), nullable=False)
    ciphertext = Column(Text, nullable=False)  # Fernet-encrypted session payload
    expires_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    account = relationship("AgentAccount", back_populates="sessions")


class Conversation(Base):
    __tablename__ = "conversations"
    id = Column(String(36), primary_key=True, default=_uuid)
    account_id = Column(String(36), ForeignKey("agent_accounts.id"), nullable=False)
    provider_conversation_id = Column(String(200), nullable=True)
    title = Column(String(500), default="", nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    messages = relationship("Message", back_populates="conversation")


class Message(Base):
    __tablename__ = "messages"
    id = Column(String(36), primary_key=True, default=_uuid)
    conversation_id = Column(String(36), ForeignKey("conversations.id"), nullable=False)
    role = Column(String(20), nullable=False)  # user | assistant | system
    body = Column(Text, nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    conversation = relationship("Conversation", back_populates="messages")


class Task(Base):
    __tablename__ = "tasks"
    id = Column(String(36), primary_key=True, default=_uuid)
    account_id = Column(String(36), ForeignKey("agent_accounts.id"), nullable=False)
    title = Column(String(500), nullable=False)
    instruction = Column(Text, nullable=False)
    status = Column(String(50), default="queued", nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    account = relationship("AgentAccount", back_populates="tasks")
    runs = relationship("TaskRun", back_populates="task")


class TaskRun(Base):
    __tablename__ = "task_runs"
    id = Column(String(36), primary_key=True, default=_uuid)
    task_id = Column(String(36), ForeignKey("tasks.id"), nullable=False)
    status = Column(String(50), default="running", nullable=False)
    output_ref = Column(String(500), nullable=True)
    error = Column(Text, nullable=True)
    started_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    finished_at = Column(DateTime, nullable=True)
    task = relationship("Task", back_populates="runs")


class Attachment(Base):
    __tablename__ = "attachments"
    id = Column(String(36), primary_key=True, default=_uuid)
    task_id = Column(String(36), ForeignKey("tasks.id"), nullable=True)
    message_id = Column(String(36), ForeignKey("messages.id"), nullable=True)
    filename = Column(String(500), nullable=False)
    storage_path = Column(String(1000), nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)


class ConferenceRoom(Base):
    """A conference: several accounts analyse ONE brief; each writes a
    conclusion; one member is picked as the executor that runs the work.

    Members never talk to each other directly (no provider offers an
    API for that); the room is the record of the shared brief, the
    collected conclusions and the executor choice.
    """

    __tablename__ = "conference_rooms"

    def __init__(self, **kwargs):
        # Python-side defaults: SQLAlchemy Column(default=...) only applies
        # at INSERT time, so an in-memory instance would otherwise read None.
        kwargs.setdefault("status", "open")
        kwargs.setdefault("stage", "discussion")
        super().__init__(**kwargs)

    id = Column(String(36), primary_key=True, default=_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    title = Column(String(500), nullable=False)
    brief = Column(Text, nullable=False)
    member_ids_json = Column(Text, nullable=False, default="[]")
    executor_account_id = Column(
        String(36), ForeignKey("agent_accounts.id"), nullable=True
    )
    supervisor_account_id = Column(
        String(36), ForeignKey("agent_accounts.id"), nullable=True
    )
    chief_account_id = Column(
        String(36), ForeignKey("agent_accounts.id"), nullable=True
    )
    status = Column(String(50), default="open", nullable=False)
    stage = Column(String(50), default="discussion", nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    notes = relationship("ConferenceNote", back_populates="room")


class ConferenceNote(Base):
    """One member's conclusion inside a conference room."""

    __tablename__ = "conference_notes"
    id = Column(String(36), primary_key=True, default=_uuid)
    room_id = Column(String(36), ForeignKey("conference_rooms.id"), nullable=False)
    account_id = Column(String(36), ForeignKey("agent_accounts.id"), nullable=False)
    conclusion = Column(Text, nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
    room = relationship("ConferenceRoom", back_populates="notes")


class Workflow(Base):
    __tablename__ = "workflows"
    id = Column(String(36), primary_key=True, default=_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    name = Column(String(200), nullable=False)
    definition_json = Column(Text, nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)


class AuditLog(Base):
    __tablename__ = "audit_logs"
    id = Column(String(36), primary_key=True, default=_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=True)
    action = Column(String(200), nullable=False)
    detail = Column(Text, default="", nullable=False)
    created_at = Column(DateTime, default=dt.datetime.utcnow, nullable=False)
