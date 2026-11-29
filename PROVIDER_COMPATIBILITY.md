# Provider Compatibility Report

> وضعیت واقعی، نه وعده. `untested` یعنی هنوز با حساب واقعی تست نشده است.

| Provider | Website | Public API | WebView embed | Manual login | File upload | Status |
|---|---|---|---|---|---|---|
| Muse Meta | https://muse.ai/ | **No** | untested (may be blocked) | supported | untested | **Primary. Real website workspace; system-browser fallback.** |
| Grok | https://grok.com/ | No | untested | supported | untested | Fallback until tested |
| ChatGPT | https://chatgpt.com/ | Partial (API for some features) | untested | supported | untested | API ≠ full website workspace |
| Other / generic | — | No | untested | supported | untested | Per-provider check |

## Session isolation (2026-11-29)

Each account now opens in its own named, persistent browser profile
(`webview_all` `WebViewProfile`, AndroidX WebKit `MULTI_PROFILE` on
Android, WebView2 profiles on Windows): its own cookies,
localStorage, IndexedDB and cache. Two accounts of the same provider
are separate logins, and the login survives an app restart. The old
Chrome Custom Tab / shared-WebView flow used one cookie jar for all
accounts and is gone. If the device's System WebView does not support
named profiles, the app falls back to the shared WebView and shows a
banner saying so. Full audit and on-device test checklist:
`docs/PROFILE_TEST_REPORT.md`.

## محدودیت‌های دقیق

1. **Muse Meta has no public API.** There is no supported way to log in to
   several Muse accounts or run tasks in them from a third-party server.
   The only supported path is the real website in an isolated browser
   profile, with the user logging in manually.
2. **Embedded WebView may be blocked.** Providers can refuse framing
   (`X-Frame-Options` / CSP). The app must then open the system browser.
   This was **not** tested with a real account in this environment.
3. **A US cloud server does not change the IP or GPS of a local device.**
   Network routing and device location are separate.
4. **No provider login was tested here.** No real account credentials were
   available in this environment, and none are stored in this repo.

See also: `TEST_REPORT.md`.
