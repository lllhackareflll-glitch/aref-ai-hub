"""Conference rooms: one brief, several member accounts, one executor.

The room records the shared brief, each member's conclusion and the
executor choice. Members analyse the brief in their own workspaces;
the app never pretends providers talk to each other directly.
"""
import json

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ..database import get_db
from ..models import AgentAccount, ConferenceNote, ConferenceRoom
from ..schemas import (
    ConclusionCreate,
    ConferenceCreate,
    ConferenceOut,
    ExecutorPick,
    RolesPick,
)

router = APIRouter(prefix="/conferences", tags=["conferences"])


def _out(room: ConferenceRoom) -> ConferenceOut:
    return ConferenceOut(
        id=room.id,
        title=room.title,
        brief=room.brief,
        member_account_ids=json.loads(room.member_ids_json or "[]"),
        executor_account_id=room.executor_account_id,
        supervisor_account_id=room.supervisor_account_id,
        chief_account_id=room.chief_account_id,
        status=room.status,
        stage=room.stage,
    )


@router.post("", response_model=ConferenceOut, status_code=201)
def create_conference(payload: ConferenceCreate, db: Session = Depends(get_db)):
    for account_id in payload.member_account_ids:
        if db.query(AgentAccount).filter(AgentAccount.id == account_id).first() is None:
            raise HTTPException(status_code=404, detail=f"account not found: {account_id}")
    room = ConferenceRoom(
        user_id="local",
        title=payload.title,
        brief=payload.brief,
        member_ids_json=json.dumps(payload.member_account_ids),
    )
    db.add(room)
    db.commit()
    db.refresh(room)
    return _out(room)


@router.get("", response_model=list[ConferenceOut])
def list_conferences(db: Session = Depends(get_db)):
    rooms = db.query(ConferenceRoom).all()
    return [_out(r) for r in rooms]


@router.get("/{room_id}", response_model=ConferenceOut)
def get_conference(room_id: str, db: Session = Depends(get_db)):
    room = db.query(ConferenceRoom).filter(ConferenceRoom.id == room_id).first()
    if room is None:
        raise HTTPException(status_code=404, detail="conference not found")
    return _out(room)


@router.post("/{room_id}/conclusions", status_code=201)
def add_conclusion(
    room_id: str, payload: ConclusionCreate, db: Session = Depends(get_db)
):
    room = db.query(ConferenceRoom).filter(ConferenceRoom.id == room_id).first()
    if room is None:
        raise HTTPException(status_code=404, detail="conference not found")
    members = json.loads(room.member_ids_json or "[]")
    if payload.account_id not in members:
        raise HTTPException(status_code=400, detail="account is not a member")
    note = ConferenceNote(
        room_id=room.id, account_id=payload.account_id, conclusion=payload.conclusion
    )
    db.add(note)
    db.commit()
    return {"room_id": room.id, "account_id": payload.account_id}


@router.post("/{room_id}/executor", response_model=ConferenceOut)
def pick_executor(
    room_id: str, payload: ExecutorPick, db: Session = Depends(get_db)
):
    room = db.query(ConferenceRoom).filter(ConferenceRoom.id == room_id).first()
    if room is None:
        raise HTTPException(status_code=404, detail="conference not found")
    members = json.loads(room.member_ids_json or "[]")
    if payload.account_id not in members:
        raise HTTPException(status_code=400, detail="account is not a member")
    room.executor_account_id = payload.account_id
    room.status = "decided"
    db.commit()
    db.refresh(room)
    return _out(room)


@router.post("/{room_id}/roles", response_model=ConferenceOut)
def pick_roles(room_id: str, payload: RolesPick, db: Session = Depends(get_db)):
    room = db.query(ConferenceRoom).filter(ConferenceRoom.id == room_id).first()
    if room is None:
        raise HTTPException(status_code=404, detail="conference not found")
    members = json.loads(room.member_ids_json or "[]")
    for account_id in (
        payload.executor_account_id,
        payload.supervisor_account_id,
        payload.chief_account_id,
    ):
        if account_id is not None and account_id not in members:
            raise HTTPException(status_code=400, detail="account is not a member")
    room.executor_account_id = payload.executor_account_id
    room.supervisor_account_id = payload.supervisor_account_id
    room.chief_account_id = payload.chief_account_id
    room.stage = "running" if payload.executor_account_id else "voting"
    if payload.executor_account_id:
        room.status = "decided"
    db.commit()
    db.refresh(room)
    return _out(room)


@router.delete("/{room_id}", status_code=204)
def remove_conference(room_id: str, db: Session = Depends(get_db)):
    room = db.query(ConferenceRoom).filter(ConferenceRoom.id == room_id).first()
    if room is None:
        raise HTTPException(status_code=404, detail="conference not found")
    db.query(ConferenceNote).filter(ConferenceNote.room_id == room.id).delete()
    db.delete(room)
    db.commit()
    return None
