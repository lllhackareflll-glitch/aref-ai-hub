import json

from app.models import ConferenceNote, ConferenceRoom


def test_conference_room_defaults():
    room = ConferenceRoom(
        user_id="u1",
        title="ساخت فروشگاه",
        brief="یک فروشگاه اینترنتی ساده بساز",
        member_ids_json=json.dumps(["a1", "a2"]),
    )
    assert room.status == "open"
    assert room.executor_account_id is None
    assert json.loads(room.member_ids_json) == ["a1", "a2"]


def test_conference_note_links_room_and_member():
    note = ConferenceNote(
        room_id="r1", account_id="a2", conclusion="React + FastAPI بهتر است"
    )
    assert note.room_id == "r1"
    assert note.account_id == "a2"
    assert "React" in note.conclusion


def test_executor_pick_changes_status():
    room = ConferenceRoom(
        user_id="u1",
        title="t",
        brief="b",
        member_ids_json=json.dumps(["a1", "a2"]),
    )
    room.executor_account_id = "a2"
    room.status = "decided"
    assert room.executor_account_id == "a2"
    assert room.status == "decided"
