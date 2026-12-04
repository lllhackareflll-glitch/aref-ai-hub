"""Fake provider chain for orchestrator/API tests.

MOCK — never used in production code; the real chain lives in
app/council/providers.py and is never called here.
"""
from app.council.providers import Completion


class FakeChain:
    """handler(prompt_text, call_index) -> (text, tokens_in, tokens_out).
    Default handler: analysis, votes for manager, JSON summary."""

    def __init__(self, handler=None):
        self.handler = handler or default_handler
        self.calls = 0
        self.max_tokens_seen: list[int] = []

    def complete(self, messages, allow_ollama=False, max_tokens=2000):
        self.calls += 1
        self.max_tokens_seen.append(max_tokens)
        prompt = "\n".join(m.get("content", "") for m in messages)
        text, tin, tout = self.handler(prompt, self.calls)
        return Completion(text, "mock", "mock-model", tin, tout)

    def close(self):
        pass


def default_handler(prompt, call_index):
    # Order matters: the manager's system prompt mentions the final
    # summary, so the vote/supervisor branches must be checked first,
    # and the summary branch keys on the JSON instruction itself.
    if "رأی بده" in prompt:
        if "«مدیر کل»" in prompt:
            return "رأی: chair\nدلیل: رئیس شورا بهترین مجری است.", 100, 50
        return "رأی: manager\nدلیل: مدیر کل بهترین مجری است.", 100, 50
    if "بازبینی کن" in prompt:
        return "نقد ناظر: ریسک زمانی در نظر گرفته نشده است.", 100, 50
    if "فقط به‌صورت JSON" in prompt:
        import json
        summary = {
            "requestSummary": "درخواست تست",
            "research": "یافته‌های پژوهش",
            "bestSolution": "راه‌حل الف",
            "reasons": "چون ساده و ارزان است",
            "dissent": "پژوهشگر مخالف بود: ریسک زمانی دارد",
            "risks": "ریسک تاخیر",
            "confidence": "بالا",
            "nextSteps": "اجرای قدم اول",
        }
        return json.dumps(summary, ensure_ascii=False), 200, 100
    return "تحلیل من: گزینه الف بهتر است چون ساده‌تر است.", 100, 50


def consensus_handler(prompt, call_index):
    """Round 2+ messages carry the consensus phrase -> early stop."""
    if "رأی بده" in prompt:
        return "رأی: manager\nدلیل: توافق شد.", 100, 50
    if "بازبینی کن" in prompt:
        return "نقد ناظر: موردی نیست.", 100, 50
    if "فقط به‌صورت JSON" in prompt:
        return default_handler(prompt, call_index)
    if "دور 2" in prompt or "دور ۳" in prompt:
        return "با همه موافقم. اجماع: بله — راه‌حل الف.", 100, 50
    return "تحلیل من: گزینه الف بهتر است.", 100, 50


def tie_handler(prompt, call_index):
    """Votes split 2/2/2; chair voted researcher -> researcher wins.
    (No self-votes: researcher votes chair, analyst votes researcher.)"""
    if "رأی بده" in prompt:
        votes = {
            "مدیر کل": "analyst",
            "رئیس شورا": "researcher",
            "ناظر ارشد": "analyst",
            "پژوهشگر": "chair",
            "تحلیلگر": "researcher",
            "عضو متخصص": "chair",
        }
        for role, choice in votes.items():
            if f"«{role}»" in prompt:
                return f"رأی: {choice}\nدلیل: مناسب‌ترین است.", 100, 50
        return "رأی: manager\nدلیل: پیش‌فرض.", 100, 50
    if "بازبینی کن" in prompt:
        return "نقد ناظر: موردی نیست.", 100, 50
    if "فقط به‌صورت JSON" in prompt:
        return default_handler(prompt, call_index)
    return "تحلیل من: گزینه الف.", 100, 50


def failing_member_handler(fail_role_marker):
    def handler(prompt, call_index):
        if fail_role_marker in prompt and "رأی بده" not in prompt \
                and "جمع‌بندی نهایی" not in prompt and "بازبینی کن" not in prompt:
            from app.council.providers import ProviderError
            raise ProviderError("server", "mock member failure")
        return default_handler(prompt, call_index)
    return handler


def big_token_handler(prompt, call_index):
    """Each call burns 40,000 tokens: budget exhausts fast."""
    text, _, _ = default_handler(prompt, call_index)
    return text, 30000, 10000


def garbage_first_vote_handler(prompt, call_index):
    """First vote attempt per agent returns an unparsable answer (no
    ``رأی:``); the retry (marked ``تلاش دوباره``) gets a proper vote.
    Reproduces the live session where the manager answered its vote
    with its role format instead of voting."""
    if "رأی بده" in prompt and "تلاش دوباره" not in prompt:
        return "نظر من این است که همه اعضا خوب هستند.", 100, 50
    return default_handler(prompt, call_index)


def always_garbage_vote_handler(prompt, call_index):
    """Every vote attempt (including retries) is unparsable: the agent
    abstains and only a system note is recorded, never an agent
    message."""
    if "رأی بده" in prompt:
        return "نظر من این است که همه اعضا خوب هستند.", 100, 50
    return default_handler(prompt, call_index)


def empty_supervisor_handler(prompt, call_index):
    """The supervisor's round-1 turn comes back empty (live session:
    its vote turn was empty too). Empty replies must be failures, never
    stored as empty thread messages."""
    if ("رأی بده" in prompt or "بازبینی کن" in prompt
            or "فقط به‌صورت JSON" in prompt):
        return default_handler(prompt, call_index)
    if "«ناظر ارشد»" in prompt:
        return "", 100, 50
    return default_handler(prompt, call_index)


def small_token_handler(prompt, call_index):
    """Same texts as the default handler, but only 1,000 tokens/call:
    lets a tight budget bind on the summary reserve without the plain
    budget being exhausted first."""
    text, _, _ = default_handler(prompt, call_index)
    return text, 800, 200


def empty_first_vote_handler(prompt, call_index):
    """First vote attempt per agent comes back empty (live session
    e820d876: 4 of 6 first vote attempts were empty); the retry
    (marked ``تلاش دوباره``) gets a proper vote."""
    if "رأی بده" in prompt and "تلاش دوباره" not in prompt:
        return "", 100, 50
    return default_handler(prompt, call_index)


def always_empty_vote_handler(prompt, call_index):
    """Every vote attempt (including retries) comes back empty: the
    agent abstains after exactly one retry, and only system notes
    are recorded — never an empty agent message."""
    if "رأی بده" in prompt:
        return "", 100, 50
    return default_handler(prompt, call_index)


def empty_first_review_handler(prompt, call_index):
    """The supervisor review comes back empty on the first attempt;
    the retry (marked ``تلاش دوباره``) gets a proper review."""
    if "بازبینی کن" in prompt and "تلاش دوباره" not in prompt:
        return "", 100, 50
    return default_handler(prompt, call_index)


def always_empty_review_handler(prompt, call_index):
    """Every review attempt comes back empty: the review is retried
    once, then skipped cleanly with only system notes — the session
    still completes with a model summary."""
    if "بازبینی کن" in prompt:
        return "", 100, 50
    return default_handler(prompt, call_index)


def garbage_first_summary_handler(prompt, call_index):
    """The first summary attempt returns unparsable text (truncated
    JSON); the retry (marked ``تلاش دوباره``) returns valid JSON.
    Reproduces live session e820d876, where the model summary call
    ran but its output never parsed and the session silently fell
    back to the auto-summary."""
    if "فقط به‌صورت JSON" in prompt and "تلاش دوباره" not in prompt:
        return '{"requestSummary": "ناقص", "research": ', 200, 100
    return default_handler(prompt, call_index)


def newlines_in_summary_handler(prompt, call_index):
    """The summary JSON carries literal newlines inside string
    values — the most common model JSON malformation, rejected by
    strict json.loads but accepted by the lenient parse."""
    if "فقط به‌صورت JSON" in prompt:
        text = ('{\n"requestSummary": "درخواست تست",\n'
                '"research": "یافته‌های پژوهش:\nخط اول\nخط دوم",\n'
                '"bestSolution": "راه‌حل الف",\n'
                '"reasons": "چون ساده و ارزان است",\n'
                '"dissent": "مخالفت ثبت نشد",\n'
                '"risks": "ریسک تاخیر",\n'
                '"confidence": "بالا",\n'
                '"nextSteps": "اجرای قدم اول"\n}')
        return text, 200, 100
    return default_handler(prompt, call_index)


def realistic_token_handler(prompt, call_index):
    """Live-session token profile (session e820d876, 1 round, budget
    15000, total 16972): long Persian agent turns (400–2100 chars),
    and tokens counted at ~3 chars/token — the measured live average
    between Groq's real Persian tokenisation (~2 chars/token) and
    the len//4 estimate used by some providers. Round 1 lands near
    ~9k tokens, votes ~650 each, the summary ~4k — the tight regime
    where the summary must still run instead of falling back.
    Texts are realistic in size; only the token counting differs
    from default_handler."""
    import json
    if "فقط به‌صورت JSON" in prompt:
        summary = {
            "requestSummary": "درخواست تست",
            "research": ("یافته‌های پژوهش: " + "گزینه‌های فروشگاه‌ساز "
                         "بررسی شد. " * 40),
            "bestSolution": "راه‌حل الف: " + "شروع با پلتفرم آماده. " * 20,
            "reasons": "چون ساده و ارزان است. " * 10,
            "dissent": "مخالفت ثبت نشد",
            "risks": "ریسک تاخیر و هزینه. " * 10,
            "confidence": "بالا",
            "nextSteps": "اجرای قدم اول. " * 10,
        }
        text = json.dumps(summary, ensure_ascii=False)
    elif "رأی بده" in prompt:
        text, _, _ = default_handler(prompt, call_index)
    elif "بازبینی کن" in prompt:
        text = ("نقد ناظر: " + "ریسک زمانی در نظر گرفته نشده است؛ "
                "هزینه پنهان هم هست. " * 8)
    else:
        text = ("تحلیل من: " + "گزینه الف بهتر است چون ساده‌تر و "
                "ارزان‌تر است. " * 30)
    tin = max(1, len(prompt) // 3)
    tout = max(1, len(text) // 3)
    return text, tin, tout
