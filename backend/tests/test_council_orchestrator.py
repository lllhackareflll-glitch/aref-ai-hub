"""Orchestrator tests (mock provider chain only — see fake_chain.py)."""
import json

from app.council import orchestrator
from app.council.models import CouncilMessage, CouncilSession, CouncilVote
from tests.fake_chain import (
    FakeChain, always_empty_review_handler, always_empty_vote_handler,
    always_garbage_vote_handler, big_token_handler,
    consensus_handler, default_handler, empty_first_review_handler,
    empty_first_vote_handler, empty_supervisor_handler,
    failing_member_handler, garbage_first_summary_handler,
    garbage_first_vote_handler, newlines_in_summary_handler,
    prose_summary_handler, realistic_token_handler, small_token_handler,
    tally_3111_handler, tie_handler,
)


def _make_session(db_session, session_factory, monkeypatch, chain,
                  message="بهترین راه برای افزایش فروش چیست؟",
                  max_rounds=5, token_budget=60000, agent_ids=None):
    monkeypatch.setattr(orchestrator, "SessionLocal", session_factory)
    monkeypatch.setattr(orchestrator, "build_chain", lambda: chain)
    s = CouncilSession(title="تست", status="running", max_rounds=max_rounds,
                       token_budget=token_budget,
                       agent_ids_json=(json.dumps(agent_ids, ensure_ascii=False)
                                       if agent_ids is not None else "[]"),
                       settings_json="{}")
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
    # App ids are council-agent-<role>: a bare-role vote still counts.
    app_agents = resolve_agents(["council-agent-manager",
                                 "council-agent-chief"])
    assert parse_vote("رأی: manager", app_agents) == "council-agent-manager"
    assert parse_vote("رأی: chair", app_agents) == "council-agent-chief"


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


# ---------------------------------------------------------------------------
# Round-5 fix 2 (live session 2967201d, 2026-12-04): supervisor "نمی‌دانم.",
# manager voting as a duplicate opinion, summary falling back with an
# empty risks field, and the voting phase burning ~12,000 tokens.
# ---------------------------------------------------------------------------

def test_supervisor_prompt_has_round1_job_and_no_bare_nemidanam():
    """Fix 1: the old shared rule ended with "بنویس نمی‌دانی", and in
    parallel round 1 the supervisor has nothing to judge yet — so it
    literally answered "نمی‌دانم.". The supervisor prompt now gives it
    a round-1 job (criteria + risks to watch), and the shared rule
    forbids a bare "نمی‌دانم" answer."""
    from app.council.orchestrator import ROLE_PROMPT, _COMMON_RULES
    assert "معیار" in ROLE_PROMPT["supervisor"]
    assert "قضاوت می‌کنی" in ROLE_PROMPT["supervisor"]
    assert "نمی‌دانم" not in ROLE_PROMPT["supervisor"]
    assert "بنویس نمی‌دانی" not in _COMMON_RULES
    assert "هرگز فقط «نمی‌دانم» ننویس" in _COMMON_RULES
    assert "توافق مصنوعی ممنوع است" in _COMMON_RULES


def test_prompt_total_chars_reduced():
    """Fix 4: backend prompts are shorter than before the fix. Pre-fix
    total (measured 2026-12-04, before editing): ROLE_PROMPT 1302 +
    _COMMON_RULES 185 = 1487 chars. The big token win is structural
    (compact voting context, see test_voting_uses_compact_context),
    not this trim — the trim is recorded here so it cannot regress."""
    from app.council.orchestrator import ROLE_PROMPT, _COMMON_RULES
    pre_fix_total = 1487
    total = (sum(len(t) for t in ROLE_PROMPT.values())
             + len(_COMMON_RULES))
    assert total < pre_fix_total, (
        f"prompt total {total} not below pre-fix {pre_fix_total}")


def test_manager_speaks_once_per_round(db_session, session_factory,
                                       monkeypatch):
    """Fix 2: in the live 1-round session the manager produced two
    nearly identical agent turns — the second was its vote turn, which
    ignored the vote format and was stored as a regular agent message.
    Vote turns are now stored as type "vote" only when parsed, so the
    manager has exactly one agent-type message per round (plus the
    final summary message)."""
    chain = FakeChain()
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    manager_agent = [m for m in msgs if m.agent_id == "manager"
                     and m.type == "agent"]
    assert len(manager_agent) == 1, (
        f"manager agent turns: {len(manager_agent)}")
    manager_votes = [m for m in msgs if m.agent_id == "manager"
                     and m.type == "vote"]
    assert len(manager_votes) == 1
    assert "رأی:" in (manager_votes[0].content or "")
    assert len(votes) == 6
    assert not any((m.content or "").strip() == "" for m in msgs)


def test_vote_retry_records_vote_without_duplicate_message(
        db_session, session_factory, monkeypatch):
    """Fix 2: a vote turn that ignores the format gets ONE retry with a
    stricter instruction; the retry is stored as the vote, and no
    duplicate-looking agent message is left in the thread."""
    chain = FakeChain(garbage_first_vote_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert len(votes) == 6  # all six recorded after the retry
    agent_turns = [m for m in msgs if m.type == "agent"]
    # Round 1 (6) + supervisor review (1) only — no vote turn stored
    # as an agent message.
    assert len(agent_turns) == 7, f"agent turns: {len(agent_turns)}"
    vote_msgs = [m for m in msgs if m.type == "vote"]
    assert len(vote_msgs) == 6
    assert not any("رأی نداد" in (m.content or "") for m in msgs)


def test_unparsable_vote_becomes_abstain_note_not_message(
        db_session, session_factory, monkeypatch):
    """Fix 2: when even the retry is unparsable, the agent abstains:
    a system note is recorded and NO agent message is stored for the
    failed vote turn."""
    chain = FakeChain(always_garbage_vote_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert len(votes) == 0
    assert not [m for m in msgs if m.type == "vote"]
    abstains = [m for m in msgs if "رأی نداد" in (m.content or "")]
    assert len(abstains) == 6
    agent_turns = [m for m in msgs if m.type == "agent"]
    assert len(agent_turns) == 7  # round 1 (6) + supervisor review (1)
    assert summary is not None  # the session still completes


def test_empty_turn_stores_no_message(db_session, session_factory,
                                      monkeypatch):
    """Fix 1: an empty reply is a failure, never stored as an empty
    thread message (live session: the supervisor's vote turn came back
    empty and was stored as a 0-char message)."""
    chain = FakeChain(empty_supervisor_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert not any((m.content or "").strip() == "" for m in msgs)
    assert any("خالی بود" in (m.content or "") for m in msgs)
    assert not [m for m in msgs if m.agent_id == "supervisor"
                and m.type == "agent" and m.round == 1]


def test_fallback_summary_never_empty(db_session, session_factory,
                                      monkeypatch):
    """Fix 3: the live fallback had risks == "" and bestSolution == just
    an agent name. Risks, bestSolution, reasons and nextSteps are all
    extracted from the recorded discussion (or given an honest default
    sentence) — no section is ever empty."""
    monkeypatch.setattr(orchestrator, "SessionLocal", session_factory)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(), max_rounds=1)
    db = session_factory()
    try:
        db.add(CouncilMessage(
            session_id=sid, agent_id="specialist", agent_name="عضو متخصص",
            role="specialist", round=1, type="agent",
            content="نکته تخصصی: ثبت طرح صنعتی ضروری است. ریسک اصلی هزینه "
                    "حمل‌ونقل است. قدم بعدی عملی: ثبت طرح صنعتی."))
        db.add(CouncilMessage(
            session_id=sid, agent_id="researcher", agent_name="پژوهشگر",
            role="researcher", round=1, type="agent",
            content="مخالفم: گزینه الف ریسک زمانی دارد."))
        db.add(CouncilMessage(
            session_id=sid, agent_id="manager", agent_name="مدیر کل",
            role="manager", round=1, type="agent",
            content="معیار تصمیم: هزینه و سرعت."))
        db.commit()
        votes = [CouncilVote(session_id=sid, agent_id="chair",
                             agent_name="رئیس شورا", choice="specialist",
                             reason="تخصصی‌ترین است.")]
        summary = orchestrator._fallback_summary(db, sid, votes)
    finally:
        db.close()
    for key in orchestrator.SUMMARY_KEYS:
        assert key in summary, f"missing {key}"
        assert (summary[key] or "").strip() != "", f"empty {key}"
    assert "نکته تخصصی" in summary["bestSolution"]
    assert "specialist" not in summary["bestSolution"] or \
        len(summary["bestSolution"]) > len("specialist")
    assert "رئیس شورا" in summary["reasons"]
    assert "مخالف" in summary["dissent"]
    assert "ریسک" in summary["risks"] or "هزینه" in summary["risks"]
    assert "قدم بعدی" in summary["nextSteps"]
    # Degenerate case: a session with no votes and no discussion at
    # all — still no empty section.
    sid2 = _make_session(db_session, session_factory, monkeypatch,
                         FakeChain(), max_rounds=1)
    db = session_factory()
    try:
        empty = orchestrator._fallback_summary(db, sid2, [])
    finally:
        db.close()
    assert (empty["risks"] or "").strip() != ""
    assert (empty["bestSolution"] or "").strip() != ""
    assert empty["reasons"] == "رأی ثبت نشد."
    assert empty["confidence"] == "پایین"


def test_summary_reserve_guarantees_model_summary(
        db_session, session_factory, monkeypatch):
    """Fix 3+5: with a tight budget, agent turns stop at
    budget - SUMMARY_RESERVE_TOKENS instead of burning the budget the
    summary needs. The summary then still gets a real model call (not
    the fallback) while total usage stays within budget."""
    from app.council.orchestrator import SUMMARY_RESERVE_TOKENS
    assert SUMMARY_RESERVE_TOKENS == 3000  # SUMMARY_MAX_TOKENS + 500
    chain = FakeChain(small_token_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1, token_budget=10000)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    # The summary came from the model, not the fallback.
    assert summary["research"] == "یافته‌های پژوهش"
    assert s.tokens_used <= s.token_budget
    # Voting was cut short by the reserve (only the manager's vote fit),
    # but the session still completed with a model summary.
    assert len(votes) >= 1


def test_voting_uses_compact_context(db_session, session_factory,
                                     monkeypatch):
    """Fix 4: vote calls carry one-line stances (~1,200 chars), not the
    full ~6,300-char transcript. Measured on the prompt the chain
    receives: every vote call's user message is far shorter than the
    full discussion context."""
    prompts = []

    def recording_handler(prompt, call_index):
        prompts.append(prompt)
        return default_handler(prompt, call_index)

    chain = FakeChain(recording_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, _, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert len(votes) == 6
    vote_prompts = [p for p in prompts if "رأی بده" in p]
    assert len(vote_prompts) == 6
    for p in vote_prompts:
        # Compact positions: user request + 6 one-line stances. The
        # full transcript is NOT in the prompt: its lines carry the
        # "[نام - دور N]:" label, which never appears here.
        assert "دور 1]:" not in p
        assert "درخواست کاربر" in p
        assert len(p) < 2500, f"vote prompt too long: {len(p)} chars"


def test_empty_vote_retried_once_then_votes(
        db_session, session_factory, monkeypatch):
    """Fix 3 (defect A): live session e820d876 had 4 of 6 first vote
    attempts come back empty, and the old code skipped the retry
    entirely for empty turns (`msg is None` meant `continue` with no
    vote and no abstain note). An empty first vote now flows into the
    same one retry as an unparsable vote, and all six votes land."""
    chain = FakeChain(empty_first_vote_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert len(votes) == 6
    assert len([m for m in msgs if m.type == "vote"]) == 6
    assert not any("رأی نداد" in (m.content or "") for m in msgs)
    assert not any((m.content or "").strip() == "" for m in msgs)
    # 6 round-1 turns + 12 vote attempts (6 first + 6 retry) +
    # 1 review + 1 summary.
    assert chain.calls == 20, f"chain calls: {chain.calls}"


def test_always_empty_vote_abstains_after_one_retry(
        db_session, session_factory, monkeypatch):
    """Fix 3 (defect A): when even the retry comes back empty, the
    agent abstains after exactly ONE retry — a system note is
    recorded, no vote, no empty agent message, and the session still
    completes with a model summary."""
    chain = FakeChain(always_empty_vote_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert len(votes) == 0
    assert not [m for m in msgs if m.type == "vote"]
    abstains = [m for m in msgs if "رأی نداد" in (m.content or "")]
    assert len(abstains) == 6
    empty_notes = [m for m in msgs if "خالی بود" in (m.content or "")]
    assert len(empty_notes) == 12  # first attempt + retry, per agent
    assert not any((m.content or "").strip() == "" for m in msgs)
    assert summary["research"] == "یافته‌های پژوهش"  # model summary
    assert chain.calls == 20, f"chain calls: {chain.calls}"


def test_budget_refused_vote_stays_silent(
        db_session, session_factory, monkeypatch):
    """Fix 3: a vote the budget refuses is NOT retried and gets NO
    abstain note — the 80% warning already explains it, and 'رأی نداد'
    would wrongly imply the agent was asked and failed. The tight
    budget here lets round 1 + the reserve cut voting short, while
    the model summary still runs."""
    chain = FakeChain(small_token_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1, token_budget=10000)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert summary["research"] == "یافته‌های پژوهش"
    # Voting was cut by the reserve (only the manager's vote fit in
    # the existing reserve test); refused votes stay silent.
    refused = 6 - len(votes)
    assert refused >= 1
    assert not any("رأی نداد" in (m.content or "") for m in msgs), (
        "budget-refused votes must not produce abstain notes")


def test_review_empty_retried_once(db_session, session_factory,
                                   monkeypatch):
    """Fix 3: live session e820d876's supervisor review came back
    empty and was dropped with only a system note. An empty review
    now gets one retry, and the review lands in the thread."""
    chain = FakeChain(empty_first_review_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    reviews = [m for m in msgs if m.agent_id == "supervisor"
               and m.type == "agent" and m.round > 1]
    assert len(reviews) == 1
    assert "نقد ناظر" in (reviews[0].content or "")
    assert len(votes) == 6
    assert chain.calls == 15, f"chain calls: {chain.calls}"


def test_review_always_empty_skipped_cleanly(
        db_session, session_factory, monkeypatch):
    """Fix 3: when even the review retry comes back empty, the review
    is skipped cleanly — two 'خالی بود' notes (first + retry), no
    empty agent message, and the session still completes with a model
    summary."""
    chain = FakeChain(always_empty_review_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert not [m for m in msgs if m.agent_id == "supervisor"
                and m.type == "agent" and m.round > 1]
    empty_notes = [m for m in msgs
                   if "پاسخ ناظر ارشد خالی بود" in (m.content or "")]
    assert len(empty_notes) == 2
    assert not any((m.content or "").strip() == "" for m in msgs)
    assert summary["research"] == "یافته‌های پژوهش"
    assert len(votes) == 6
    assert chain.calls == 15, f"chain calls: {chain.calls}"


def test_summary_unparsable_json_retried_once(
        db_session, session_factory, monkeypatch):
    """Fix 3 (defect B): live session e820d876's summary call ran and
    its tokens were spent, yet the session fell back to the
    auto-summary because the JSON never parsed — with no retry and no
    record. An unparsable model summary now gets one retry with a
    stricter instruction, and the model summary lands."""
    chain = FakeChain(garbage_first_summary_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert summary["research"] == "یافته‌های پژوهش"
    assert summary["research"] != ("جمع‌بندی خودکار از متن جلسه "
                                   "(مدل در دسترس نبود).")
    assert len(votes) == 6
    # 6 round-1 + 6 votes + 1 review + 2 summary attempts.
    assert chain.calls == 15, f"chain calls: {chain.calls}"


def test_summary_lenient_parse_accepts_newlines_in_strings(
        db_session, session_factory, monkeypatch):
    """Fix 3 (defect B): the most common model JSON malformation is
    literal newlines inside string values — rejected by strict
    json.loads, accepted by the lenient parse. The first attempt
    parses, so no retry is spent."""
    chain = FakeChain(newlines_in_summary_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert "خط اول" in summary["research"]
    assert "خط دوم" in summary["research"]
    assert len(votes) == 6
    # 6 round-1 + 6 votes + 1 review + 1 summary (no retry needed).
    assert chain.calls == 14, f"chain calls: {chain.calls}"


def test_realistic_token_profile_model_summary_runs(
        db_session, session_factory, monkeypatch):
    """Fix 3 (defect B): reproduces live session e820d876's token
    profile — 1 round, budget 15000, long Persian turns, ~3
    chars/token. The model summary must run (not the fallback) and
    the session must complete, even though the tight budget cuts
    some late votes via the reserve."""
    chain = FakeChain(realistic_token_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1, token_budget=15000)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert summary is not None
    assert summary["research"] != ("جمع‌بندی خودکار از متن جلسه "
                                   "(مدل در دسترس نبود)."), (
        "model summary must run at budget 15000 with realistic sizes")
    assert "یافته‌های پژوهش" in summary["research"]
    assert len(votes) >= 1  # voting may be cut short by the reserve
    assert s.tokens_used >= 10000, (
        f"realistic profile must materialise, got {s.tokens_used}")


# ---------------------------------------------------------------------------
# Fix 4 — live session 798a834f (1 round, budget 20000, total 25054):
# the fallback named the wrong winner (votes[0]) and the model summary
# never ran in three consecutive live sessions.

def test_vote_winner_majority_and_tie():
    """Fix 4 (defect 1): _vote_winner is the single source of truth
    for who won — _voting and _fallback_summary must never disagree.
    Majority wins; on a tie the chair's vote decides; if the chair
    did not vote for a tied choice, the alphabetically first tied
    choice wins; no votes -> None."""
    agents = orchestrator.resolve_agents([])

    def v(agent_id, choice):
        return CouncilVote(session_id="s", agent_id=agent_id,
                           agent_name=agent_id, choice=choice, reason="x")

    # 3-1-1-1 (live session 798a834f's tally) -> specialist.
    votes = [v("manager", "analyst"), v("chair", "specialist"),
             v("supervisor", "researcher"), v("researcher", "specialist"),
             v("analyst", "specialist"), v("specialist", "manager")]
    assert orchestrator._vote_winner(votes, agents) == "specialist"
    # 1-1 tie, chair voted researcher -> researcher.
    assert orchestrator._vote_winner(
        [v("chair", "researcher"), v("manager", "specialist")],
        agents) == "researcher"
    # 2-2-1-1 tie at the top (specialist, analyst), chair voted for
    # manager (1 vote, not tied) -> alphabetically first tied choice.
    assert orchestrator._vote_winner(
        [v("chair", "manager"), v("manager", "specialist"),
         v("researcher", "specialist"), v("analyst", "analyst"),
         v("supervisor", "analyst"), v("specialist", "researcher")],
        agents) == "analyst"
    assert orchestrator._vote_winner([], agents) is None


def _seed_discussion(db, sid):
    """Six round-1 turns with distinct words per agent, so the
    fallback's bestSolution is identifiable by content."""
    for aid, name, role, text in [
        ("manager", "مدیر کل", "manager", "معیار تصمیم: هزینه و سرعت."),
        ("chair", "رئیس شورا", "chair", "موضوع: فروشگاه صنایع دستی."),
        ("supervisor", "ناظر ارشد", "supervisor", "معیارها: بازار هدف."),
        ("researcher", "پژوهشگر", "researcher",
         "گزینه‌ها: فروشگاه‌ساز آماده."),
        ("analyst", "تحلیلگر", "analyst",
         "تحلیل گزینه‌ها: جدول هزینه و زمان."),
        ("specialist", "عضو متخصص", "specialist",
         "نکته تخصصی: فروش مستقیم از اینستاگرام با پیش‌فروش."),
    ]:
        db.add(CouncilMessage(session_id=sid, agent_id=aid, agent_name=name,
                              role=role, round=1, type="agent", content=text))
    db.commit()


def test_fallback_summary_picks_vote_winner_not_first_vote(
        db_session, session_factory, monkeypatch):
    """Fix 4 (defect 1): live session 798a834f's votes said specialist
    won 3-1-1-1, but the fallback named the analyst — it used
    votes[0].choice (whoever voted first). The fallback must name
    the vote-count winner's own words."""
    monkeypatch.setattr(orchestrator, "SessionLocal", session_factory)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(), max_rounds=1)
    db = session_factory()
    try:
        _seed_discussion(db, sid)
        votes = [
            CouncilVote(session_id=sid, agent_id="manager",
                        agent_name="مدیر کل", choice="analyst",
                        reason="جدول خوبی دارد."),
            CouncilVote(session_id=sid, agent_id="chair",
                        agent_name="رئیس شورا", choice="specialist",
                        reason="عملی‌ترین است."),
            CouncilVote(session_id=sid, agent_id="supervisor",
                        agent_name="ناظر ارشد", choice="researcher",
                        reason="گزینه‌ها واضح‌اند."),
            CouncilVote(session_id=sid, agent_id="researcher",
                        agent_name="پژوهشگر", choice="specialist",
                        reason="پیش‌فروش ریسک را کم می‌کند."),
            CouncilVote(session_id=sid, agent_id="analyst",
                        agent_name="تحلیلگر", choice="specialist",
                        reason="فروش مستقیم بهتر است."),
            CouncilVote(session_id=sid, agent_id="specialist",
                        agent_name="عضو متخصص", choice="manager",
                        reason="معیارها کلی‌اند."),
        ]
        agents = orchestrator.resolve_agents([])
        summary = orchestrator._fallback_summary(db, sid, votes, agents)
    finally:
        db.close()
    assert "نکته تخصصی" in summary["bestSolution"], summary["bestSolution"]
    assert "تحلیل گزینه‌ها" not in summary["bestSolution"]


def test_fallback_summary_tie_goes_to_chair_choice(
        db_session, session_factory, monkeypatch):
    """Fix 4 (defect 1): 1-1 tie between specialist and researcher;
    the chair voted researcher, so the fallback names the
    researcher's words — the same rule _voting applies when it
    breaks a tie (live session e820d876's fallback ignored the
    tie-break and named votes[0])."""
    monkeypatch.setattr(orchestrator, "SessionLocal", session_factory)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        FakeChain(), max_rounds=1)
    db = session_factory()
    try:
        _seed_discussion(db, sid)
        votes = [
            CouncilVote(session_id=sid, agent_id="chair",
                        agent_name="رئیس شورا", choice="researcher",
                        reason="گزینه‌ها واضح‌اند."),
            CouncilVote(session_id=sid, agent_id="manager",
                        agent_name="مدیر کل", choice="specialist",
                        reason="عملی‌ترین است."),
        ]
        agents = orchestrator.resolve_agents([])
        summary = orchestrator._fallback_summary(db, sid, votes, agents)
    finally:
        db.close()
    assert "گزینه‌ها" in summary["bestSolution"], summary["bestSolution"]
    assert "نکته تخصصی" not in summary["bestSolution"]


def test_fallback_end_to_end_names_vote_winner(
        db_session, session_factory, monkeypatch):
    """Fix 4 (defect 1, end to end): a full run whose votes land
    3-1-1-1 and whose summary calls always return prose (so the
    session falls back) must still name the vote winner — the
    specialist — in the summary AND in the final thread message."""
    chain = FakeChain(tally_3111_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert len(votes) == 6
    tally = {}
    for v in votes:
        tally[v.choice] = tally.get(v.choice, 0) + 1
    assert tally == {"specialist": 3, "analyst": 1, "researcher": 1,
                     "manager": 1}, tally
    assert "نکته تخصصی" in summary["bestSolution"], summary["bestSolution"]
    assert "تحلیل گزینه‌ها" not in summary["bestSolution"]
    final = next(m for m in msgs if m.type == "final")
    assert "نکته تخصصی" in final.content


# The app's manager prompt (council_store.dart _managerPrompt,
# abridged to the conflicting instruction): it tells the manager to
# write the final summary as 8 numbered Persian sections — prose,
# not JSON. That is the exact shape that sank the model summary in
# all three live sessions.
_APP_MANAGER_PROMPT = (
    "تو «مدیر کل» شورای مشاوره هوش مصنوعی هستی. بالاترین مرجع "
    "جمع‌بندی در شورا تویی.\n\n"
    "جمع‌بندی نهایی را در دقیقاً ۸ بخش بنویس:\n"
    "۱) تصمیم نهایی\n۲) استدلال\n۳) گزینه‌های ردشده و چرا رد شدند\n"
    "۴) اختلاف‌نظرهای باقی‌مانده\n۵) ریسک‌ها\n۶) گام‌های اجرا\n"
    "۷) مجری، ناظر و رئیس جلسه\n"
    "۸) مواردی که هنوز به تصمیم کاربر نیاز دارند\n")


def test_summary_prose_format_overridden_to_json(
        db_session, session_factory, monkeypatch):
    """Fix 4 (defect 2, parse): the live failing shape — with the
    manager carrying the app's 8-section prose prompt, the model
    answered the summary in prose and _parse_summary_json found no
    JSON (sessions 798a834f, e820d876, 2967201d all fell back). The
    summary call now carries a system override that sets the role
    format aside and demands only the 8-key JSON, so the model
    summary lands. The handler returns prose unless the override
    marker is in the prompt."""
    chain = FakeChain(prose_summary_handler)
    specs = [
        {"id": "council-agent-manager", "name": "مدیر کل",
         "role": "manager", "systemPrompt": _APP_MANAGER_PROMPT},
        "chair", "supervisor", "researcher", "analyst", "specialist",
    ]
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1, agent_ids=specs)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert summary["research"] == "یافته‌های پژوهش"
    assert summary["research"] != ("جمع‌بندی خودکار از متن جلسه "
                                   "(مدل در دسترس نبود).")
    assert len(votes) == 6
    assert summary["bestSolution"] == "راه‌حل الف"


def test_summary_uses_compact_context_within_budget(
        db_session, session_factory, monkeypatch):
    """Fix 4 (defect 2, budget): live session 798a834f spent 25,054
    tokens on a 20,000 budget and fell back. Measured before the fix
    (realistic profile, budget 20000): review prompt 9,793 chars /
    3,411 tokens, summary prompt 10,830 chars / 4,438 tokens, total
    20,220. With compact review + summary contexts (stances + votes
    + review verdict) the same profile completes with a model summary
    inside the budget: review ~3,600 chars, summary ~4,800 chars,
    total ~15,200 — leaving room for a summary retry if the first
    JSON fails to parse."""
    prompts = []

    def recording_handler(prompt, call_index):
        prompts.append(prompt)
        return realistic_token_handler(prompt, call_index)

    chain = FakeChain(recording_handler)
    sid = _make_session(db_session, session_factory, monkeypatch,
                        chain, max_rounds=1, token_budget=20000)
    orchestrator.run_session(sid)
    s, msgs, votes, summary = _reload(session_factory, sid)
    assert s.status == "done"
    assert summary["research"] != ("جمع‌بندی خودکار از متن جلسه "
                                   "(مدل در دسترس نبود).")
    assert "یافته‌های پژوهش" in summary["research"]
    assert len(votes) == 6
    assert s.tokens_used <= s.token_budget, (
        f"tokens {s.tokens_used} over budget 20000")
    summary_prompts = [p for p in prompts if "فقط به‌صورت JSON" in p]
    assert len(summary_prompts) == 1  # no retry needed
    assert len(summary_prompts[0]) < 6000, (
        f"summary prompt {len(summary_prompts[0])} chars")
    assert "دور 1]:" not in summary_prompts[0]  # no full transcript
    assert "نقد ناظر ارشد" in summary_prompts[0]  # review verdict kept
    review_prompts = [p for p in prompts if "بازبینی کن" in p]
    assert len(review_prompts) == 1
    assert len(review_prompts[0]) < 5000, (
        f"review prompt {len(review_prompts[0])} chars")
    assert "دور 1]:" not in review_prompts[0]
