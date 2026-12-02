"""AREF AI COUNCIL — hosted multi-agent council (server-side orchestration).

See API_CONTRACT.md for the exact endpoint contract shared with the
Flutter client. The local conference router (routers/conferences.py)
is untouched; this is a separate, hosted council.
"""
from .orchestrator import recover_interrupted_sessions, run_session

__all__ = ["run_session", "recover_interrupted_sessions"]
