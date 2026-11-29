# Profile isolation — audit, fix and test report

Date: 2026-11-29. Commit: (see final delivery message).
Applies to: Android APK (Flutter) and Windows EXE (same Dart code).

## 1. Audit — why every account showed the same login

Traced flow: Dashboard tap → `openProvider()` → Chrome Custom Tab
(`flutter_custom_tabs.launchUrl`) or, as fallback, `WorkspaceScreen`
(webview_flutter default WebView).

Root cause, in one line: **one cookie jar for every account.**

- A Chrome Custom Tab shares Chrome's single cookie jar. Opening
  Muse account X and then Muse account N in Custom Tabs always shows
  the account that is logged in to Chrome — the app never had a
  second session, only a second `AgentAccount` record.
- The in-app fallback was no better: webview_flutter creates all
  WebViews on the app's single default store. Creating several
  `WebView` widgets does NOT isolate anything — they share the same
  cookies, localStorage, IndexedDB and cache.
- The old "one browser per account" workaround (Chrome / Kiwi /
  Firefox) only gave three shared jars, and the "خروج و ورود تازه"
  button called `WebViewCookieManager().clearCookies()`, which logs
  out of EVERY account in the shared store at once.

Nothing in the old code created a per-account storage boundary, so
no amount of UI work could have fixed it.

## 2. The fix — one named browser profile per account

Library: `webview_all 1.5.1` (pub.dev, actively maintained, used by
Wildfire IM, GodotHub, PiliPlus). It is API-compatible with
`webview_flutter` and adds named profiles. Verified from the
`webview_all_android 1.5.1` source (not from marketing copy):

- Creation: `WebViewProxyApi.pigeon_defaultConstructor(profileName)`
  checks the name rule `[A-Za-z0-9_-]{1,64}` and
  `WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)`,
  then calls **`WebViewCompat.setProfile(webView, "webview_all_" +
  profileName)`** on the fresh WebView (androidx.webkit:webkit:1.17.1).
- Management: `BrowserProfiles.java` uses
  **`ProfileStore.getInstance()`** — `getAllProfileNames()` and
  `deleteProfile("webview_all_" + name)` — with explicit
  busy / notFound / requiresRestart outcomes.
- So: yes, real AndroidX Multi-Profile via `ProfileStore` +
  `WebViewCompat.setProfile`, gated at runtime on `MULTI_PROFILE`.
  On Windows the same Dart API uses WebView2 profile options.

- `AgentAccount.profileName` — stable name `acc_<sanitized account id>`
  (1–64 ASCII letters/digits/`_`/`-`, the exact rule webview_all
  requires). A stable name reopens the same persistent store after
  an app restart.
- `ProfileBrowserService` — `namedProfilesSupported` (runtime
  capability check via `WebViewSession.getCapabilities()`),
  `openProfile(name)`, `deleteProfile(name)` via
  `WebViewProfileManager.requestDeletion`.
- `ProfileBrowserScreen` (replaces `WorkspaceScreen` and the Custom
  Tab default) — opens the account's profile, creates one session in
  it, and shows a full in-app browser: address bar, back/forward,
  refresh (fresh GET, never `reload()` — see the ERR_CACHE_MISS note
  in the code), home, loading progress, file download delegate
  (platform default), file upload via the engine's native picker,
  camera/microphone permission requests (granted only when the OS
  permission is granted), geo-spoof + user-extension JS injection,
  and login/redirect handling inside the app.
- Account management: add / edit / delete / open / switch are all
  wired to the profile. Deleting an account also deletes its profile
  store (other profiles untouched). "پاک کردن داده‌های این حساب"
  closes the session, closes the profile, deletes the store and
  reopens a fresh profile for that account only. "خروج از این حساب"
  clears only this profile's cookies and website data.
- External browsers (Chrome / Kiwi / Firefox) are now ONLY an
  explicit, clearly labeled "باز کردن در مرورگر خارجی" action
  (`openExternalForAccount`). The app never claims to control them:
  Android does not let an app read or write another browser's
  private cookies or login storage. On Windows the external Chrome
  launch still uses a dedicated `--profile-directory` per account.
- `webview_flutter` was removed; the whole app now runs on the one
  `webview_all` engine.

### ERR_CACHE_MISS regression (found on the user's phone, 2026-11-29)

The first profile build failed EVERY first load of muse.ai with
`net::ERR_CACHE_MISS`. Cause: `_freshLoad()` called `clearCache()`
before every `loadRequest()`. `clearCache()` is asynchronous, and
racing it with the load leaves a fresh named profile — whose cache
store is still cold — with no cache at all, so the navigation fails.
The auto-retry called the same `clearCache()` again, so it could
never succeed. Fix: never clear the cache before a load
(`loadRequest()` alone is already a fresh GET; cache clearing
belongs only to the logout / clear-data flows), and auto-retry a
cache-miss up to 3 times with a 500 ms delay. This applies to
Android and Windows alike (same Dart code).

## 3. Compatibility limits (honest)

- Android named profiles need a System WebView that supports
  `MULTI_PROFILE` (AndroidX WebKit feature, recent WebView versions).
  The app checks this at runtime. On a device whose WebView is too
  old, the screen falls back to the shared WebView and shows a gold
  banner saying the sessions are NOT isolated — it never pretends
  otherwise. Updating Android System WebView from the Play Store
  fixes that.
- Android minSdk is now 24 (webview_all requirement); the CI sets
  it on the scaffolded runner.
- Flutter 3.35.1 is now required in CI (webview_all 1.5.x needs
  Dart ^3.9.0 / Flutter >= 3.35.0). AGP pinned to 8.9.1 (the newer
  AndroidX libraries pulled in by webview_all require AGP >= 8.9.1).
- Windows: the same profile code runs on WebView2; the old
  "Null check operator" first-load bug is still guarded by the
  post-frame first load.
- Providers may block embedded WebViews for login (their own
  security policy). The app does not bypass that: the blocked view
  offers the official external-browser fallback. No provider login
  was tested by the assistant (no device, no real accounts) — see
  §5.

## 4. What the CI verified

- `flutter analyze` — clean (run in the Android workflow).
- `flutter test` — `android/test/profile_test.dart`, 11 tests:
  profile-name derivation and the 1–64 ASCII rule, two accounts
  getting different names, external-browser resolution (auto,
  override, legacy `webview` → Chrome, unknown → Chrome), provider
  URL resolution incl. custom-agent URLs.
- `flutter build apk --release` — green in GitHub Actions (the
  compile check for all Dart + Kotlin in the new engine).
- Backend tests unchanged (11/11 in CI).

## 5. On-device tests A–H — NOT yet run (needs the user's phone)

The assistant has no Android device and no real provider accounts,
so the login-level tests cannot be performed here. Run these on the
phone with the delivered APK and report back:

- **A.** Create account X, log in, close the app, reopen it → X
  must still be logged in.
- **B.** Create account N (same provider), log in to N → X and N
  must show different logins.
- **C.** Switch repeatedly between X and N → neither session may
  replace the other.
- **D.** Open X, use "پاک کردن داده‌های این حساب" → N must stay
  logged in.
- **E.** Delete X → N must keep working.
- **F.** Restart the app → all remaining sessions persist.
- **G.** Open an account → navigation stays inside the app (address
  bar, back/forward, refresh, home all in-app).
- **H.** Tap "باز کردن در مرورگر خارجی" → the external browser opens
  and is clearly labeled external; the app does not claim to control
  it.

If a test fails, send the exact step and what the screen showed
(and, for B/C, whether the AppBar subtitle says "پروفایل جدا" or
"مرورگر مشترک" — that tells us whether the device supports named
profiles at all).
