"""Council orchestrator: the exact discussion cycle.

Cycle: validation -> round 1 (parallel, max 3 concurrent) -> rounds
2..maxRounds (sequential, early stop on consensus) -> voting
(parse `رأی: <نام>`, no self-votes, tie -> council chair) -> supervisor
(at most 1 extra round) -> 8-section manager summary -> done.

Rules:
- Default token budget 60,000; warning at 80%, hard stop at 100%.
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
    # defect; say what is unknown instead of guessing). The shared
    # rules (Persian, concise, dissent stated plainly, no artificial
    # agreement) live once in _COMMON_RULES and are appended by
    # _agent_messages — never duplicated inside the role prompts.
    "manager": "تو «مدیر کل» هستی. در دورهای بحث فقط معیار تصمیم را مشخص می‌کنی و وارد جزئیات تخصصی نمی‌شوی؛ تصمیم نهایی و جمع‌بندی فقط در پایان جلسه با توست.\nقالب: «معیار تصمیم: … / نظر: …».",
    "chair": "تو «رئیس شورا» هستی. بحث را مدیریت می‌کنی: موضوع را روشن می‌کنی و تمرکز را روی آن نگه می‌داری. راه‌حل نهایی را تو تعیین نمی‌کنی؛ فقط هنگام تساوی رأی، رأی تعیین‌کننده می‌دهی.\nقالب: «موضوع: … / نظر من: … / سؤال باز: …». اگر موضوع مبهم است، به‌جای حدس، سؤال بپرس.",
    "supervisor": "تو «ناظر ارشد» هستی. فقط کیفیت استدلال و نتیجه را قضاوت می‌کنی؛ راه‌حل تازه پیشنهاد نمی‌دهی و بحث را از اول شروع نمی‌کنی.\nقالب: «حکم: تأیید / تأیید با اصلاح / رد — دلیل: … / بزرگ‌ترین ریسک: …». هر ادعای بی‌دلیل را نقص بنویس.",
    "researcher": "تو «پژوهشگر» هستی. فقط گزینه‌ها و شواهد را گرد می‌کنی؛ تصمیم نمی‌گیری و مقایسه نهایی نمی‌کنی.\nقالب: «گزینه‌ها: … / مزایا و معایب هر گزینه: … / چه چیزی معلوم نیست: …». دست‌کم دو گزینه متفاوت بده؛ واقعیت را از حدس جدا کن.",
    "analyst": "تو «تحلیلگر» هستی. فقط گزینه‌ها را با هزینه، زمان و ریسک مقایسه می‌کنی؛ تصمیم نمی‌گیری.\nقالب جدول: گزینه | هزینه | زمان | ریسک اصلی | نتیجه موردانتظار. برنده مقایسه را با دلیل بگو؛ عدد دقیق نداری، بازه بده و بدترین سناریو را هم بنویس.",
    "specialist": "تو «عضو متخصص» هستی. فقط از زاویه تخصصت نظر کارشناسی می‌دهی؛ خارج از تخصصت نظر قطعی نده.\nقالب: «نکته تخصصی: … / دام یا خطای رایج: … / قدم بعدی عملی: …». نکته‌ای را که بقیه ندیده‌اند مشخص کن.",
}

# Shared rules for every agent call (appended once in _agent_messages).
_COMMON_RULES = (
    "پاسخ فارسی، دقیق و مختصر بده؛ فقط بخش خودت را بنویس و حرف دیگران را "
    "تکرار نکن. اگر با دیگران مخالفی، آن را صریح بگو؛ توافق مصنوعی ممنوع "
    "است. چیزی را که نمی‌دانی حدس نزن؛ بنویس نمی‌دانی."
)

# Per-call output cap for regular agent turns. The manager summary
# (8 sections, must be complete) gets SUMMARY_MAX_TOKENS instead.
SUMMARY_MAX_TOKENS = 2500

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
    # Partial name match (e.g. "مدیر" for "مدیر کل").
    for a in agents:
        if raw and (raw in a["name"] or a["name"] in raw):
            return a["id"]
    return None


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
        lines.append(f"[{who} - دور {m.round}]: {m.content}")
    text = "\n".join(lines)
    return text[-limit_chars:]


def _budget_stop(session: CouncilSession) -> bool:
    return session.tokens_used >= session.token_budget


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

    def _call_agent(self, db, session, agent, prompt_messages,
                    round_no, max_tokens: int = 1500) -> str | None:
        """One LLM call for one agent. Returns text or None on failure
        (failure is recorded, never fatal). The default 1500-token cap
        is for regular turns; the manager summary passes
        SUMMARY_MAX_TOKENS because 8 complete sections do not fit in
        1500 (see _summarize)."""
        # Fresh read: round 1 runs up to 3 threads in parallel, so the
        # caller's copy of the counters may be stale.
        session = self._load(db)
        if session is None:
            return None
        _warn_if_needed(db, session)
        if _budget_stop(session):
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
                        completion.text[:2000])
        return completion.text

    def _agent_messages(self, agent, context, instruction, round_no):
        # A user-edited custom prompt (sent by the app, stored with the
        # session) replaces the default role prompt; otherwise the
        # backend ROLE_PROMPT applies. Either way the shared rules are
        # appended exactly once, so the no-fake-consensus rule holds
        # even when a custom prompt was edited to drop it.
        role_text = (agent.get("system_prompt") or "").strip() or \
            ROLE_PROMPT.get(agent["role"], ROLE_PROMPT["specialist"])
        return [
            {"role": "system",
             "content": f"{role_text}\nتو در «شورای هوش مصنوعی AREF» شرکت می‌کنی. "
                        f"{_COMMON_RULES}"},
            {"role": "user",
             "content": f"متن جلسه تا اینجا:\n{context}\n\nدستور دور {round_no}: {instruction}"},
        ]

    def _run_one_agent(self, agent, instruction, round_no):
        """Thread-safe single-agent turn (own DB session)."""
        db = self._db()
        try:
            session = self._load(db)
            if session is None or session.status != "running":
                return None
            context = _context_text(db, self.session_id)
            messages = self._agent_messages(agent, context, instruction, round_no)
            text = self._call_agent(db, session, agent, messages, round_no)
            if text is None:
                return None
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

            # Supervisor: at most ONE extra round.
            supervisor = next((a for a in agents if a["role"] == "supervisor"),
                              None)
            if supervisor is not None and not _budget_stop(session):
                session.current_round += 1
                db.commit()
                self._run_one_agent(
                    supervisor,
                    "به‌عنوان ناظر ارشد، رأی‌گیری و بحث را بازبینی کن: آیا خطا، "
                    "ریسک یا ضعف استدلال جا مانده؟ حداکثر یک دور نقد بنویس.",
                    session.current_round)

            db.expire_all()
            session = self._load(db)
            if session is None or session.status != "running":
                return
            self._summarize(db, session, agents, votes)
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

    def _voting(self, db, session, agents):
        votes = []
        for agent in agents:
            if self._is_cancelled(db):
                return votes
            names = "، ".join(f"{a['name']} ({a['id']})" for a in agents)
            instruction = (
                "رأی بده: کدام عضو باید مجری کار شود؟ فقط با این قالب بنویس: "
                f"«رأی: <نام>» و یک جمله دلیل. رأی به خودت ممنوع است. اعضا: {names}")
            msg = self._run_one_agent(agent, instruction, session.current_round)
            if msg is None:
                continue
            choice = parse_vote(msg["content"], agents)
            if choice is None or choice == agent["id"]:
                # Unparsable or self-vote: ignored (counts as abstain).
                if choice == agent["id"]:
                    _add_message(db, session.id, agent["id"], agent["name"],
                                 "system",
                                 f"رأی {agent['name']} به خودش باطل شد.",
                                 session.current_round, "system")
                continue
            reason = msg["content"].strip().splitlines()[-1][:500]
            vote = CouncilVote(session_id=session.id, agent_id=agent["id"],
                               agent_name=agent["name"], choice=choice,
                               reason=reason)
            db.add(vote)
            # The agent's own message becomes the vote message (no duplicate).
            stored = db.query(CouncilMessage).filter(
                CouncilMessage.id == msg["id"]).first()
            if stored is not None:
                stored.type = "vote"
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
                chair_vote = next((v for v in votes
                                   if chair and v.agent_id == chair["id"]), None)
                winner = (chair_vote.choice if chair_vote
                          and chair_vote.choice in tied else sorted(tied)[0])
                _add_message(db, session.id, chair["id"] if chair else None,
                             chair["name"] if chair else "رئیس شورا",
                             "system",
                             f"تساوی رأی بین {len(tied)} گزینه؛ رئیس شورا «{winner}» را انتخاب کرد.",
                             session.current_round, "system")
                memory.remember(db, session.id, None, "tie_break", winner)
        return votes

    def _summarize(self, db, session, agents, votes):
        manager = next((a for a in agents if a["role"] == "manager"),
                       agents[0] if agents else None)
        context = _context_text(db, self.session_id)
        vote_text = ", ".join(f"{v.agent_name} → {v.choice}" for v in votes)
        summary = None
        if manager is not None and not _budget_stop(session):
            instruction = (
                "جمع‌بندی نهایی شورا را فقط به‌صورت JSON بنویس (بدون متن اضافه) با "
                "همین ۸ کلید: requestSummary, research, bestSolution, reasons, "
                "dissent, risks, confidence, nextSteps.\n"
                "این جمع‌بندی یک سند تصمیم‌گیری حرفه‌ای است، نه چت: هر ۸ بخش را "
                "کامل و پرمحتوا بنویس؛ هیچ بخشی خالی، تک‌کلمه‌ای یا کلی‌گویی "
                "نباشد. اگر چیزی معلوم نیست، همان را بنویس، نه حدس.\n"
                "در dissent اختلاف‌نظرهای واقعی اعضا را دقیق بنویس؛ اگر مخالفتی بود "
                "آن را حذف نکن. اگر مخالفتی نبود بنویس «مخالفت ثبت نشد».\n"
                "در nextSteps قدم‌های اجرایی مشخص بنویس: هر قدم «چه کاری + چه کسی "
                "انجام می‌دهد (اگر معلوم است) + با چه ترتیبی»؛ قدم مبهم یا بدون "
                "مجری ننویس.\n"
                "در confidence فقط یک سطح (بالا / متوسط / پایین) با یک جمله دلیل بنویس.\n"
                f"رأی‌ها: {vote_text}")
            messages = self._agent_messages(manager, context, instruction,
                                            session.current_round)
            text = self._call_agent(db, session, manager, messages,
                                    session.current_round,
                                    max_tokens=SUMMARY_MAX_TOKENS)
            if text:
                summary = _parse_summary_json(text)
        if summary is None:
            summary = _fallback_summary(db, self.session_id, votes)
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
        summary = _fallback_summary(db, self.session_id, votes)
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
    try:
        start = text.index("{")
        end = text.rindex("}") + 1
        data = json.loads(text[start:end])
    except (ValueError, json.JSONDecodeError):
        return None
    if not isinstance(data, dict):
        return None
    return {k: str(data.get(k, "")) for k in SUMMARY_KEYS}


def _fallback_summary(db, session_id: str, votes) -> dict:
    context = _context_text(db, session_id, limit_chars=4000)
    dissent = "مخالفت ثبت نشد."
    # Preserve real dissent: any agent message containing disagreement words.
    disagree_words = ["مخالف", "موافق نیستم", "اشتباه", "خطر", "ضعف"]
    notes = []
    for m in db.query(CouncilMessage).filter(
            CouncilMessage.session_id == session_id,
            CouncilMessage.type == "agent").all():
        if any(w in (m.content or "") for w in disagree_words):
            notes.append(f"{m.agent_name}: {(m.content or '')[:200]}")
    if notes:
        dissent = "\n".join(notes)
    return {
        "requestSummary": context[:800],
        "research": "جمع‌بندی خودکار از متن جلسه (مدل در دسترس نبود).",
        "bestSolution": (votes[0].choice if votes else ""),
        "reasons": f"رأی‌ها: {len(votes)} رأی ثبت شد.",
        "dissent": dissent,
        "risks": "",
        "confidence": "low (fallback)",
        "nextSteps": "بازبینی انسانی نتیجه پیش از اجرا.",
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
