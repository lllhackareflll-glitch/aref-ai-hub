"""Orchestrator tests (mock provider chain only — see fake_chain.py)."""
import json

from app.council import orchestrator
from app.council.models import CouncilMessage, CouncilSession, CouncilVote
from tests.fake_chain import (
    FakeChain, big_token_handler, consensus_handler,
    default_handler, failing_member_handler, tie_handler,
)


def _make_session(db_session, session_factory, monkeypatch, chain,
                  message="بهترین راه برای افزایش فروش چیست؟",
                  max_rounds=5, token_budget=60000):
    monkeypatch.setattr(orchestrator, "SessionLocal", session_factory)
    monkeypatch.setattr(orchestrator, "build_chain", lambda: chain)
    s = CouncilSession(title="تست", status="running", max_rounds=max_rounds,
                       token_budget=token_budget,
                       agent_ids_json="[]", settings_json="{}")
    db_session.add(s)
    db_session.commit()
    db_session.add(CouncilMessage(session_id=s.id, agent_name="کاربر",
                                  role="user", content=message, round=0,
                                  type="user"))
    db_session.commit()
    return s.id


def _reload(session_factory, session_id):
    db = session_factory()
    try:
        s = db.query(CouncilSession).filter(CouncilSession.id == session_id).first()
        msgs = db.query(CouncilMessage).filter(
            CouncilMessage.session_id == session_id).all()
        votes = db.query(CouncilVote).filter(
            CouncilVote.session_id == session_id).all()
        summary = json.loads(s.summary_json) if s.summary_json else None
        return s, msgs, votes, summary
    finally:
        db.close()


def test_full_cycle(db_session, session_factory, monkeypatch):
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(), max_rounds=2)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert summary is not None
    for key in ("requestSummary", "research", "bestSolution", "reasons",
                "dissent", "risks", "confidence", "nextSteps"):
        assert key in summary, f"missing summary key {key}"
    assert "مخالف" in summary["dissent"]  # dissent preserved, not smoothed
    assert len(votes) == 6
    assert {v.choice for v in votes} == {"manager", "chair"}
    types = [m.type for m in msgs]
    assert "user" in types and "agent" in types and "vote" in types
    assert "final" in types
    assert s.tokens_used > 0


def test_consensus_early_stop(db_session, session_factory, monkeypatch):
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(consensus_handler), max_rounds=5)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    # No discussion round beyond 2 (only the supervisor review uses round 3).
    assert not [m for m in msgs if m.type == "agent" and m.round > 2
                and m.agent_id != "supervisor"]


def test_vote_tie_broken_by_chair(db_session, session_factory, monkeypatch):
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(tie_handler), max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    counts = {}
    for v in votes:
        counts[v.choice] = counts.get(v.choice, 0) + 1
    assert sorted(counts.values()) == [2, 2, 2]  # real 3-way tie
    tie_msgs = [m for m in msgs if "تساوی رأی" in (m.content or "")]
    assert len(tie_msgs) == 1
    assert "researcher" in tie_msgs[0].content  # chair voted researcher


def test_supervisor_extra_round(db_session, session_factory, monkeypatch):
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(), max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    sup = [m for m in msgs if m.agent_id == "supervisor"
           and "نقد ناظر" in (m.content or "")]
    assert len(sup) == 1  # exactly one supervisor review round
    assert s.status == "done"


def test_budget_warning_and_hard_stop(db_session, session_factory, monkeypatch):
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(big_token_handler), max_rounds=5,
                        token_budget=60000)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert s.tokens_used >= s.token_budget  # hard stop at 100%
    assert any("۸۰٪" in (m.content or "") for m in msgs)  # 80% warning
    assert "بودجه توکن" in (summary or {}).get("risks", "")
    assert summary is not None


def test_member_error_does_not_kill_session(db_session, session_factory,
                                            monkeypatch):
    chain = FakeChain(failing_member_handler("«پژوهشگر»"))
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert any("خطای عضو" in (m.content or "") for m in msgs)


def test_restart_recovery_and_resume(db_session, session_factory, monkeypatch):
    monkeypatch.setattr(orchestrator, "SessionLocal", session_factory)
    s = CouncilSession(title="گیرکرده", status="running", max_rounds=1,
                       token_budget=60000, agent_ids_json="[]",
                       settings_json="{}")
    db_session.add(s)
    db_session.commit()
    db_session.add(CouncilMessage(session_id=s.id, agent_name="کاربر",
                                  role="user", content="سلام", round=0,
                                  type="user"))
    db_session.commit()
    recovered = orchestrator.recover_interrupted_sessions(
        session_factory=session_factory)
    assert s.id in recovered
    s2, _, _, _ = _reload(session_factory, s.id)
    assert s2.status == "interrupted"
    # Resume finishes the session with the mock chain.
    monkeypatch.setattr(orchestrator, "build_chain", lambda: FakeChain())
    orchestrator.run_session(s.id)
    s3, _, _, summary = _reload(session_factory, s.id)
    assert s3.status == "done"
    assert summary is not None


def test_parse_vote_self_vote_rejected():
    from app.council.orchestrator import parse_vote, resolve_agents
    agents = resolve_agents(None)
    assert parse_vote("رأی: manager", agents) == "manager"
    assert parse_vote("رأی: مدیر کل", agents) == "manager"
    assert parse_vote("بدون رأی", agents) is None
    assert parse_vote("رأی: کسی که نیست", agents) is None


def test_resolve_agents_app_ids_map_to_roles():
    """The app sends `council-agent-<role>` ids: they must resolve to
    their real roles (before this fix every member resolved to
    specialist, so there was no chair, no supervisor and no manager)."""
    from app.council.orchestrator import resolve_agents
    agents = resolve_agents(["council-agent-manager", "council-agent-chief",
                             "council-agent-supervisor", "council-agent-researcher",
                             "council-agent-analyst", "council-agent-specialist"])
    assert [a["role"] for a in agents] == ["manager", "chair", "supervisor",
                                           "researcher", "analyst", "specialist"]
    # Bare ids still work, and unknown ids stay specialist as before.
    agents = resolve_agents(["manager", "chair", "something-else"])
    assert [a["role"] for a in agents] == ["manager", "chair", "specialist"]
    assert agents[2]["name"] == "something-else"


def test_resolve_agents_custom_spec_prompt():
    """A full agent spec carries the app's user-editable systemPrompt;
    an over-long prompt is truncated, an empty one falls back."""
    from app.council.orchestrator import AGENT_MAX_PROMPT_CHARS, resolve_agents
    agents = resolve_agents([{
        "id": "council-agent-chief", "name": "رئیس شورا", "role": "chief",
        "systemPrompt": "پرامپت سفارشی رئیس",
    }, {
        "id": "custom-1", "name": "عضو تازه", "role": "wizard",
        "systemPrompt": "x" * 5000,
    }, {
        "id": "custom-2", "name": "بدون پرامپت", "role": "researcher",
        "systemPrompt": "",
    }])
    assert agents[0]["role"] == "chair"  # app role `chief` = backend `chair`
    assert agents[0]["system_prompt"] == "پرامپت سفارشی رئیس"
    assert agents[1]["role"] == "specialist"  # unknown role
    assert len(agents[1]["system_prompt"]) == AGENT_MAX_PROMPT_CHARS
    assert "system_prompt" not in agents[2]  # empty -> default ROLE_PROMPT


def test_agent_messages_custom_prompt_and_common_rules():
    """Custom prompt replaces the default role prompt, but the shared
    no-fake-consensus rule is appended exactly once either way."""
    from app.council.orchestrator import _Runner
    runner = _Runner("unused")
    custom = {"id": "council-agent-manager", "name": "مدیر کل",
              "role": "manager", "system_prompt": "پرامپت سفارشی مدیر"}
    msgs = runner._agent_messages(custom, "متن", "دستور", 1)
    system = msgs[0]["content"]
    assert "پرامپت سفارشی مدیر" in system
    assert "توافق مصنوعی ممنوع است" in system
    assert system.count("توافق مصنوعی ممنوع است") == 1
    default = {"id": "manager", "name": "مدیر کل", "role": "manager"}
    system2 = runner._agent_messages(default, "متن", "دستور", 1)[0]["content"]
    assert "معیار تصمیم" in system2  # new manager ROLE_PROMPT
    assert system2.count("توافق مصنوعی ممنوع است") == 1


def test_role_prompts_state_boundaries_and_format():
    """H1: every role prompt states its boundary and a fixed format,
    and stays short (it is sent on every agent call)."""
    from app.council.orchestrator import ROLE_PROMPT, _COMMON_RULES
    assert set(ROLE_PROMPT) == {"manager", "chair", "supervisor",
                                "researcher", "analyst", "specialist"}
    assert "توافق مصنوعی ممنوع است" in _COMMON_RULES
    assert "تصمیم نهایی" in ROLE_PROMPT["manager"]
    assert "تساوی رأی" in ROLE_PROMPT["chair"]
    assert "قضاوت می‌کنی" in ROLE_PROMPT["supervisor"]
    assert "تصمیم نمی‌گیری" in ROLE_PROMPT["researcher"]
    assert "تصمیم نمی‌گیری" in ROLE_PROMPT["analyst"]
    assert "تخصصت" in ROLE_PROMPT["specialist"]
    for role, text in ROLE_PROMPT.items():
        assert "قالب" in text, f"{role} prompt has no output format"
        assert len(text) < 600, f"{role} prompt too long: {len(text)} chars"


def test_summary_call_uses_higher_token_cap(db_session, session_factory,
                                            monkeypatch):
    """H3: the 8-section summary gets SUMMARY_MAX_TOKENS; regular
    turns keep the 1500 cap."""
    from app.council.orchestrator import SUMMARY_MAX_TOKENS
    chain = FakeChain()
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, _, _, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert SUMMARY_MAX_TOKENS == 2500
    assert SUMMARY_MAX_TOKENS in chain.max_tokens_seen
    assert 1500 in chain.max_tokens_seen
    assert chain.max_tokens_seen.count(SUMMARY_MAX_TOKENS) == 1
