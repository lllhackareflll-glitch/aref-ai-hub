"""Encrypted session vault.

A session payload (cookies / tokens captured by the local worker after a
manual login) is encrypted with Fernet before it touches the database.
The vault never logs payload contents and never writes them to disk
outside the encrypted column.
"""
import json

from ..security import decrypt_session, encrypt_session


def store_session_payload(payload: dict) -> str:
    raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    return encrypt_session(raw).decode("utf-8")


def load_session_payload(ciphertext: str) -> dict:
    raw = decrypt_session(ciphertext.encode("utf-8"))
    return json.loads(raw.decode("utf-8"))
