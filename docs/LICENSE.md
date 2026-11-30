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

## Checksum (FNV-1a 32-bit)

```
hash = 2166136261                    # 0x811c9dc5 (offset basis)
for each byte b of UTF-8(secret + payload):
    hash = hash XOR b
    hash = (hash * 16777619) mod 2^32   # 0x01000193 (prime)
checksum = low 16 bits of hash, as 4 uppercase hex chars (zero-padded)
```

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
3. Recompute the checksum from the secret + payload; it must match
   characters 9–12.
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
here. The bot owner has the generator (a Python `make_key(plan)`
function implementing the same FNV-1a + base32 scheme as the app).
The app only validates keys; it never generates them.

If you are the bot owner and need the generator file, ask the
assistant for the private bot file — it is kept outside the repo.

## Free trial (5 minutes, one per device) + bot enforcement

A new user gets **5 minutes of free use** from the first launch
without a license, on the phone and on the computer
(`TrialService`, `android/lib/services/trial_service.dart`).
The trial start time is recorded in secure storage
(`turkbot_trial_start`) the first time the app runs without a
license; the 5-minute timer runs from that moment and does not
reset on app restart. After the 5 minutes the app locks and the
License screen appears. A countdown banner on the dashboard shows
the remaining time (mm:ss); tapping it opens the License screen.

**One trial per device — how it is enforced (two layers):**

1. **App (local timer):** the 5-minute timer above. It is honest
   but limited: a purely local record CAN be erased by clearing
   app data, so clearing data would restart the local 5-minute
   timer. The app cannot prevent that on its own (there is no
   app storage on Android/Windows that survives "Clear data").
2. **Bot (authority):** the app passes its stable device ID to
   the bot when the user taps «دریافت لایسنس از ربات تلگرام» —
   the button opens
   `https://t.me/VPN5G_IRBOT?start=<deviceId>` (URL-encoded;
   plain `https://t.me/VPN5G_IRBOT` when the ID is unavailable).
   The device ID is the Android ID on phones and the machine
   device ID on Windows; both survive clearing app data. **The
   bot must record the device ID (and the IP) when a trial or a
   license is requested and refuse a second free trial / free
   license for the same device (and the same IP).** That is what
   makes "one free trial per device, clearing data does not help"
   true: even if the local timer restarts, the bot will not issue
   another free license to the same device.

So: the app enforces the 5-minute timer locally and hands the bot
a stable device ID; the bot is the authority that refuses
duplicates. The bot should also record the device ID when it
issues a paid license, so a key cannot be re-issued for free to
the same device.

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
2. The bot picks the plan the user bought and calls `make_key(plan)`.
3. The bot sends the key to that user **privately** (one user, one
   key; never post keys in a group or a public channel).
4. The user opens TurkBot, taps «دریافت لایسنس از ربات تلگرام» if
   needed, types (or pastes) the key, and taps «فعال‌سازی».
5. The app validates offline and, on success, stores the key and
   opens the dashboard. The key stays valid until its expiry date
   (lifetime keys never expire).

## Verified sample keys

Plan 3 (365 days), issued 2026-11-30, expires **2027-11-30**:

```
TB-AAAA-JFU2-735D
```

Plan 6 (6 months / 180 days), issued 2026-11-30, expires
**2027-05-29** (the standard / real license):

```
TB-AAAA-SKOB-3595
```

Both were generated by the Python code above and verified to pass
the app's own validation logic (correct plan and expiry; correctly
rejected after that date; a tampered key fails the checksum).
Use them only for testing — do not publish them as real licenses.
