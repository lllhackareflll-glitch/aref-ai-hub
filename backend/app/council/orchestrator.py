"""Council orchestrator: the exact discussion cycle.

Cycle: validation -> round 1 (parallel, max 3 concurrent) -> rounds
2..maxRounds (sequential, early stop on consensus) -> voting
(parse `رأی: <نام>`, no self-votes, tie -> council chair) -> supervisor
(at most 1 extra round) -> 8-section manager summary -> done.

Rules:
- Default token budget 60,000; warning at 80%, hard stop at 100%.
- A SUMMARY_RESERVE_TOKENS budget is kept back for the manager
  summary: agent turns stop at budget - reserve, so the summary is
  never refused for lack of budget (the live session's summary fell
  back to an auto-generated one because the budget was exhausted).
- Voting uses one-line stances per agent, NOT the full transcript
  (the full transcript cost ~3,500 input tokens per vote call).
- A vote turn is stored only as type "vote" once parsed; an
  unparsable vote gets one retry, then an abstain system note — never
  a duplicate-looking agent message. An EMPTY vote turn gets the same
  one retry (live session e820d876: 4 of 6 first vote attempts came
  back empty and the old code skipped the retry entirely for them).
  A budget-refused turn is never retried (the retry would be refused
  again for free) and stays silent — no abstain note for a vote the
  budget never let happen.
- The supervisor review also gets one retry on an empty/error reply.
- Cancel: the run stops and the session ends cancelled with a cancel message.
- One member failing never kills the session (its error is recorded
  as a system message and the cycle continues).
- Artificial agreement is forbidden: dissent is preserved in the
  summary's `dissent` section, never smoothed away.
- Consensus is ONLY the literal phrase `اجماع: بله` in a round message.
- Agent roster: the app sends per-agent specs (id, name, role,
  systemPrompt) with POST /council/sessions; a spec's systemPrompt
  replaces the backend ROLE_PROMPT for that agent (truncated to 4000
  chars), and the shared rules in _COMMON_RULES are still appended.
  Plain ids also work: `council-agent-<role>` (the app's form) and
  bare `manager`/`chair`/… both resolve; `chief` means `chair`.
"""
import datetime as dt
import json
import re
import threading
from concurrent.futures import ThreadPoolExecutor

from sqlalchemy import update

from ..database import SessionLocal
from . import memory
from .models import CouncilMessage, CouncilSession, CouncilVote
from .providers import ProviderError, build_chain

# Roles (Persian names are what the Flutter client shows).
DEFAULT_AGENTS = [
    {"id": "manager", "name": "مدیر کل", "role": "manager"},
    {"id": "chair", "name": "رئیس شورا", "role": "chair"},
    {"id": "supervisor", "name": "ناظر ارشد", "role": "supervisor"},
    {"id": "researcher", "name": "پژوهشگر", "role": "researcher"},
    {"id": "analyst", "name": "تحلیلگر", "role": "analyst"},
    {"id": "specialist", "name": "عضو متخصص", "role": "specialist"},
]
AGENT_BY_ID = {a["id"]: a for a in DEFAULT_AGENTS}

ROLE_PROMPT = {
    # Short on purpose: this text is sent on EVERY agent call, so every
    # extra word costs input tokens in every round. Each prompt states
    # only its own job (strict boundary), a fixed short output format
    # (concise + structured) and completeness (a missing angle is a
    # defect; say WHAT is unknown instead of guessing). The shared
    # rules (Persian, concise, dissent stated plainly, no artificial
    # agreement) live once in _COMMON_RULES and are appended by
    # _agent_messages — never duplicated inside the role prompts.
    # The supervisor is the exception that proves the rule: in round 1
    # there is nothing to judge yet, so its job is to state the
    # evaluation criteria and the risks to watch for (it used to answer
    # "نمی‌دانم." — literally obeying the old shared rule).
    "manager": "تو «مدیر کل» هستی. در بحث فقط معیار تصمیم را مشخص کن؛ وارد جزئیات تخصصی نشو. تصمیم نهایی و جمع‌بندی در پایان با توست.\nقالب: «معیار تصمیم: … / نظر: …».",
    "chair": "تو «رئیس شورا» هستی. موضوع را روشن کن و تمرکز بحث را نگه دار. راه‌حل نهایی را تو تعیین نمی‌کنی؛ فقط هنگام تساوی رأی، رأی تعیین‌کننده می‌دهی.\nقالب: «موضوع: … / نظر من: … / سؤال باز: …». اگر موضوع مبهم است، سؤال بپرس نه حدس.",
    "supervisor": "تو «ناظر ارشد» هستی. در دور بحث چیزی برای قضاوت نیست: معیارهای ارزیابی و ریسک‌های قابل‌بررسی را بنویس. در دور نقد کیفیت استدلال و نتیجه را قضاوت می‌کنی؛ راه‌حل تازه پیشنهاد نده.\nقالب: «معیارها: … / بزرگ‌ترین ریسک: …»؛ در نقد: «حکم: تأیید / اصلاح / رد — دلیل: …».",
    "researcher": "تو «پژوهشگر» هستی. فقط گزینه‌ها و شواهد را گرد کن؛ تصمیم نمی‌گیری و مقایسه نهایی نمی‌کنی.\nقالب: «گزینه‌ها: … / مزایا و معایب: … / چه چیزی معلوم نیست: …». دست‌کم دو گزینه بده؛ واقعیت را از حدس جدا کن.",
    "analyst": "تو «تحلیلگر» هستی. فقط گزینه‌ها را با هزینه، زمان و ریسک مقایسه کن؛ تصمیم نمی‌گیری.\nقالب جدول: گزینه | هزینه | زمان | ریسک اصلی | نتیجه موردانتظار. برنده را با دلیل بگو؛ عدد دقیق نداری بازه بده و بدترین سناریو را بنویس.",
    "specialist": "تو «عضو متخصص» هستی. فقط از زاویه تخصصت نظر بده؛ خارج از تخصصت نظر قطعی نده.\nقالب: «نکته تخصصی: … / دام رایج: … / قدم بعدی عملی: …». نکته‌ای را که بقیه ندیده‌اند مشخص کن.",
}

# Shared rules for every agent call (appended once in _agent_messages).
# Never write a bare "نمی‌دانم": if something is unknown, say precisely
# WHAT is unknown and WHAT information is needed (the old wording —
# "بنویس نمی‌دانی" — made the supervisor answer "نمی‌دانم." in round 1).
_COMMON_RULES = (
    "فارسی و مختصر بنویس؛ فقط بخش خودت را بنویس. مخالفت را صریح بگو؛ "
    "توافق مصنوعی ممنوع است. اگر چیزی را نمی‌دانی، بنویس چه چیزی معلوم "
    "نیست و چه اطلاعاتی لازم است — هرگز فقط «نمی‌دانم» ننویس."
)

# Per-call output cap for regular agent turns. The manager summary
# (8 sections, must be complete) gets SUMMARY_MAX_TOKENS instead.
SUMMARY_MAX_TOKENS = 2500

# Budget kept back for the manager summary. Agent turns (discussion,
# voting, supervisor review) stop when tokens_used + this reserve
# reaches the budget, so the summary — the deliverable that matters
# most — is never refused for lack of budget. The summary call itself
# is exempt: it may use the reserve (it cannot be cut mid-flight
# anyway). The reserve covers the summary's output cap plus margin.
SUMMARY_RESERVE_TOKENS = SUMMARY_MAX_TOKENS + 500

# A vote is two lines ("رأی: <نام>" + one reason sentence). Capping it
# low stops a rambling model from burning the 1500-token turn cap on a
# vote — and a vote cut off mid-sentence still parses or gets retried.
# The cap is 600, not 300: the chain's primary models are reasoning
# models (gpt-oss, qwen3) and max_tokens covers reasoning + output —
# with 300 the model could spend the whole budget on reasoning and
# return empty visible content (live session e820d876: 4 of 6 votes
# empty). 600 leaves reasoning headroom; a real vote still costs ~75
# output tokens, so the cap only binds runaway calls.
VOTE_MAX_TOKENS = 600

# A user-edited custom system prompt (sent by the app) longer than
# this is truncated: it is sent on every call of that agent, so an
# unbounded prompt would burn the token budget.
AGENT_MAX_PROMPT_CHARS = 4000

# The app's role name for the chair is "chief"; the backend role is
# "chair". Both mean the same member.
_ROLE_ALIASES = {"chief": "chair"}


def _normalise_role(role: str | None) -> str:
    role = _ROLE_ALIASES.get((role or "").strip(), (role or "").strip())
    return role if role in ROLE_PROMPT else "specialist"


def _role_from_id(agent_id: str) -> str:
    """Infer a backend role from an agent id. The app sends ids like
    `council-agent-manager` / `council-agent-chief`; bare ids like
    `manager` also work. Unknown ids stay `specialist` (as before)."""
    tail = (agent_id or "").strip().removeprefix("council-agent-")
    return _normalise_role(tail) if tail in ROLE_PROMPT or tail in _ROLE_ALIASES else "specialist"

SUMMARY_KEYS = ["requestSummary", "research", "bestSolution", "reasons",
                "dissent", "risks", "confidence", "nextSteps"]

VOTE_RE = re.compile(r"رأی\s*:\s*(.+)", re.IGNORECASE)
VOTE_RE_EN = re.compile(r"vote\s*:\s*(.+)", re.IGNORECASE)
CONSENSUS_PHRASE = "اجماع: بله"


def resolve_agents(agent_ids: list[str | dict] | None) -> list[dict]:
    """Resolve a session's stored roster to agent dicts.

    Each entry is either a plain id string (``manager``, or the app's
    ``council-agent-manager`` form) or a full spec dict sent by the
    app: ``{"id", "name", "role", "systemPrompt"}``. A spec's
    ``systemPrompt`` — the prompt the user sees and can edit in the
    app — is carried as ``system_prompt`` (truncated to
    AGENT_MAX_PROMPT_CHARS) and used by _agent_messages instead of
    ROLE_PROMPT; an empty/absent prompt falls back to ROLE_PROMPT.
    Unknown ids still become specialist members named by their id.
    """
    if not agent_ids:
        return [dict(a) for a in DEFAULT_AGENTS]
    out = []
    for entry in agent_ids:
        if isinstance(entry, dict):
            aid = str(entry.get("id") or "").strip()
            if not aid:
                continue
            role = _normalise_role(
                str(entry.get("role") or "") or _role_from_id(aid))
            name = str(entry.get("name") or "").strip() or aid
            agent = {"id": aid, "name": name, "role": role}
            custom = str(entry.get("systemPrompt")
                         or entry.get("system_prompt") or "").strip()
            if custom:
                agent["system_prompt"] = custom[:AGENT_MAX_PROMPT_CHARS]
            out.append(agent)
            continue
        aid = str(entry)
        known = AGENT_BY_ID.get(aid)
        if known:
            out.append(dict(known))
        else:
            out.append({"id": aid, "name": aid, "role": _role_from_id(aid)})
    return out or [dict(a) for a in DEFAULT_AGENTS]


def parse_vote(text: str, agents: list[dict]) -> str | None:
    """Return the voted-for agent id, or None if unparsable."""
    m = VOTE_RE.search(text or "") or VOTE_RE_EN.search(text or "")
    if not m:
        return None
    raw = m.group(1).strip().splitlines()[0].strip().strip("\"'«»")
    for a in agents:
        if raw == a["id"] or raw == a["name"]:
            return a["id"]
        # The app's ids are council-agent-<role>; a model voting the
        # bare role ("manager") means that agent (a bare-id vote
        # against a council-agent-* roster parsed to None and the
        # vote was lost as an abstain). The chair's app id is
        # council-agent-chief, so the role name ("chair") matches too.
        if raw and (raw == a["id"].removeprefix("council-agent-")
                    or raw == a.get("role")):
            return a["id"]
    # Partial name match (e.g. "مدیر" for "مدیر کل").
    for a in agents:
        if raw and (raw in a["name"] or a["name"] in raw):
            return a["id"]
    return None


def _vote_winner(votes, agents=None) -> str | None:
    """The vote-count winner: the choice with the most votes. On a
    tie the chair's vote decides (the same rule _voting applies when
    it breaks a tie); if the chair did not vote for a tied choice,
    the alphabetically first tied choice wins. None when there are
    no votes. Single source of truth for the winner — _voting and
    _fallback_summary must never disagree about who won (live
    session 798a834f: the fallback used votes[0].choice, so it
    named the analyst although the specialist won 3-1-1-1)."""
    if not votes:
        return None
    counts: dict[str, int] = {}
    for v in votes:
        counts[v.choice] = counts.get(v.choice, 0) + 1
    top = max(counts.values())
    tied = [c for c, n in counts.items() if n == top]
    if len(tied) == 1:
        return tied[0]
    chair = next((a for a in (agents or []) if a.get("role") == "chair"),
                 None)
    chair_vote = next((v for v in votes
                       if chair and v.agent_id == chair["id"]), None)
    if chair_vote is not None and chair_vote.choice in tied:
        return chair_vote.choice
    return sorted(tied)[0]


def _now():
    return dt.datetime.utcnow()


def _add_message(db, session_id, agent_id, agent_name, role, content,
                 round_no, mtype, tokens=0):
    msg = CouncilMessage(
        session_id=session_id, agent_id=agent_id, agent_name=agent_name,
        role=role, content=content, round=round_no, type=mtype,
        tokens_used=tokens)
    db.add(msg)
    db.commit()
    db.refresh(msg)
    return msg


def _context_text(db, session_id: str, limit_chars: int = 12000) -> str:
    msgs = (
        db.query(CouncilMessage)
        .filter(CouncilMessage.session_id == session_id)
        .order_by(CouncilMessage.created_at, CouncilMessage.id)
        .all()
    )
    lines = []
    for m in msgs:
        who = m.agent_name or ("کاربر" if m.type == "user" else "سیستم")
        text = (m.content or "").split("\n[تصویر پیوست: ")[0]
        if "\n[تصویر پیوست: " in (m.content or ""):
            text += "\n[کاربر یک تصویر برای تحلیل پیوست کرده است]"
        lines.append(f"[{who} - دور {m.round}]: {text}")
    text = "\n".join(lines)
    return text[-limit_chars:]


def _budget_stop(session: CouncilSession) -> bool:
    return session.tokens_used >= session.token_budget


def _agent_budget_stop(session: CouncilSession) -> bool:
    """True when AGENT turns must stop so the summary keeps its reserve.
    The summary call itself is exempt (see _call_agent) — it runs while
    tokens_used < token_budget, even inside the reserve."""
    return session.tokens_used + SUMMARY_RESERVE_TOKENS >= session.token_budget


def _warn_if_needed(db, session: CouncilSession) -> None:
    # Atomic claim: only the thread whose UPDATE flips the flag emits
    # the warning, exactly once, and only when the fresh total is
    # really >= 80%. A plain read-then-write on a stale ORM copy races
    # between round-1's parallel threads (lost update / missed warning).
    result = db.execute(
        update(CouncilSession)
        .where(
            CouncilSession.id == session.id,
            CouncilSession.budget_warned.is_(False),
            CouncilSession.tokens_used >= 0.8 * CouncilSession.token_budget,
        )
        .values(budget_warned=True)
    )
    db.commit()
    if result.rowcount:
        _add_message(db, session.id, None, "سیستم", "system",
                     "هشدار بودجه: ۸۰٪ از بودجه توکن جلسه مصرف شد.",
                     session.current_round, "system")


class _Runner:
    """One council run. Owns a DB session factory and a provider chain."""

    def __init__(self, session_id, chain=None, session_factory=None):
        self.session_id = session_id
        self.chain = chain
        self.session_factory = session_factory or SessionLocal
        self._cancel_checked = False

    # -- helpers ------------------------------------------------------------
    def _db(self):
        return self.session_factory()

    def _load(self, db):
        return db.query(CouncilSession).filter(
            CouncilSession.id == self.session_id).first()

    def _is_cancelled(self, db) -> bool:
        s = self._load(db)
        return s is not None and s.status == "cancelled"

    def _fresh_agent_budget_stop(self, db) -> bool:
        """Reserve check on a FRESH read of the session. The run's
        in-memory session object goes stale the moment any agent turn
        increments tokens_used in the DB (each turn uses its own DB
        session), so a gate that reads the stale object can green-light
        a turn the reserve would refuse — live session e820d876's
        supervisor-review gate did exactly that. True when the session
        is gone too (fail closed: do not start new turns)."""
        db.expire_all()
        fresh = self._load(db)
        return fresh is None or _agent_budget_stop(fresh)

    def _call_agent(self, db, session, agent, prompt_messages,
                    round_no, max_tokens: int = 1500,
                    is_summary: bool = False) -> str | None:
        """One LLM call for one agent. Returns text or None on failure
        (failure is recorded, never fatal). The default 1500-token cap
        is for regular turns; the manager summary passes
        SUMMARY_MAX_TOKENS because 8 complete sections do not fit in
        1500 (see _summarize). Agent turns stop at the summary reserve
        (see SUMMARY_RESERVE_TOKENS) so the summary is never refused
        for lack of budget; only the summary call itself (is_summary)
        is exempt from the reserve. An empty reply counts as a failure
        — it used to be stored as an empty thread message (live session:
        the supervisor's vote turn came back empty)."""
        # Fresh read: round 1 runs up to 3 threads in parallel, so the
        # caller's copy of the counters may be stale.
        session = self._load(db)
        if session is None:
            return None
        _warn_if_needed(db, session)
        if is_summary:
            if _budget_stop(session):
                return None
        elif _agent_budget_stop(session):
            return None
        chain = self.chain or build_chain()
        try:
            completion = chain.complete(
                prompt_messages,
                allow_ollama=_session_allows_ollama(session),
                max_tokens=max_tokens)
        except ProviderError as exc:
            _add_message(db, session.id, agent["id"], agent["name"], "system",
                         f"خطای عضو {agent['name']}: {exc} — جلسه ادامه می‌یابد.",
                         round_no, "system")
            return None
        except Exception as exc:  # never let one member kill the session
            _add_message(db, session.id, agent["id"], agent["name"], "system",
                         f"خطای غیرمنتظره عضو {agent['name']}: {exc}",
                         round_no, "system")
            return None
        text = (completion.text or "").strip()
        if not text:
            _add_message(db, session.id, agent["id"], agent["name"], "system",
                         f"پاسخ {agent['name']} خالی بود؛ نادیده گرفته شد.",
                         round_no, "system")
            return None
        # Atomic increment: a plain `+=` on the stale ORM copy loses
        # other threads' increments (lost update), which made the
        # budget test flaky. Increment in the DB, then re-read and
        # re-check the 80% warning with the fresh total.
        db.execute(
            update(CouncilSession)
            .where(CouncilSession.id == session.id)
            .values(tokens_used=CouncilSession.tokens_used
                    + completion.tokens)
        )
        db.commit()
        session = self._load(db)
        if session is not None:
            _warn_if_needed(db, session)
        memory.remember(db, session.id, agent["id"], f"round_{round_no}",
                        text[:2000])
        return text

    def _agent_messages(self, agent, context, instruction, round_no,
                        system_override: str | None = None):
        # A user-edited custom prompt (sent by the app, stored with the
        # session) replaces the default role prompt; otherwise the
        # backend ROLE_PROMPT applies. Either way the shared rules are
        # appended exactly once, so the no-fake-consensus rule holds
        # even when a custom prompt was edited to drop it.
        # system_override is for phases that are NOT a discussion turn
        # (voting): the role format must not override the phase
        # instruction — the live session's manager answered its vote
        # with its role format ("معیار تصمیم: …") instead of voting.
        if system_override is not None:
            role_text = system_override
        else:
            role_text = (agent.get("system_prompt") or "").strip() or \
                ROLE_PROMPT.get(agent["role"], ROLE_PROMPT["specialist"])
        user_content = (
            f"متن جلسه تا اینجا:\n{context}\n\n"
            f"دستور دور {round_no}: {instruction}")
        image_url = getattr(self, "_latest_image_url", None)
        if image_url:
            # Vision-capable members analyze the attached image;
            # text-only providers error and the chain falls through.
            user_content = [
                {"type": "text", "text": user_content +
                 "\nتصویر پیوست کاربر را هم در تحلیلت لحاظ کن."},
                {"type": "image_url",
                 "image_url": {"url": image_url}},
            ]
        return [
            {"role": "system",
             "content": f"{role_text}\nتو در «شورای هوش مصنوعی AREF» شرکت می‌کنی. "
                        f"{_COMMON_RULES}"},
            {"role": "user", "content": user_content},
        ]

    def _run_one_agent(self, agent, instruction, round_no, store=True,
                       system_override=None, context_override=None,
                       max_tokens: int = 1500):
        """Thread-safe single-agent turn (own DB session). With
        store=False the turn is NOT saved as a thread message — the
        caller decides what to store (voting stores only a parsed vote,
        so a failed/unparsable vote turn never pollutes the thread as a
        duplicate-looking agent message). context_override replaces the
        full transcript (voting uses one-line stances instead)."""
        db = self._db()
        try:
            session = self._load(db)
            if session is None or session.status != "running":
                return None
            context = (context_override if context_override is not None
                       else _context_text(db, self.session_id))
            # Latest user-attached image (1.1.70) for vision members.
            self._latest_image_url = None
            if context_override is None:
                rows = (db.query(CouncilMessage)
                        .filter(CouncilMessage.session_id == self.session_id,
                                CouncilMessage.type == "user")
                        .order_by(CouncilMessage.created_at.desc())
                        .all())
                for row in rows:
                    marker = "\n[تصویر پیوست: "
                    if marker in (row.content or ""):
                        self._latest_image_url = (
                            row.content.split(marker, 1)[1].rstrip("]"))
                        break
            messages = self._agent_messages(agent, context, instruction,
                                            round_no,
                                            system_override=system_override)
            text = self._call_agent(db, session, agent, messages, round_no,
                                    max_tokens=max_tokens)
            if text is None:
                return None
            if not store:
                return {"id": None, "content": text}
            db2 = self._db()
            try:
                session2 = self._load(db2)
                msg = _add_message(db2, self.session_id, agent["id"],
                                   agent["name"], agent["role"], text,
                                   round_no, "agent", 0)
                # Copy plain values before closing: the ORM object detaches.
                return {"id": msg.id, "content": msg.content}
            finally:
                db2.close()
        finally:
            db.close()

    # -- main cycle ---------------------------------------------------------
    def run(self):
        db = self._db()
        try:
            session = self._load(db)
            if session is None:
                return
            if session.status not in ("running", "interrupted"):
                return  # already terminal / cancelled elsewhere
            if session.status == "interrupted":
                session.status = "running"
                db.commit()
            agents = resolve_agents(json.loads(session.agent_ids_json or "[]"))
            settings = json.loads(session.settings_json or "{}")
            max_rounds = session.max_rounds
            user_text = self._user_message(db)

            # Round 1: parallel, max 3 concurrent.
            session.current_round = 1
            db.commit()
            instruction = (
                f"درخواست کاربر: «{user_text}»\n"
                "تحلیل اولیه خودت را بده: مهم‌ترین نکات، گزینه‌ها و نظرت چیست؟")
            with ThreadPoolExecutor(max_workers=3) as pool:
                list(pool.map(
                    lambda a: self._run_one_agent(a, instruction, 1), agents))

            # Rounds 2..maxRounds: sequential, early stop on consensus.
            round_no = 2
            while round_no <= max_rounds:
                db.expire_all()
                session = self._load(db)
                if session is None or session.status != "running":
                    return
                if _budget_stop(session):
                    self._finish_budget(db, session, agents)
                    return
                if _agent_budget_stop(session):
                    # Reserve reached: stop discussing, but do NOT end
                    # with a fallback summary — voting and the model
                    # summary still run (they are cheaper than a round).
                    break
                session.current_round = round_no
                db.commit()
                instruction = (
                    "به پاسخ‌های دور قبل جواب بده: با چه چیزی موافقی، با چه چیزی "
                    "مخالفی و چرا؟ اگر همه روی یک راه‌حل توافق دارید، بنویس "
                    "«اجماع: بله» و راه‌حل را مشخص کن. اختلاف‌نظر را پنهان نکن.")
                round_texts = []
                for agent in agents:
                    if self._is_cancelled(db):
                        return
                    msg = self._run_one_agent(agent, instruction, round_no)
                    if msg is not None:
                        round_texts.append(msg["content"])
                if any(CONSENSUS_PHRASE in t for t in round_texts):
                    break
                round_no += 1

            db.expire_all()
            session = self._load(db)
            if session is None or session.status != "running":
                return
            if _budget_stop(session):
                self._finish_budget(db, session, agents)
                return

            # Voting.
            votes = self._voting(db, session, agents)
            if self._is_cancelled(db):
                return

            # Supervisor: at most ONE extra round. The gate reads a
            # FRESH budget (the run's session object is stale after
            # voting incremented tokens_used); an empty/error review
            # gets one retry, like a vote (live session e820d876:
            # the review came back empty and was dropped). If the
            # retry also fails, _call_agent already recorded the
            # "پاسخ خالی بود" / error note and the session continues
            # to the summary.
            supervisor = next((a for a in agents if a["role"] == "supervisor"),
                              None)
            review_text = None
            if supervisor is not None and not self._fresh_agent_budget_stop(db):
                session.current_round += 1
                db.commit()
                # Compact context (stances + votes), not the full
                # transcript: the review judges positions and the
                # result, and the full context (~3,400 input tokens
                # in live session 798a834f) ate the reserve the
                # summary needs.
                review_context = self._review_context(db, session, agents,
                                                      votes)
                review = self._run_one_agent(
                    supervisor,
                    "به‌عنوان ناظر ارشد، رأی‌گیری و بحث را بازبینی کن: آیا خطا، "
                    "ریسک یا ضعف استدلال جا مانده؟ حداکثر یک دور نقد بنویس.",
                    session.current_round,
                    context_override=review_context)
                if review is not None:
                    review_text = review["content"]
                if review is None and not self._fresh_agent_budget_stop(db):
                    retry = self._run_one_agent(
                        supervisor,
                        "تلاش دوباره — بازبینی کن: نقد ناظر ارشد را بنویس؛ "
                        "خطا، ریسک یا ضعف استدلال را مشخص کن. پاسخ خالی نده.",
                        session.current_round,
                        context_override=review_context)
                    if retry is not None:
                        review_text = retry["content"]

            db.expire_all()
            session = self._load(db)
            if session is None or session.status != "running":
                return
            self._summarize(db, session, agents, votes, review_text)
        except Exception as exc:
            try:
                db.rollback()
                session = self._load(db)
                if session is not None and session.status == "running":
                    session.status = "failed"
                    session.error = str(exc)[:1000]
                    session.completed_at = _now()
                    db.commit()
                    _add_message(db, session.id, None, "سیستم", "system",
                                 f"جلسه با خطا متوقف شد: {exc}",
                                 session.current_round, "system")
            except Exception:
                pass
        finally:
            db.close()

    def _user_message(self, db) -> str:
        msg = (
            db.query(CouncilMessage)
            .filter(CouncilMessage.session_id == self.session_id,
                    CouncilMessage.type == "user")
            .order_by(CouncilMessage.created_at)
            .first()
        )
        return msg.content if msg else ""

    def _compact_positions(self, db, session, agents,
                           stance_chars: int = 150) -> str:
        """One-line stance per agent, for voting calls only. Voting with
        the full transcript burned ~3,500 input tokens PER vote call in
        the live session (the whole ~6,300-char discussion, in Persian,
        times 6 voters) — about 12,000 tokens to produce a single valid
        vote. A voter only needs each member's stance plus the request:
        ~1,200 chars total instead of ~6,300. The review and the
        summary reuse this with a longer stance (400 chars) — they
        judge/write from the substance, and 400 keeps the analyst's
        cost/time/risk numbers and the researcher's option list."""
        user_text = self._user_message(db)
        lines = [f"درخواست کاربر: {user_text[:300]}"]
        for agent in agents:
            msg = (
                db.query(CouncilMessage)
                .filter(CouncilMessage.session_id == session.id,
                        CouncilMessage.agent_id == agent["id"],
                        CouncilMessage.type == "agent")
                .order_by(CouncilMessage.created_at.desc())
                .first()
            )
            stance = ((msg.content or "").strip().replace("\n", " ")[:stance_chars]
                      if msg else "—")
            lines.append(f"{agent['name']} ({agent['id']}): {stance}")
        return "\n".join(lines)

    def _review_context(self, db, session, agents, votes) -> str:
        """Condensed discussion for the supervisor review: each
        agent's stance (400 chars) plus the votes with reasons. The
        review judges the discussion and the result — it needs the
        positions and who voted for what, not the verbatim transcript
        (~12,000 chars, ~3,400 input tokens for the review call alone
        in live session 798a834f). The condensed form is ~2,500 chars
        and leaves the summary its reserve inside a 20,000 budget."""
        lines = [self._compact_positions(db, session, agents,
                                         stance_chars=400)]
        if votes:
            vote_lines = "\n".join(
                f"{v.agent_name} → {v.choice}: {v.reason}" for v in votes)
            lines.append(f"رأی‌ها:\n{vote_lines}")
        return "\n".join(lines)

    def _summary_context(self, db, session, agents, votes,
                         review_text: str | None = None) -> str:
        """Condensed discussion for the model summary: review context
        (stances + votes) plus the supervisor's review verdict, if one
        was recorded — the summary's risks/confidence/dissent need the
        reviewer's judgement on the result. Live session 798a834f's
        summary call carried the full ~12,000-char transcript
        (~3,600 input tokens); the condensed form is ~3,300 chars, so
        a summary attempt — and its retry, if the first JSON fails to
        parse — both fit inside the 20,000 budget."""
        context = self._review_context(db, session, agents, votes)
        if review_text and review_text.strip():
            context += (f"\nنقد ناظر ارشد:\n{review_text.strip()[:800]}")
        return context

    def _voting(self, db, session, agents):
        votes = []
        positions = self._compact_positions(db, session, agents)
        for agent in agents:
            if self._is_cancelled(db):
                return votes
            names = "، ".join(f"{a['name']} ({a['id']})" for a in agents)
            instruction = (
                "رأی بده: کدام عضو باید مجری کار شود؟ فقط با این قالب بنویس: "
                f"«رأی: <نام>» و یک جمله دلیل. رأی به خودت ممنوع است. اعضا: {names}")
            # Vote mode: the role format must NOT override the vote
            # instruction (live session: the manager answered its vote
            # with its role format, so its vote was dropped and the
            # turn polluted the thread as a duplicate opinion).
            system_override = (
                f"تو «{agent['name']}» هستی. این نوبت فقط رأی است؛ قالب "
                "نقش خود را کنار بگذار و فقط «رأی: <نام>» + یک جمله دلیل بنویس.")
            msg = self._run_one_agent(
                agent, instruction, session.current_round, store=False,
                system_override=system_override, context_override=positions,
                max_tokens=VOTE_MAX_TOKENS)
            if msg is None and self._fresh_agent_budget_stop(db):
                # The budget refused the call (the reserve already
                # spoke via the 80% warning): nothing to retry — the
                # retry would be refused again for free — and no
                # abstain note, since no vote was ever attempted.
                continue
            choice = (parse_vote(msg["content"], agents)
                      if msg is not None else None)
            content = msg["content"] if msg is not None else ""
            if choice is None:
                # One retry with a stricter instruction. Covers BOTH
                # an unparsable first vote AND an empty first vote
                # (live session e820d876: 4 of 6 first vote attempts
                # came back empty, and the old code skipped the retry
                # entirely for empty turns — `msg is None` meant
                # `continue` with no vote and no abstain note).
                # A vote turn that ignores the format is NOT stored as
                # an agent message — it would look like a second
                # discussion turn.
                retry_instruction = (
                    "تلاش دوباره — رأی بده: فقط همین دو خط را بنویس، هیچ "
                    "متن دیگری ننویس: «رأی: <نام>» و «دلیل: …». رأی به "
                    f"خودت ممنوع است. اعضا: {names}")
                retry = self._run_one_agent(
                    agent, retry_instruction, session.current_round,
                    store=False, system_override=system_override,
                    context_override=positions, max_tokens=VOTE_MAX_TOKENS)
                if retry is not None:
                    choice = parse_vote(retry["content"], agents)
                    content = retry["content"]
            if choice is None or choice == agent["id"]:
                # Unparsable or self-vote: ignored (counts as abstain).
                # Recorded as a system note, not as an agent message.
                if choice == agent["id"]:
                    _add_message(db, session.id, agent["id"], agent["name"],
                                 "system",
                                 f"رأی {agent['name']} به خودش باطل شد.",
                                 session.current_round, "system")
                else:
                    _add_message(db, session.id, agent["id"], agent["name"],
                                 "system",
                                 f"{agent['name']} رأی نداد "
                                 "(پاسخ در قالب رأی نبود).",
                                 session.current_round, "system")
                continue
            reason = content.strip().splitlines()[-1][:500]
            vote = CouncilVote(session_id=session.id, agent_id=agent["id"],
                               agent_name=agent["name"], choice=choice,
                               reason=reason)
            db.add(vote)
            # The vote turn is stored as type "vote" (not "agent"), so
            # the thread never shows a discussion turn that is a vote.
            _add_message(db, session.id, agent["id"], agent["name"],
                         agent["role"], content, session.current_round, "vote")
            db.commit()
            votes.append(vote)
        memory.remember(db, session.id, None, "votes",
                        json.dumps([{"agentId": v.agent_id, "choice": v.choice}
                                    for v in votes], ensure_ascii=False))
        # Tie -> chair decides.
        if votes:
            counts: dict[str, int] = {}
            for v in votes:
                counts[v.choice] = counts.get(v.choice, 0) + 1
            top = max(counts.values())
            tied = [c for c, n in counts.items() if n == top]
            if len(tied) > 1:
                chair = next((a for a in agents if a["role"] == "chair"), None)
                winner = _vote_winner(votes, agents)
                _add_message(db, session.id, chair["id"] if chair else None,
                             chair["name"] if chair else "رئیس شورا",
                             "system",
                             f"تساوی رأی بین {len(tied)} گزینه؛ رئیس شورا «{winner}» را انتخاب کرد.",
                             session.current_round, "system")
                memory.remember(db, session.id, None, "tie_break", winner)
        return votes

    def _summarize(self, db, session, agents, votes, review_text=None):
        manager = next((a for a in agents if a["role"] == "manager"),
                       agents[0] if agents else None)
        # Compact context (stances + votes + review verdict), NOT the
        # full transcript: the full ~12,000-char context made one
        # summary attempt ~4,400 tokens in the measured profile
        # (~6,100 live with a real long answer), so a failed first
        # attempt pushed the session over budget and the retry was
        # refused. The condensed form is ~3,300 chars.
        context = self._summary_context(db, session, agents, votes,
                                        review_text)
        vote_text = ", ".join(f"{v.agent_name} → {v.choice}" for v in votes)
        # Summary mode: the manager's role format must NOT override
        # the JSON instruction — the app's manager prompt tells it to
        # write the summary as ۸ numbered Persian sections, and the
        # backend default format is «معیار تصمیم / نظر» prose. The
        # model followed its system prompt in all three live sessions
        # (798a834f, e820d876, 2967201d) and answered in prose, so
        # _parse_summary_json found no JSON and the session fell back.
        # Same fix class as the vote-mode override (Fix 2).
        summary_system = (
            "تو «مدیر کل» هستی و این نوبت فقط جمع‌بندی نهایی است؛ قالب "
            "نقش خود را کنار بگذار و فقط JSON معتبر با همین ۸ کلید بنویس: "
            "requestSummary, research, bestSolution, reasons, dissent, risks, "
            "confidence, nextSteps. بدون متن اضافه، بدون بلوک کد، بدون "
            "بخش‌های شماره‌دار فارسی.")
        summary = None
        if manager is not None and not _budget_stop(session):
            instruction = (
                "جمع‌بندی نهایی شورا را فقط به‌صورت JSON بنویس (بدون متن اضافه) با "
                "همین ۸ کلید: requestSummary, research, bestSolution, reasons, "
                "dissent, risks, confidence, nextSteps.\n"
                "این جمع‌بندی یک سند تصمیم‌گیری حرفه‌ای است، نه چت: هر ۸ بخش را "
                "کامل و پرمحتوا بنویس؛ هیچ بخشی خالی، تک‌کلمه‌ای یا کلی‌گویی "
                "نباشد. هر بخش را مختصر و کامل بنویس (۲–۴ جمله) تا جمع‌بندی "
                "در سقف توکن جا شود. اگر چیزی معلوم نیست، همان را بنویس، نه حدس.\n"
                "در dissent اختلاف‌نظرهای واقعی اعضا را دقیق بنویس؛ اگر مخالفتی بود "
                "آن را حذف نکن. اگر مخالفتی نبود بنویس «مخالفت ثبت نشد».\n"
                "در nextSteps قدم‌های اجرایی مشخص بنویس: هر قدم «چه کاری + چه کسی "
                "انجام می‌دهد (اگر معلوم است) + با چه ترتیبی»؛ قدم مبهم یا بدون "
                "مجری ننویس.\n"
                "در confidence فقط یک سطح (بالا / متوسط / پایین) با یک جمله دلیل بنویس.\n"
                f"رأی‌ها: {vote_text}")
            messages = self._agent_messages(manager, context, instruction,
                                            session.current_round,
                                            system_override=summary_system)
            # is_summary=True: the summary may use the reserve — agent
            # turns already stopped at budget - reserve, so this call
            # is what the reserve was kept for.
            text = self._call_agent(db, session, manager, messages,
                                    session.current_round,
                                    max_tokens=SUMMARY_MAX_TOKENS,
                                    is_summary=True)
            if text:
                summary = _parse_summary_json(text)
            if summary is None and text:
                # The model answered but its JSON did not parse (live
                # session e820d876: the call ran and its tokens were
                # spent, yet the session fell back to the auto-summary
                # with no retry and no record). One retry with a
                # stricter instruction: valid JSON only, single-line
                # values. A refused/empty/error first call is NOT
                # retried here — the provider chain already fails over
                # across providers on error/empty, and a budget
                # refusal would just repeat.
                retry_instruction = (
                    "تلاش دوباره — جمع‌بندی نهایی شورا را فقط به‌صورت JSON "
                    "معتبر بنویس (بدون متن اضافه، بدون بلوک کد) با همین "
                    "۸ کلید: requestSummary, research, bestSolution, "
                    "reasons, dissent, risks, confidence, nextSteps. "
                    "مقدار هر کلید را در یک خط بنویس (بدون خط جدید داخل "
                    "مقدار) و کامای اضافی نگذار.\n"
                    f"رأی‌ها: {vote_text}")
                retry_messages = self._agent_messages(
                    manager, context, retry_instruction,
                    session.current_round,
                    system_override=summary_system)
                retry_text = self._call_agent(
                    db, session, manager, retry_messages,
                    session.current_round,
                    max_tokens=SUMMARY_MAX_TOKENS, is_summary=True)
                if retry_text:
                    summary = _parse_summary_json(retry_text)
        if summary is None:
            summary = _fallback_summary(db, self.session_id, votes, agents)
        session.summary_json = json.dumps(summary, ensure_ascii=False)
        session.status = "done"
        session.completed_at = _now()
        session.updated_at = _now()
        db.commit()
        memory.remember(db, session.id, None, "summary",
                        json.dumps(summary, ensure_ascii=False))
        final_text = (
            f"جمع‌بندی نهایی:\n"
            f"بهترین راه‌حل: {summary.get('bestSolution', '')}\n"
            f"مخالفت‌ها: {summary.get('dissent', '')}\n"
            f"قدم‌های بعدی: {summary.get('nextSteps', '')}")
        _add_message(db, session.id, manager["id"] if manager else None,
                     manager["name"] if manager else "مدیر کل",
                     "manager", final_text, session.current_round, "final")

    def _finish_budget(self, db, session, agents):
        """Hard stop at 100% of the token budget: partial summary, done."""
        votes = db.query(CouncilVote).filter(
            CouncilVote.session_id == session.id).all()
        summary = _fallback_summary(db, self.session_id, votes, agents,
                                    budget_exhausted=True)
        summary["risks"] = (summary.get("risks", "")
                            + " [بودجه توکن جلسه به پایان رسید؛ جمع‌بندی ناقص است.]").strip()
        session.summary_json = json.dumps(summary, ensure_ascii=False)
        session.status = "done"
        session.completed_at = _now()
        db.commit()
        _add_message(db, session.id, None, "سیستم", "system",
                     "بودجه توکن جلسه (۱۰۰٪) مصرف شد؛ جلسه با جمع‌بندی ناقص پایان یافت.",
                     session.current_round, "system")


def _session_allows_ollama(session: CouncilSession) -> bool:
    try:
        settings = json.loads(session.settings_json or "{}")
        return bool(settings.get("enableOllama"))
    except Exception:
        return False


def _parse_summary_json(text: str) -> dict | None:
    """Extract the 8-key summary JSON from the manager's reply.
    Lenient on purpose: models routinely emit JSON with literal
    newlines inside string values (invalid under strict parsing)
    or a trailing comma — either used to sink the whole model
    summary into the fallback (live session e820d876: the summary
    call ran and its tokens were spent, yet the session fell back
    because the parse failed). Tries strict first (valid JSON parses
    exactly as before), then lenient, then trailing-comma repair."""
    try:
        start = text.index("{")
        end = text.rindex("}") + 1
        raw = text[start:end]
    except ValueError:
        return None
    attempts = [raw, re.sub(r",\s*([}\]])", r"\1", raw)]
    for attempt in attempts:
        for kwargs in ({"strict": True}, {"strict": False}):
            try:
                data = json.loads(attempt, **kwargs)
            except json.JSONDecodeError:
                continue
            if not isinstance(data, dict):
                return None
            return {k: str(data.get(k, "")) for k in SUMMARY_KEYS}
    return None


def _fallback_summary(db, session_id: str, votes, agents=None,
                      budget_exhausted: bool = False) -> dict:
    """Last-resort summary when the manager's model call fails. No
    section is ever empty: risks, bestSolution, reasons and nextSteps
    are all extracted from the recorded discussion (or given an honest
    default sentence). The live session's fallback had an empty risks
    field and bestSolution = just an agent name — both are fixed here.
    Confidence reflects the discussion, not the fallback itself."""
    user_msg = (db.query(CouncilMessage)
                .filter(CouncilMessage.session_id == session_id,
                        CouncilMessage.type == "user")
                .order_by(CouncilMessage.created_at)
                .first())
    request = (user_msg.content or "")[:500] if user_msg else ""
    agent_msgs = (db.query(CouncilMessage)
                  .filter(CouncilMessage.session_id == session_id,
                          CouncilMessage.type == "agent")
                  .order_by(CouncilMessage.created_at)
                  .all())
    # Dissent: preserve real disagreement words.
    disagree_words = ["مخالف", "موافق نیستم", "اشتباه", "خطر", "ضعف"]
    notes = []
    for m in agent_msgs:
        if any(w in (m.content or "") for w in disagree_words):
            notes.append(f"{m.agent_name}: {(m.content or '')[:200]}")
    dissent = "\n".join(notes) if notes else "مخالفت ثبت نشد."
    # Risks: risk-related sentences from the discussion; never empty.
    risk_words = ["ریسک", "خطر", "هزینه", "مشکل", "ضعف", "محدودیت",
                  "مالیات", "قانونی", "تاخیر", "تأخیر", "وابستگی", "شکست"]
    risk_lines = []
    for m in agent_msgs:
        for sentence in re.split(r"[.؟!\n]", m.content or ""):
            s = sentence.strip()
            if len(s) > 20 and any(w in s for w in risk_words):
                risk_lines.append(f"{m.agent_name}: {s[:200]}")
                if len(risk_lines) >= 5:
                    break
        if len(risk_lines) >= 5:
            break
    risks = ("\n".join(risk_lines) if risk_lines else
             "ریسک مشخصی در بحث ثبت نشد؛ پیش از اجرا ریسک‌های مالی و "
             "حقوقی را جداگانه بررسی کنید.")
    # Best solution: the WINNING agent's own words, not just its
    # name — and the winner is the vote-count winner (chair tie-break),
    # exactly like _voting decides. votes[0] is just whoever voted
    # first (live session 798a834f: votes[0] was the analyst, so the
    # fallback named the analyst although the specialist won 3-1-1-1).
    best = ""
    winner = _vote_winner(votes, agents)
    if winner:
        winner_msgs = [m for m in agent_msgs
                       if m.agent_id == winner]
        if winner_msgs:
            best = (f"{winner_msgs[-1].agent_name}: "
                    f"{(winner_msgs[-1].content or '')[:400]}")
        else:
            best = winner
    if not best:
        manager_msgs = [m for m in agent_msgs if m.role == "manager"]
        best = ((manager_msgs[-1].content or "")[:400]
                if manager_msgs else "")
    if not best:
        best = "در بحث راه‌حل مشخصی ثبت نشد؛ بازبینی انسانی لازم است."
    # Reasons: the actual vote reasons, not just a count.
    if votes:
        reasons = "\n".join(
            f"{v.agent_name} → {v.choice}: {v.reason}" for v in votes)
    else:
        reasons = "رأی ثبت نشد."
    # Next steps: "قدم بعدی عملی" lines from the discussion.
    steps = []
    for m in agent_msgs:
        for line in (m.content or "").splitlines():
            if ("قدم بعدی" in line or "قدم‌های بعدی" in line
                    or "گام بعدی" in line):
                steps.append(line.strip()[:200])
        if len(steps) >= 4:
            break
    next_steps = ("\n".join(steps) if steps
                  else "بازبینی انسانی نتیجه پیش از اجرا.")
    if budget_exhausted:
        confidence = "پایین"
    elif votes and len(agent_msgs) >= 4:
        confidence = "متوسط"
    else:
        confidence = "پایین"
    return {
        "requestSummary": request or "درخواست کاربر ثبت شده است.",
        "research": "جمع‌بندی خودکار از متن جلسه (مدل در دسترس نبود).",
        "bestSolution": best,
        "reasons": reasons,
        "dissent": dissent,
        "risks": risks,
        "confidence": confidence,
        "nextSteps": next_steps,
    }


# ---------------------------------------------------------------------------
# Public entry points
# ---------------------------------------------------------------------------
def run_session(session_id: str, chain=None, session_factory=None) -> None:
    _Runner(session_id, chain=chain, session_factory=session_factory).run()


def run_session_in_background(session_id: str):
    t = threading.Thread(target=run_session, args=(session_id,), daemon=True)
    t.start()
    return t


def recover_interrupted_sessions(session_factory=None) -> list[str]:
    """Startup recovery: sessions stuck in `running` after a restart are
    marked `interrupted` (NOT auto-resumed, NOT silently completed).
    The client can resume them with POST /council/sessions/{id}/resume.
    Returns the recovered session ids."""
    factory = session_factory or SessionLocal
    db = factory()
    try:
        stuck = db.query(CouncilSession).filter(
            CouncilSession.status == "running").all()
        ids = []
        for s in stuck:
            s.status = "interrupted"
            s.error = "interrupted by server restart"
            s.updated_at = _now()
            ids.append(s.id)
            _add_message(db, s.id, None, "سیستم", "system",
                         "جلسه به‌علت ری‌استارت سرور متوقف شد؛ با resume می‌توان ادامه داد.",
                         s.current_round, "system")
        db.commit()
        return ids
    finally:
        db.close()


def build_chain():
    return build_chain_impl()


# indirection so tests can monkeypatch `council.orchestrator.build_chain`
from .providers import build_chain as build_chain_impl  # noqa: E402
