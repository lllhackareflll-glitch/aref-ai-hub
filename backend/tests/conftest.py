"""Shared fixtures for council tests: an isolated temp SQLite DB."""
import pytest
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from app.database import Base
import app.council.models  # noqa: F401  (registers council tables)


@pytest.fixture()
def test_engine(tmp_path):
    path = tmp_path / "council_test.db"
    engine = create_engine(
        f"sqlite:///{path}", connect_args={"check_same_thread": False})
    Base.metadata.create_all(bind=engine)
    yield engine
    engine.dispose()


@pytest.fixture()
def session_factory(test_engine):
    return sessionmaker(bind=test_engine, autocommit=False, autoflush=False)


@pytest.fixture()
def db_session(session_factory):
    s = session_factory()
    yield s
    s.close()
