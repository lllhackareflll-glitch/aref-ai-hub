# TurkBot Remote Config — Online Prices + Promo Announcements

TurkBot is a local-first app with no backend server. To let the
Telegram bot (**VPN5G_IRBOT**) change prices and send promo messages
without rebuilding the app, two small JSON files live in the
**PUBLIC repo `turkbot-config`** (branch `main`). The config repo
is public on purpose — it holds only prices + announcements, no
code and no secrets — so the app can fetch them unauthenticated.
The main app repo (`aref-ai-hub`) stays private. The app fetches
them over the internet every time the relevant screen opens.

## The two files

### `prices.json` — online prices

Raw URL (what the app fetches):

```text
https://raw.githubusercontent.com/lllhackareflll-glitch/turkbot-config/main/prices.json
```

Format — plan code → price string (Persian digits + تومان).
`currency` and `updated` are informational only.

```json
{
  "1": "۱۵۰٬۰۰۰ تومان",
  "2": "۳۵۰٬۰۰۰ تومان",
  "6": "۶۰۰٬۰۰۰ تومان",
  "3": "۱٬۰۰۰٬۰۰۰ تومان",
  "9": "۲٬۵۰۰٬۰۰۰ تومان",
  "currency": "تومان",
  "updated": "2026-11-30"
}
```

Plan codes: `1` = 30 days, `2` = 90 days, `6` = 6 months (the
standard / recommended license), `3` = 1 year, `9` = lifetime.
All five keys must be present and non-empty — a partial file is
treated as broken and the app falls back to its hardcoded prices.

### `announcements.json` — one promo message

Raw URL (what the app fetches):

```text
https://raw.githubusercontent.com/lllhackareflll-glitch/turkbot-config/main/announcements.json
```

Format — a single active announcement. Empty `id` means "no
active announcement" and the app shows nothing.

```json
{
  "id": "promo-2026-12-01",
  "title": "تخفیف ویژه!",
  "body": "لایسنس ۶ ماهه این هفته با ۲۰٪ تخفیف — از ربات بگیرید.",
  "link": "https://t.me/VPN5G_IRBOT",
  "date": "2026-12-01"
}
```

- `id`: a unique id for this announcement (any string, e.g. a
  date + slug). Change it every time the message changes, or the
  app will treat it as the same announcement a user already
  dismissed.
- `title` / `body`: the text shown in the banner.
- `link`: optional — tapping the banner opens it in the external
  browser (usually the bot). Empty = tapping does nothing.
- `date`: informational (YYYY-MM-DD).

To clear the announcement, set every field back to `""`.

## How the app fetches them

Implemented in `android/lib/services/remote_config_service.dart`
(`http` package, already a dependency — no new package).

- **Prices** — fetched when the License screen opens
  (`fetchPrices()`). A cache-buster query (`?t=<milliseconds>`)
  is appended so GitHub's raw CDN does not serve a stale copy.
  6-second timeout.
- **Announcement** — fetched when the Dashboard loads
  (`fetchAnnouncement()`). Same cache-buster + timeout.
- **Never throws.** Both methods catch all errors.
- **Fallbacks:**
  - Prices: on any failure (no internet, timeout, HTTP error,
    bad JSON, missing plan) the hardcoded prices in
    `LicenseService.licensePrices` are used — they are kept
    identical to `prices.json`. The screen shows a small
    "آفلاین — قیمت ذخیره‌شده" note in that case, and
    "قیمت به‌روز" when the online values loaded.
  - Announcement: on any failure, or when `id` is empty, no
    banner is shown at all.
- **Dismiss:** the dashboard banner has a × button. Dismissing
  stores the announcement `id` in secure storage
  (`turkbot_announcement_dismissed`), so that exact announcement
  is never shown again on that device. A new `id` shows again.

## How the bot updates them

The bot updates the two files **in the GitHub repo** via the
GitHub Contents API. The app then picks the new values up
automatically (next time the License screen / Dashboard opens —
within seconds of the push, at most a few minutes for the CDN).

**The GitHub token lives ONLY in the bot's own config** (an
environment variable on the bot's server). It is never stored in
the app, never in the repo, and never sent to the app. The bot
needs a GitHub personal access token with `contents: write`
(Contents: Read and write) on the repo
`lllhackareflll-glitch/turkbot-config` — note the token must list
this repo in its scope (a token scoped only to `aref-ai-hub`
cannot write here).

Complete Python snippet for the bot (uses `requests`):

```python
import base64, json, os
import requests

OWNER = "lllhackareflll-glitch"
REPO = "turkbot-config"
BRANCH = "main"
TOKEN = os.environ["GITHUB_TOKEN"]  # bot config only — never in the app

def update_file(path, data, message):
    """Write `data` (a dict) as JSON to `path` in the repo."""
    url = f"https://api.github.com/repos/{OWNER}/{REPO}/contents/{path}"
    headers = {
        "Authorization": f"Bearer {TOKEN}",
        "Accept": "application/vnd.github+json",
    }
    # 1. Get the current file SHA (required to overwrite it).
    r = requests.get(url, headers=headers, params={"ref": BRANCH})
    r.raise_for_status()
    sha = r.json()["sha"]
    # 2. PUT the new content (base64-encoded JSON).
    content = base64.b64encode(
        json.dumps(data, ensure_ascii=False, indent=2).encode("utf-8")
    ).decode("ascii")
    r = requests.put(url, headers=headers, json={
        "message": message,
        "content": content,
        "sha": sha,
        "branch": BRANCH,
    })
    r.raise_for_status()
    return r.json()["commit"]["sha"]

# Change prices (values are the price strings shown in the app):
update_file("prices.json", {
    "1": "۱۵۰٬۰۰۰ تومان",
    "2": "۳۵۰٬۰۰۰ تومان",
    "6": "۶۰۰٬۰۰۰ تومان",
    "3": "۱٬۰۰۰٬۰۰۰ تومان",
    "9": "۲٬۵۰۰٬۰۰۰ تومان",
    "currency": "تومان",
    "updated": "2026-12-01",
}, "Update prices")

# Send a promo announcement (new id every time!):
update_file("announcements.json", {
    "id": "promo-2026-12-01",
    "title": "تخفیف ویژه!",
    "body": "لایسنس ۶ ماهه این هفته با ۲۰٪ تخفیف — از ربات بگیرید.",
    "link": "https://t.me/VPN5G_IRBOT",
    "date": "2026-12-01",
}, "New promo announcement")

# Clear the announcement:
update_file("announcements.json", {
    "id": "", "title": "", "body": "", "link": "", "date": "",
}, "Clear announcement")
```

Notes:

- The bot should keep the price values in its own config too
  (the prices it charges must match the prices the app shows).
  Change both together: update `prices.json` in the repo and the
  bot's own price list in the same step.
- Keep the hardcoded fallback prices in
  `LicenseService.licensePrices` in sync with `prices.json`
  whenever the approved prices change permanently (a small code
  change + rebuild). The fallback only matters when a device is
  offline; the online file is what users normally see.
- The raw CDN can cache for a few minutes even with the
  cache-buster; if a price change does not appear immediately,
  reopening the License screen a couple of minutes later picks
  it up.

## Honest limitation — in-app announcement, not push

The announcement is an **in-app banner**: it appears when the
user opens the app (the Dashboard fetches it on load). It does
**not** wake the phone or pop up while the app is closed.

True background push notifications (a notification that arrives
while the app is closed, on phone and on Windows) need Firebase
Cloud Messaging (FCM) + a server that sends the message — the
bot would call FCM, and the app would need the Firebase SDK and
a device-token registration flow. That is **not implemented
here**. It is a separate, larger step: add Firebase to the
Flutter app, register each device's FCM token (send it to the
bot when the user opens the app), and have the bot send to
those tokens via the FCM API. If the user wants that later,
that is the next piece of work.
