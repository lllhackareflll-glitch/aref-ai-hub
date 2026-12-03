"""Server-side validation of CB- council activation codes.

Mirrors ``bot_license_generator.make_council_key`` (the Telegram bot,
the ONLY issuer) and ``CouncilCodeService`` (Dart, the app). Same
algorithm, same epoch, same alphabet — so a code the bot issues for a
device validates identically in all three places.

Code format: ``CB-XXXX-XXXX-XXXX`` — 12 characters after the ``CB-``
prefix, in 3 groups of 4. The first 8 characters are the payload
(base32, RFC 4648 alphabet ``A-Z2-7``), the last 4 are the checksum
(uppercase hex). The payload encodes (plan, expiryDays) as one
integer ``plan * 100000 + expiryDays``, base32-encoded and left-padded
with ``A`` to 8 characters. ``expiryDays`` counts days from
2026-01-01 to the expiry date (30 days from the issue date for every
council plan; plan digit = sessions per day: 1 / 3 / 5 / 10).

Checksum: FNV-1a 32-bit over the UTF-8 bytes of
``secret + payload + deviceId``; the low 16 bits are rendered as 4
uppercase hex characters. The secret is NEVER committed: it comes
from the ``COUNCIL_SECRET`` environment variable (same value the bot
holds privately). Without it this module refuses to validate — a
code must never be accepted on format alone.
"""
import re
from datetime import date, datetime, timedelta

BASE32_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"  # RFC 4648
EPOCH = date(2026, 1, 1)

# Council plans: plan digit = council sessions per day.
# Every council plan is monthly (30 days).
PLAN_DAYS = {1: 30, 3: 30, 5: 30, 10: 30}

_CHECKSUM_RE = re.compile(r"^[0-9A-F]{4}$")


def fnv1a32(data: bytes) -> int:
    """FNV-1a 32-bit hash. Verified vectors: fnv1a('') = 0x811c9dc5,
    fnv1a('a') = 0xe40c292c."""
    h = 2166136261  # 0x811c9dc5
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF  # 0x01000193, mod 2^32
    return h


def base32_encode(value: int, length: int = 8) -> str:
    if value == 0:
        return "A" * length
    chars = []
    v = value
    while v > 0:
        chars.append(BASE32_ALPHABET[v % 32])
        v //= 32
    return "".join(reversed(chars)).rjust(length, "A")


def base32_decode(s: str) -> int:
    """Decode a base32 string to an integer; -1 on a bad character."""
    value = 0
    for ch in s:
        index = BASE32_ALPHABET.find(ch)
        if index < 0:
            return -1
        value = value * 32 + index
    return value


def council_checksum_hex(payload: str, device_id: str, secret: str) -> str:
    """Device-bound checksum: low 16 bits of
    FNV-1a(secret + payload + device_id) as 4 uppercase hex chars."""
    h = fnv1a32((secret + payload + device_id).encode("utf-8"))
    return format(h & 0xFFFF, "04X")


def normalise_code(code: str) -> str:
    """Uppercase, strip spaces and dashes, drop an optional ``CB-``
    prefix. Returns the 12-character raw code (payload + checksum)."""
    n = code.upper().replace(" ", "").replace("-", "").replace("\t", "")
    if n.startswith("CB"):
        n = n[2:]
    return n


def format_code(normalised: str) -> str:
    """Pretty-print a normalised 12-character code as
    ``CB-XXXX-XXXX-XXXX``."""
    if len(normalised) != 12:
        return normalised
    return "CB-%s-%s-%s" % (
        normalised[0:4], normalised[4:8], normalised[8:12])


def parse_council_code(code: str, device_id: str, secret: str):
    """Validate a CB- code for a device.

    Returns ``(plan, expiry_date)`` where plan is the plan digit as
    a string (``'1'`` | ``'3'`` | ``'5'`` | ``'10'``) and expiry_date
    is a :class:`datetime.date`. Raises :class:`ValueError` with a
    short English reason on any failure (format, checksum /
    wrong device, unknown plan). Expiry is NOT checked here — the
    caller decides (a stored code may be shown expired; a pending
    code is only returned while unexpired).
    """
    if not secret:
        raise ValueError("council secret not configured")
    if not device_id:
        raise ValueError("device id is required")
    norm = normalise_code(code or "")
    if len(norm) != 12:
        raise ValueError("malformed council code: expected CB-XXXX-XXXX-XXXX")
    payload, checksum = norm[:8], norm[8:12]
    if base32_decode(payload) < 0:
        raise ValueError("malformed council code: bad payload characters")
    if not _CHECKSUM_RE.match(checksum):
        raise ValueError("malformed council code: bad checksum characters")
    if council_checksum_hex(payload, device_id, secret) != checksum:
        raise ValueError("council code was not issued for this device")
    value = base32_decode(payload)
    plan_code = value // 100000
    expiry_days = value % 100000
    if plan_code not in PLAN_DAYS:
        raise ValueError("unknown council plan in code")
    expiry = EPOCH + timedelta(days=expiry_days)
    return str(plan_code), expiry


def expiry_end_of_day(expiry: date) -> datetime:
    """End of the expiry date (UTC) — a code stays valid through
    its whole expiry date, matching the app's
    ``expiry.isBefore(today)`` check."""
    return datetime(expiry.year, expiry.month, expiry.day, 23, 59, 59)
