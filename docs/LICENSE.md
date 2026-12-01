# TurkBot License System

Offline license keys. A user buys a key from the Telegram bot
**VPN5G_IRBOT** (https://t.me/VPN5G_IRBOT) and activates it in the
app (License screen). **Validation is fully offline** — the app never
contacts a server to check a key.

> **Online prices + promo announcements:** the prices shown on the
> License screen and the promo banner on the Dashboard are fetched
> from `prices.json` / `announcements.json` in the repo root, so the
> bot can change them without an app rebuild. See
> [REMOTE_CONFIG.md](REMOTE_CONFIG.md) for the files, the fetch /
> fallback behaviour, and how the bot updates them via the GitHub
> API. License *validation* stays offline — only prices and
> announcements are online.

## Rules

- The Telegram bot is the **only issuer** of keys.
- Keys are **never stored on GitHub** (neither in the repo nor in
  issues/PRs). A key is given to one user, privately, by the bot.
- The app stores **only the user's own activated key**, in encrypted
  secure storage (`FlutterSecureStorage`, key `turkbot_license_key`).
  Nothing about the license leaves the device.

## Key format

```
TB-XXXX-XXXX-XXXX
```

- `TB-` prefix, then 12 characters in 3 groups of 4, separated by `-`.
- Characters 1–8: the **payload** (base32, RFC 4648 alphabet
  `ABCDEFGHIJKLMNOPQRSTUVWXYZ234567`).
- Characters 9–12: the **checksum** (4 uppercase hex characters,
  `0-9A-F`).
- The user may type the key with or without the `TB-` prefix and
  with spaces or dashes; the app normalises it (uppercase, strip
  spaces/dashes) before validating.

## Payload encoding

The payload encodes `(plan, expiry)` as one integer, base32-encoded
and left-padded with `A` (value 0) to 8 characters:

```
expiryDays = (expiryDate - 2026-01-01) in days
value      = plan * 100000 + expiryDays
payload    = base32(value), left-padded with 'A' to 8 chars
```

Decoding: `plan = value // 100000`, `expiryDays = value % 100000`,
`expiryDate = 2026-01-01 + expiryDays`.

### Plans

| Code | Duration | Expiry used when issuing |
| ---- | -------- | ------------------------ |
| `1`  | 30 days  | issue date + 30 days |
| `2`  | 90 days  | issue date + 90 days |
| `6`  | 180 days (6 months — the standard / real license) | issue date + 180 days |
| `3`  | 365 days | issue date + 365 days |
| `9`  | lifetime | `2099-12-31` (never expires) |

`expiryDays` is always counted from 2026-01-01 (the epoch), so a
key issued on 2026-11-30 for 365 days expires 2027-11-30, which is
day 698 after the epoch. The app computes the epoch in UTC, so
daylight-saving time can never shift a day; the Python `date`
arithmetic above is the same calendar-day count.

## Device-bound keys — one key, ONE device (single-use)

A license key works on **ONE device only**. The bot generates the
key for a specific device id, and the checksum binds the key to
that device (see "Checksum" below): the app recomputes the checksum
with its OWN device id, so a key made for device A does **not**
activate on device B. Sharing a key with another device fails
validation with the message «این لایسنس برای دستگاه شما صادر نشده
است. از ربات یک لایسنس مخصوص دستگاه خود بگیرید.» — the key is real,
but it was issued for a different device (or is a pre-device-binding
legacy key); it is still REJECTED.

How the bot gets the device id: when the user taps «دریافت لایسنس
از ربات تلگرام» in the app, the button opens
`https://t.me/VPN5G_IRBOT?start=<deviceId>` — the device id arrives
in the `/start` payload. The License screen also shows the device id
(«شناسه دستگاه:» with a copy button) so the user can send it to the
bot directly. The bot MUST use that device id when it calls
`make_key(plan, device_id)`.

The bot records every issued key: key, plan, Telegram user id,
device id, issue date, expiry. It must NOT issue a second key for
the same device + plan while one is still valid, unless the user
explicitly renews. A key for a NEW device is a new key — the old
key simply does not work on the new device (nothing is invalidated).

**Legacy keys no longer activate.** Keys generated before device
binding (their checksum was computed WITHOUT a device id) fail the
device-bound check and are rejected with the "not issued for your
device" message. That includes the two old test keys
`TB-AAAA-JFU2-735D` (365-day) and `TB-AAAA-SKOB-3595` (6-month) —
they must be re-issued as device-bound keys for the user's own
device id. New device-bound test keys must be issued by the bot;
there is no device-independent test key any more.

Honest limit (unchanged): offline validation means the (obfuscated)
secret is inside the app, and a determined decompiler could recover
it. Device binding stops casual key SHARING (a shared key does not
work on another device); it does not stop a determined attacker
from forging a key for their own device if they recover the secret.
For 100% bot-only enforcement the app must check each key online
against the bot — a future step that needs a server URL.

## Checksum (FNV-1a 32-bit)

```
hash = 2166136261                    # 0x811c9dc5 (offset basis)
for each byte b of UTF-8(secret + payload + deviceId):
    hash = hash XOR b
    hash = (hash * 16777619) mod 2^32   # 0x01000193 (prime)
checksum = low 16 bits of hash, as 4 uppercase hex chars (zero-padded)
```

The checksum is **device-bound**: it is computed over
`secret + payload + deviceId`, where `deviceId` is the stable
per-device id (Android ID on phones, machine device ID on Windows,
stored-UUID fallback — the same id `TrialService.getDeviceId()` and
`LicenseService.deviceId()` return). The bot must generate the key
with the SAME device id it received from the deep link
(`t.me/VPN5G_IRBOT?start=<deviceId>`); the app recomputes the
checksum with its own device id. The legacy checksum (over
`secret + payload` only, no device) is still computed by the app,
but ONLY to recognise a real-but-legacy / other-device key so it can
show the specific "not issued for your device" message — a legacy
match is still REJECTED, never accepted.

The checksum uses a shared secret. The secret is held ONLY by the
Telegram bot (VPN5G_IRBOT) and is stored obfuscated inside the app
(`LicenseService._secret`) for offline validation — it is NOT
printed in this repo and must never be committed here. A single
mistyped character in the key breaks the checksum, so typos are
caught offline without any server round-trip.

Known FNV-1a 32-bit test vectors (use them to check your port):
`fnv1a('') = 0x811c9dc5`, `fnv1a('a') = 0xe40c292c`.

## How the app validates a key

`LicenseService.validate(key)` (in
`android/lib/services/license_service.dart`):

1. Normalise: uppercase, strip spaces/dashes, drop the `TB` prefix.
   Must leave exactly 12 characters.
2. Characters 1–8 must all be in the base32 alphabet; characters
   9–12 must all be hex.
3. Recompute the **device-bound** checksum from
   secret + payload + this device's id; it must match characters
   9–12. If it does not match, also compute the **legacy** checksum
   (secret + payload, no device): if THAT matches, the key is real
   but was issued for another device (or is a pre-device-binding
   legacy key) — reject it with the specific «این لایسنس برای
   دستگاه شما صادر نشده است. از ربات یک لایسنس مخصوص دستگاه خود
   بگیرید.» message. If neither matches, reject with the generic
   «کد اشتباه است» message.
4. Decode the payload to `(plan, expiryDays)`; the plan must be one
   of `1`, `2`, `6`, `3`, `9`.
5. Expiry: plan `9` (lifetime) never expires. Otherwise the expiry
   date must not be before today (dates compared at midnight).

`LicenseService.activate(key)` validates first and, only when valid
and not expired, stores the formatted key. `hasValidLicense()` reads
the stored key and validates it (including expiry). The app gate
(show the License screen when `hasValidLicense()` is false, else the
dashboard) is wired in `main.dart`.

## Generating a key (Telegram bot ONLY)

Keys are generated ONLY by the Telegram bot (VPN5G_IRBOT). The
generator code and the plain secret live in the bot's own private
config — they are NOT in this repo and must never be committed
here. The bot owner has the generator (a Python
`make_key(plan, device_id)` function implementing the same
device-bound FNV-1a + base32 scheme as the app — the device id is
REQUIRED; a key without it will not activate anywhere). The app
only validates keys; it never generates them.

If you are the bot owner and need the generator file, ask the
assistant for the private bot file — it is kept outside the repo.

## Free plan (30 minutes per day) + bot enforcement

Without a license, the user gets **30 minutes of free use per
calendar day** (local date), on the phone and on the computer
(`TrialService`, `android/lib/services/trial_service.dart`).
The 30 minutes are a WALL-CLOCK window: the countdown starts
the first time the app is opened without a license today and
keeps running even if the app is closed or the user leaves —
exiting does NOT pause it. The remaining time is shown as a
countdown banner on the dashboard (mm:ss), and tapping it opens
the License screen. When today's 30 minutes are used up, the
app locks (License screen, no way back without a license) until
tomorrow, and the user is notified: an in-app notification
("the free plan ended — the next 30 minutes arrive at
midnight") plus the same message on the License screen. The
window start is stored per day (`turkbot_trial_window_date` +
`turkbot_trial_window_start`): at midnight local time it resets
and a fresh 30 minutes begin.

**How it is enforced (two layers):**

1. **App (local daily timer):** the 30-minute daily allowance
   above. It is honest but limited: a purely local record CAN be
   erased by clearing app data, so clearing data would restart
   the local daily counter. The app cannot prevent that on its
   own (there is no app storage on Android/Windows that survives
   "Clear data"). Clearing data only resets the *free plan* on
   that device — it never creates a license.
2. **Bot (authority for licenses):** the app passes its stable
   device ID to the bot when the user taps
   «دریافت لایسنس از ربات تلگرام» — the button opens
   `https://t.me/VPN5G_IRBOT?start=<deviceId>` (URL-encoded;
   plain `https://t.me/VPN5G_IRBOT` when the ID is unavailable).
   The device ID is the Android ID on phones and the machine
   device ID on Windows; both survive clearing app data. **The
   bot must record the device ID (and the IP) when a license is
   requested, and issue each license for one device only.** The
   bot no longer enforces a one-time free trial — the free plan
   is daily and enforced locally. What the bot must still refuse
   is issuing a *paid* license key for free, or re-issuing a key
   to a different device.

So: the app enforces the 30-minute daily free plan locally and
hands the bot a stable device ID; the bot is the authority for
device-bound licenses. The bot should also record the device ID
when it issues a paid license, so a key cannot be re-issued for
free to the same device.

## Pricing (shown in the app, set by the bot)

The License screen shows a «تعرفه‌ها — قیمت از ربات» table with
the plans (۳۰ روزه، ۹۰ روزه، ۶ ماهه، ۱ ساله، دائمی) and a
«پیشنهاد» badge on the 6-month plan. **Prices are set by the bot,
not by the app.** The app reads them from a single const map,
`LicenseService.licensePrices` (plan code → display price). All
values are currently `'—'` ("ask the bot"); the app displays
«از ربات بپرسید» for those rows. Fill in real prices in that one
map when the user provides them — no price numbers are invented
anywhere in the app.

## How to issue a key to a user

1. The user pays / requests a license in the bot (VPN5G_IRBOT).
2. **Specify the device at purchase time (phone or computer).**
   The bot MUST state which device the key is for BEFORE issuing
   it, and get the user's confirmation — so the user never enters
   a key on the wrong device and gets «کد اشتباه است»:
   - If the user arrived via the deep link
     (`t.me/VPN5G_IRBOT?start=<deviceId>`), the bot takes the
     device id from the `/start` payload, tells the user «this key
     is for device X» and names the kind — an id like
     `TP1A.220624.014` is an **Android phone** (Build.ID), a
     Windows GUID is a **computer** — and asks for confirmation
     before generating the key. The app shows the same
     confirmation (device kind + id) before opening the bot.
   - If the user arrived without a `start` payload, the bot asks
     BEFORE payment: «phone or computer?» (two buttons) and then
     «copy the device id from the License screen of THAT device
     (copy button next to «شناسه دستگاه») and send it». No key
     without a device id.
   - When delivering the key, the bot states explicitly: «this key
     works ONLY on your **phone** (id ...) — it will NOT work on
     your computer; for the computer get a separate license from
     the computer» (or vice versa). The phone and the computer
     each need their own key.
   - Record the device KIND (phone/computer) next to the device id
     for every issued key, so the admin panel shows which device
     each key was issued for.
3. The bot takes the device id and calls
   `make_key(plan, device_id)`. A key is issued for THAT device
   only.
4. The bot sends the key to that user **privately** (one user, one
   key; never post keys in a group or a public channel). The key
   will not work on any other device.
5. The user opens TurkBot, taps «دریافت لایسنس از ربات تلگرام» if
   needed, types (or pastes) the key, and taps «فعال‌سازی».
6. The app validates offline (device-bound checksum) and, on
   success, stores the key and opens the dashboard. The key stays
   valid until its expiry date (lifetime keys never expire).

## Verified sample keys (generator self-test vectors)

These are the generator's self-test vectors for the FIXED test
device id `TEST-DEVICE-001`. They prove the Dart and Python
implementations agree (same payload, same device-bound checksum).
**They are NOT usable keys**: they are bound to the fake test
device id, so they will NOT activate on a real phone or computer.
A real key must be generated by the bot for the user's actual
device id.

Plan 6 (6 months / 180 days), issued 2026-11-30, expires
**2027-05-29** (the standard / real license), device
`TEST-DEVICE-001`:

```
TB-AAAA-SKOB-839C
```

Plan 3 (365 days), issued 2026-11-30, expires **2027-11-30**,
device `TEST-DEVICE-001`:

```
TB-AAAA-JFU2-74A4
```

Lifetime, device `TEST-DEVICE-001`:

```
TB-AAAA-4JJT-13FD
```

The same plan/date for a DIFFERENT device id gives a different
key (the payload is identical, only the checksum changes) — e.g.
plan 6, 2026-11-30, device `TEST-DEVICE-999` is `TB-AAAA-SKOB-5322`.
That is the device binding working: the key is valid on one device
only.

**Old test keys (no longer activate):** `TB-AAAA-JFU2-735D`
(365-day) and `TB-AAAA-SKOB-3595` (6-month) were generated before
device binding (legacy checksum, no device id). They fail the
device-bound check and are rejected with the "not issued for your
device" message. Do not use them; issue new device-bound keys
instead.
