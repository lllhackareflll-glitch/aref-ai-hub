import 'package:flutter/foundation.dart';
import 'home_overlay_screen.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import '../services/file_selector_type.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';
import '../models/account.dart';
import '../services/api_client.dart';
import '../services/browser_launcher.dart';
import '../services/extension_service.dart';
import '../services/geo_spoof_service.dart';
import '../services/notification_service.dart';
import '../services/profile_browser_service.dart';
import '../services/safe_decode.dart';
import '../services/thread_service.dart';
import '../services/provider_urls.dart';
import '../services/vpn_guard_service.dart';
import '../services/web_notification_bridge.dart';
import '../services/pip_service.dart';
import '../services/proxy_service.dart';
import '../services/web_context_menu.dart';
import '../services/workspace_capture_service.dart';
import '../widgets/agent_lock_gate.dart';
import '../widgets/official_login_notice.dart';
import '../widgets/background_sync_host.dart';
import '../widgets/loading_page.dart';
import '../services/unread_detector.dart';
import '../services/secretary_service.dart';
import '../services/bg_sync_diagnostics.dart';

/// No user-agent override (D20): the app used to send a hard-coded
/// `Chrome/131.0.0.0` + `Pixel 8` UA while "pretending to be a
/// regular browser tab" — a stale UA is fingerprintable and is
/// exactly the bot-like behaviour the user banned for accounts.
/// The platform WebView's own UA is used instead.
/// GATE: verify on the real device (D11) that muse.ai / grok.com /
/// chatgpt.com accept the default embedded UA before shipping
/// this — if a service refuses it, the fallback is a UA read from
/// the actual WebView version at runtime, never another fixed
/// string.
///
/// ONE exception (§17, WhatsApp Web): an account with
/// `desktopMode` on — or any account whose site IS
/// `web.whatsapp.com` — gets the desktop Chrome UA below.
/// WhatsApp Web redirects a mobile UA to the app-download page
/// and never shows its QR login, so without this the login is
/// unreachable. Every other account keeps the platform UA (D20).

/// Blocks WebRTC peer connections in every page the in-app browser
/// loads, so a site cannot discover the device's real IP through
/// ICE candidates (the classic WebRTC IP leak).
///
/// The app does NOT create a VPN: the IP itself comes from the
/// device's network / VPN. This only stops the page from asking the
/// browser for the real IP. Trade-off: voice/video calls inside the
/// browser will not work while this is on — that is the price of
/// not leaking the IP. It is injected on every page load, before
/// the geo spoof and the user's extensions.
const _webRtcBlockJs = '''
(function(){
  // defineProperty, not plain assignment (1.1.63): assignment
  // silently fails on the non-writable window properties in
  // some WebViews, leaving the real-IP leak open.
  ['RTCPeerConnection','webkitRTCPeerConnection','mozRTCPeerConnection',
   'RTCSessionDescription','RTCIceCandidate'].forEach(function(k){
    try {
      Object.defineProperty(window, k, {value: undefined, writable: false, configurable: false});
    } catch (e) {
      try { window[k] = undefined; } catch (e2) {}
    }
  });
  window.__turkbotWebRtcBlocked = true;
})();
''';

/// Desktop Chrome user agent, applied ONLY when
/// [AgentAccount.needsDesktopUserAgent] is true (desktop mode on,
/// or the site is web.whatsapp.com — §17). A fixed string, used
/// for one named purpose (the WhatsApp QR login), not a blanket
/// override: D20 still applies to every other account.
const _desktopUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

/// The real in-app browser — one isolated profile per account.
///
/// Every account opens in its own named, persistent browser profile
/// (webview_all `WebViewProfile`, AndroidX WebKit MULTI_PROFILE):
/// its own cookies, localStorage, IndexedDB and cache. Account X
/// and account N of the same provider stay separate logins, and the
/// login survives an app restart because the profile is reopened by
/// its stable name.
///
/// This replaces the old WorkspaceScreen + Chrome Custom Tab flow,
/// whose single shared cookie jar showed the same logged-in account
/// for every account. Multiple WebView widgets were never the fix —
/// they shared the same store. Profiles are.
///
/// When the device's System WebView does not support named profiles,
/// the screen falls back to the shared WebView and says so in a
/// banner — it never pretends the sessions are isolated when they
/// are not.
///
/// ERR_CACHE_MISS — root cause found 2026-11-29 (supersedes the
/// earlier clearCache theory, which the 6291d08 build proved wrong:
/// removing clearCache() and retrying 3 times did NOT fix it).
///
/// The real cause was the APK missing the INTERNET permission.
/// Flutter 3.35's Android template manifest has NO permission lines
/// at all, and the CI step that was supposed to add them anchored
/// its insert on the INTERNET line itself — a line that never
/// exists — so it silently added nothing, build after build. Without
/// INTERNET, Android forces the WebView into cache-only mode
/// (setBlockNetworkLoads defaults to true), so EVERY first load
/// fails with net::ERR_CACHE_MISS: the cache is empty and the
/// network is never tried. External Chrome worked because Chrome
/// has its own INTERNET permission. Fixed in CI (the permissions
/// step now anchors on the <manifest> tag and fails the build if
/// INTERNET is absent) — see docs/PROFILE_TEST_REPORT.md.
///
/// What this screen still guarantees: loadRequest() alone is a
/// fresh GET — never reload() (which replays the last navigation
/// and causes ERR_CACHE_MISS on POST pages such as login
/// redirects), and the cache is never cleared before a load. A
/// cache-miss is auto-retried up to 3 times with a short delay.
class ProfileBrowserScreen extends StatefulWidget {
  final AgentAccount account;
  /// A message the user just sent in the agent chat. When the site
  /// finishes loading, it is pre-filled into the site's chat box
  /// (the user still taps the site's own Send button — the app
  /// never submits for them).
  final String? initialMessage;

  /// §2 — conference auto-send (user override 2026-11-30 19:11):
  /// when true, this workspace was opened BY the conference flow
  /// (the user tapped send in the conference room): after the
  /// message is pre-filled, the app waits a short human-like
  /// delay and clicks the site's own Send button, then pops with
  /// 'auto-sent' / 'auto-failed' so the conference can show the
  /// per-member status. False everywhere else — the single-agent
  /// chat NEVER auto-sends; there the user taps Send on the site.
  final bool autoSend;

  const ProfileBrowserScreen({
    super.key,
    required this.account,
    this.initialMessage,
    this.autoSend = false,
  });
  @override
  State<ProfileBrowserScreen> createState() => _ProfileBrowserScreenState();
}

class _ProfileBrowserScreenState extends State<ProfileBrowserScreen>
    with WidgetsBindingObserver {
  WebViewProfile? _profile;
  WebViewSession? _session;
  WebViewController? _controller;
  bool _initializing = true;
  bool _profileMode = false;

  /// Real exit country/IP as seen through this WebView's own
  /// route (1.1.58), fetched in-page so proxy/VPN routing is
  /// reflected. Null until checked.
  String? _exitInfo;
  String? _autoGeoCountry;

  /// Exit country via the Dart HTTP stack (auto-vpn lookup).
  /// The header label must reflect the WEBVIEW's real exit
  /// (in-page fetch); when the two disagree, traffic is split
  /// (e.g. proxy override / per-app VPN) and we say so (1.1.63).
  String? _dartExitCc;
  bool _geoResynced = false;
  Timer? _geoRecheckTimer;
  bool _exitChecked = false;
  String? _exitCheckedHost;
  bool _blocked = false;
  /// True when the page was blocked by the VPN kill switch (never
  /// got a controller). Retry must re-run [_init] (which re-checks
  /// the VPN) instead of loading a URL.
  bool _vpnBlocked = false;
  String _errorText = '';
  bool _loading = true;
  /// Load watchdog: a page load that never finishes (hung
  /// connection, stalled server) must NOT spin the loader forever.
  /// Armed on every page start; if onPageFinished has not fired
  /// within [_loadTimeout], the spinner is hidden anyway and the
  /// user can see and use whatever already loaded. The page keeps
  /// loading in the background — this only unblocks the UI.
  Timer? _loadTimer;
  static const _loadTimeout = Duration(seconds: 30);
  bool _canGoBack = false;
  bool _canGoForward = false;
  int _cacheMissRetries = 0;
  String _retryUrl = '';
  String _injectJs = '';
  final _urlFieldController = TextEditingController();
  final _urlFieldFocus = FocusNode();
  /// A message from the agent chat waiting to be pre-filled into
  /// the site's chat box. Cleared once the delayed retries are
  /// done, so a stale message can never fill a later page.
  String? _pendingPrefill;
  bool _prefillRetryScheduled = false;
  /// Mid-session VPN re-check (D6): the kill switch used to be
  /// checked once at open and never again.
  Timer? _vpnRecheckTimer;
  /// Explicit user override for the fail-closed IP check (D6):
  /// "continue without IP verification". Never set silently.
  bool _vpnOverride = false;
  /// Pre-fill retries (L12): retried on every page finish plus
  /// every 5s until placed or ~30s, instead of twice and then
  /// silently lost.
  Timer? _prefillTimer;
  int _prefillAttempts = 0;
  /// 1.1.55 WhatsApp Web unread watcher: while this workspace
  /// is open (app running, even minimized on Windows) poll the
  /// page title unread count — WhatsApp Web sets "(3) WhatsApp"
  /// — and raise a notification (toast + sound) on an increase.
  Timer? _whatsappUnreadTimer;

  /// §1: the URL the one-time capture already ran for. The
  /// enter-capture fires once per page (onPageFinished), not on
  /// every reload of the same chat.
  String? _captureDoneForUrl;

  /// §2: the result the auto-send flow reports to the conference
  /// ('auto-sent' / 'auto-failed'). Null = the user left manually
  /// (or auto-send is off) — the pop result stays 'home'.
  String? _autoSendResult;

  /// §2: the auto-send flow must never run twice for one page
  /// (onPageFinished can fire again after a redirect).
  bool _autoSendRunning = false;

  String get _url =>
      _resolvedUrl ?? providerUrlFor(widget.account);

  /// Finding 56: a URL the user typed in the "enter the site
  /// address" dialog, used when the provider has no known URL.
  String? _resolvedUrl;

  /// Finding 56: ask the user for the site's address instead of
  /// dead-ending with NO_URL. Returns the typed URL, or null
  /// when the user cancels.
  Future<String?> _askForSiteUrl() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final controller = TextEditingController();
    String? error;
    final url = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('آدرس سایت این ارائه‌دهنده را وارد کنید'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'برای این ارائه‌دهنده آدرسی ثبت نشده است. آدرس وب‌سایتش را وارد کنید تا در همین‌جا باز شود.',
                  style: TextStyle(color: Colors.grey, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'آدرس وب‌سایت',
                    hintText: 'https://example.com',
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!,
                      style: const TextStyle(color: Colors.red)),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('لغو'),
              ),
              ElevatedButton(
                onPressed: () {
                  final u = controller.text.trim();
                  if (!u.startsWith('https://')) {
                    setDialogState(() => error =
                        'آدرس باید با https:// شروع شود و متعلق به ارائه‌دهنده باشد');
                    return;
                  }
                  Navigator.pop(ctx, u);
                },
                child: const Text('ذخیره و باز کردن'),
              ),
            ],
          ),
        ),
      ),
    );
    return url;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _urlFieldController.text = _url;
    _pendingPrefill = widget.initialMessage;
    // Foreground owns this account's web session while open;
    // the hidden background view suspends so WhatsApp's
    // single-active-window rule cannot park either view on
    // the "open in another window" screen (1.1.57).
    BackgroundSyncHost.foregroundOpened(widget.account.id);
    // VPN server change -> re-sync geo automatically (1.1.59).
    if (widget.account.effectiveGeoPreset == 'auto-vpn') {
      _geoRecheckTimer =
          Timer.periodic(const Duration(seconds: 60), (_) async {
        final before = _autoGeoCountry;
        _exitChecked = false;
        await _applyRuntimeSettings();
        if (before != null &&
            _autoGeoCountry != null &&
            before != _autoGeoCountry) {
          // Country changed: reload so overrides apply from
          // page start with the new country.
          try {
            await _controller?.reload();
          } catch (_) {}
        }
      });
    }
    _applyTunnelRouting();
    _init();
    _startWhatsappUnreadWatcher();
  }

  /// Finding 39: geo/WebRTC settings changed while the browser is
  /// open (e.g. in Settings) must apply without reopening the
  /// browser. Re-reads the settings and re-injects on resume.
  bool _appResumed = true;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (!_appResumed) {
      // Rule 3: background = incoming must notify; the
      // open-chat suppression ends when he leaves the app.
      WebNotificationBridge.clearOpenChat(widget.account.id);
    }
    if (state == AppLifecycleState.resumed) {
      _applyRuntimeSettings();
    }
  }

  @override
  void dispose() {
    BackgroundSyncHost.foregroundClosed(widget.account.id);
    WebNotificationBridge.clearOpenChat(widget.account.id);
    WidgetsBinding.instance.removeObserver(this);
    _clearLoadTimer();
    _vpnRecheckTimer?.cancel();
    _prefillTimer?.cancel();
    _whatsappUnreadTimer?.cancel();
    _geoRecheckTimer?.cancel();
    _urlFieldController.dispose();
    _urlFieldFocus.dispose();
    // Remove the widget first, then close the session, then the
    // profile — in that order (see webview_all docs). The profile's
    // store stays on disk; only this screen's live session closes.
    final session = _session;
    final profile = _profile;
    _session = null;
    _profile = null;
    _controller = null;
    session?.close().then((_) => profile?.close());
    super.dispose();
  }

  /// Finding 39: the geo-spoof / WebRTC-block JS, extracted from
  /// [_init] so it can be re-applied on the LIVE controller
  /// whenever settings change (resume, or after navigation —
  /// [_injectCustomJs] re-injects [_injectJs] on every page
  /// start/finish). [_init] calls it once at startup as today.
  Future<void> _applyRuntimeSettings() async {
    try {
      final global = await GeoSpoofStore().load();
      // Per-account location wins (e.g. WhatsApp set to 'off' so
      // the site sees the real location and its country picker
      // defaults to the user's own country, not America); a null
      // preset falls back to the global setting.
      var geo =
          GeoSpoofSettings.effectiveFor(widget.account.effectiveGeoPreset, global);
      if (widget.account.effectiveGeoPreset == 'auto-vpn') {
        // Auto-sync with the VPN exit (1.1.59): detect the exit
        // country/city/timezone and spoof exactly that. When
        // detection fails, fall back to the global setting and
        // say so in the exit line instead of pretending.
        final info = await VpnGuardService().fetchIpInfo();
        if (info != null) {
          geo = GeoSpoofSettings.fromExit(
            countryCode: info.countryCode,
            latitude: info.latitude,
            longitude: info.longitude,
            timezone: info.timezone,
          );
          _autoGeoCountry = info.countryCode;
          _dartExitCc = info.countryCode;
          // Do NOT set _exitInfo here: that label is the
          // WebView's own verified exit (in-page fetch in
          // _checkExitIp), not the Dart stack's route.
        }
      }
      _injectJs = [
        // Web Notification bridge (1.1.64): always on, so sites
        // like WhatsApp Web see notification permission granted
        // and their notifications reach the OS through TurkBot.
        WebNotificationBridge.js,
        WebContextMenu.js,
        // WebRTC leak block whenever geo spoof is ON for this
        // app (tick on), never when off (tick off = real values).
        if (widget.account.blockWebRtc || geo.enabled) _webRtcBlockJs,
        if (geo.enabled) geo.toJs(),
      ].join('\n');
    } catch (_) {
      _injectJs = [
          WebNotificationBridge.js,
          if (widget.account.blockWebRtc) _webRtcBlockJs,
        ].join('\n');
    }
    // Re-inject on the live controller when there is one.
    await _registerDocumentStartScript(_controller);
    await _injectCustomJs();
  }

  /// Register geo/WebRTC overrides as a DOCUMENT-START user
  /// script (1.1.63): runJavaScript on page-started/finished
  /// races the page's own scripts — Google Flow read the real
  /// timezone/language/WebRTC before our late injection landed.
  /// A document-start script runs before page scripts on EVERY
  /// navigation/redirect. Falls back silently to the
  /// page-started/finished injection where unsupported.
  Future<void> _registerDocumentStartScript(
      WebViewController? controller) async {
    if (controller == null) return;
    final source =
        _injectJs.isEmpty ? WebNotificationBridge.js : _injectJs;
    try {
      await controller.removeAllUserScripts();
      await controller.tryAddUserScript(WebViewUserScript(
        source: source,
        injectionTime: WebViewUserScriptInjectionTime.documentStart,
        forMainFrameOnly: false,
      ));
    } catch (_) {}
  }

  /// Per-section VPN tick routing (1.1.66). Android WebView
  /// proxy override is app-wide (androidx ProxyController), so
  /// the foreground section drives it: bypass section clears
  /// the override (direct), tunnel section re-applies the
  /// stored VPN proxy. Background views share the current
  /// app-wide setting. Windows WebView2 uses one environment
  /// per process, so per-section routing split is not possible
  /// there; the tick still removes the VPN gate + geo spoof.
  Future<void> _applyTunnelRouting() async {
    if (!Platform.isAndroid) return;
    try {
      if (widget.account.useVpnTunnel) {
        await ProxyService.applyToAndroidWebView();
      } else {
        await ProxyService.clearAndroidWebViewProxy();
      }
    } catch (_) {}
  }

  Future<void> _init() async {
    // Finding 38: re-initialising (e.g. returning from the login
    // flow via Retry) restarts the pre-fill budget.
    _resetPrefillBudget();
    setState(() {
      _initializing = true;
      _blocked = false;
      _vpnBlocked = false;
      _errorText = '';
      _loading = true;
      _controller = null;
      _session = null;
      _profile = null;
      _profileMode = false;
    });
    // An account with no website (e.g. an API-only provider) has
    // nothing to load — show a plain message instead of opening a
    // blank page or an error. The add dialogs no longer offer such
    // providers, but an old or imported account could still lack
    // a URL.
    //
    // Finding 56: never dead-end with NO_URL — when the provider
    // has no known URL and the user never typed one, ASK for the
    // site's address and store it on the account.
    if (_url.isEmpty) {
      final typed = await _askForSiteUrl();
      if (typed == null || typed.isEmpty) {
        if (mounted) {
          setState(() {
            _initializing = false;
            _blocked = true;
            _loading = false;
            _errorText = 'NO_URL';
          });
        }
        return;
      }
      _resolvedUrl = typed;
      await ApiClient()
          .saveAccount(widget.account.copyWith(websiteUrl: typed));
      if (!mounted) return;
    }
    // Load the user's geo spoof once, so every page load injects
    // it (WebView only — external browsers cannot be scripted).
    // The WebRTC block is always first: it must run before any page
    // script can open a peer connection and leak the real IP.
    // Extensions are NOT baked in here anymore (D7): they are
    // injected per page in _injectCustomJs, scoped to the page URL
    // and never on login/credential pages.
    // Finding 39: _applyRuntimeSettings builds [_injectJs] and
    // re-injects it on the live controller.
    await _applyRuntimeSettings();
    // If the platform WebView itself is unusable (WebView2 missing
    // or broken on Windows), do NOT create a controller — creating
    // one crashes the whole app with "Null check operator used on a
    // null value". Show the blocked view with the WebView2 message
    // instead, so the user can install it and retry.
    if (!await ProfileBrowserService.webViewAvailable) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _blocked = true;
          _loading = false;
          _errorText = 'WebView2 missing';
        });
      }
      return;
    }
    // VPN kill switch: when this account is marked "only with VPN",
    // the page must NEVER load without one — not even once — so the
    // real IP / location can never leak. The check runs BEFORE any
    // controller is created and before any URL loads. If the VPN is
    // off, the blocked screen shows and Retry re-runs this whole
    // init (which re-checks the VPN).
    if (widget.account.effectiveRequireVpn &&
        widget.account.useVpnTunnel &&
        !_vpnOverride) {
      bool vpnOk = false;
      try {
        vpnOk = await VpnGuardService()
            .isVpnActive()
            .timeout(const Duration(seconds: 20));
      } catch (_) {
        vpnOk = false;
      }
      if (!vpnOk) {
        if (mounted) {
          setState(() {
            _initializing = false;
            _blocked = true;
            _vpnBlocked = true;
            _loading = false;
            _errorText = 'VPN_REQUIRED';
          });
        }
        return;
      }
    }
    WebViewController? controller;
    try {
      // Try the isolated profile first. Every step has a timeout: a
      // hung profile or session must fall back to the shared WebView
      // instead of spinning forever (that is how email login got
      // stuck — the screen never left the loading spinner).
      if (await ProfileBrowserService.namedProfilesSupported) {
        final profile =
            await ProfileBrowserService.openProfile(widget.account.profileName);
        if (profile != null) {
          WebViewSession? session;
          try {
            session = await profile
                .createSession(onPermissionRequest: _onPermissionRequest)
                .timeout(const Duration(seconds: 20));
          } catch (_) {
            session = null;
          }
          if (session != null) {
            _profile = profile;
            _session = session;
            controller = session.controller;
            _profileMode = true;
          } else {
            await profile.close();
          }
        }
      }
      // Fallback: the shared WebView (one store for the whole app).
      // The banner in build() says so plainly.
      controller ??= WebViewController(
          onPermissionRequest: _onPermissionRequest);
      await _configure(controller);
      if (!mounted) return;
      setState(() {
        _controller = controller;
        _initializing = false;
      });
      // First load waits until the WebViewWidget is mounted. On Windows
      // the WebView2 platform controller does not exist before that, and
      // calling loadRequest earlier throws
      // "Null check operator used on a null value".
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _freshLoad();
      });
      _startVpnRecheck();
    } catch (e) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _blocked = true;
          _loading = false;
          _errorText = e.toString();
        });
      }
    }
  }

  /// Mid-session VPN re-check (D6): the kill switch used to be
  /// checked once at open and never again.
  /// (The field is declared once near the top of this State;
  /// a duplicate declaration here broke the build.)
  /// Finding 40: grace/debounce — consecutive confirmed failures
  /// before the page is blocked.
  int _vpnFailCount = 0;
  /// Finding 40: non-blocking "checking VPN…" banner state.
  bool _vpnChecking = false;

  /// Re-check the VPN every 60s while a VPN-gated account is open
  /// (D6). Finding 40: a failed re-check does NOT block at once —
  /// the banner "در حال بررسی VPN…" shows and the check repeats
  /// after 10s; the page blocks only after 2 consecutive confirmed
  /// failures. An "unknown" result (Android transport fast-fail,
  /// or every IP lookup failing) retries in 5s and never counts
  /// as a failure. The VPN lock is not weakened: a confirmed
  /// failure still blocks.
  void _startVpnRecheck() {
    _vpnRecheckTimer?.cancel();
    if (!widget.account.effectiveRequireVpn || !widget.account.useVpnTunnel) return;
    _scheduleVpnRecheck(const Duration(seconds: 60));
  }

  void _scheduleVpnRecheck(Duration after) {
    _vpnRecheckTimer?.cancel();
    _vpnRecheckTimer = Timer(after, _recheckVpnOnce);
  }

  Future<void> _recheckVpnOnce() async {
    if (!mounted || _blocked || _vpnOverride) return;
    VpnCheck check;
    try {
      check = await VpnGuardService()
          .checkVpn()
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      check = VpnCheck.unknown;
    }
    if (!mounted) return;
    if (check == VpnCheck.ok) {
      _vpnFailCount = 0;
      if (_vpnChecking) setState(() => _vpnChecking = false);
      _scheduleVpnRecheck(const Duration(seconds: 60));
      return;
    }
    if (check == VpnCheck.unknown) {
      // Not a confirmed failure: keep the page, show the
      // checking banner, retry in 5s.
      if (mounted) setState(() => _vpnChecking = true);
      _scheduleVpnRecheck(const Duration(seconds: 5));
      return;
    }
    // Confirmed failure: one grace re-check after 10s; block
    // only after 2 consecutive failures.
    _vpnFailCount++;
    if (_vpnFailCount < 2) {
      if (mounted) setState(() => _vpnChecking = true);
      _scheduleVpnRecheck(const Duration(seconds: 10));
      return;
    }
    _vpnFailCount = 0;
    setState(() {
      _vpnChecking = false;
      _blocked = true;
      _vpnBlocked = true;
      _loading = false;
      _errorText = 'VPN_REQUIRED';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text(
              'فیلترشکن قطع شد — این حساب متوقف شد تا آی‌پی لو نرود.')),
    );
  }

  Future<void> _configure(WebViewController controller) async {
    // The whole platform setup gets ONE 10s budget: a wedged
    // WebView2 (setJavaScriptMode / setUserAgent / delegates /
    // capabilities) must not leave _initializing=true forever.
    // A timeout throws into _init's catch, which shows the
    // blocked view instead of a spinner. The 30s load watchdog
    // and the spinner-only-during-init rule are untouched.
    await _configureInner(controller).timeout(const Duration(seconds: 10));
  }

  Future<void> _configureInner(WebViewController controller) async {
    // Mic/camera OS permission up front for messenger webs,
    // so the site's mic button finds a device (1.1.71:
    // «میکروفون پیدا نشد» in every web).
    try {
      if (await Permission.microphone.status.isDenied) {
        await Permission.microphone.request();
      }
      if (await Permission.camera.status.isDenied) {
        await Permission.camera.request();
      }
    } catch (_) {}
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await WebNotificationBridge.attach(controller,
        accountId: widget.account.id,
        accountName: widget.account.displayName);
    await WebContextMenu.attach(controller,
        contextOf: () => context,
        openInternal: (url) async {
          await controller.loadRequest(Uri.parse(url));
        });
    // Before first load: document-start geo/WebRTC overrides.
    await _registerDocumentStartScript(controller);
    // Desktop UA (§17, WhatsApp Web): only for accounts that
    // opted into desktop mode, or whose site IS web.whatsapp.com
    // — its QR login never appears under a mobile UA. Everything
    // else keeps the platform WebView's own UA (D20). A failure
    // to set it is not fatal: the page loads with the platform
    // UA instead of the screen failing.
    if (AgentAccount.needsDesktopUserAgent(
        desktopMode: widget.account.desktopMode,
        desktopModeSet: widget.account.desktopModeSet, url: _url)) {
      try {
        await controller.setUserAgent(_desktopUserAgent);
      } catch (_) {}
    }
    await controller.setNavigationDelegate(NavigationDelegate(
      onProgress: (p) {
        if (mounted) setState(() {});
      },
      onPageStarted: (_) {
        if (mounted) setState(() => _loading = true);
        _armLoadTimer();
        _injectCustomJs();
      },
      onPageFinished: (url) {
        _checkExitIp();
        // Region-lock page despite a foreign exit IP (1.1.63):
        // Google also pins country by the signed-in account's
        // home region + old region cookies, which no IP/JS
        // spoof can change. Say that plainly instead of letting
        // the user think Geo Spoof is fake.
        if (url.contains('/unsupported')) {
          _exitChecked = false;
          _checkExitIp();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                duration: Duration(seconds: 8),
                content: Text(
                    'خروجی خارجی است ولی سایت کشور را قبول نمی‌کند: کوکی قدیمی منطقه یا منطقهٔ حساب گوگل علت است. با فیلترشکن روشن صفحه را دوباره بارگذاری کن؛ اگر باز هم نشد، حساب گوگل دیگری که با همان VPN ساخته شده لازم است.'),
              ),
            );
          }
        }
        // The page is finished: hide the loader NOW. The address
        // bar + back/forward state are secondary — they used to be
        // awaited here (currentUrl, canGoBack, canGoForward, each
        // up to 10s, sequential), so a slow WebView kept the
        // progress bar up for up to 30s AFTER the page already
        // loaded. Now they refresh in the background instead.
        _injectCustomJs();
        // Finding 38: a finished page restarts the pre-fill
        // budget (login redirect chains land on a new page).
        _resetPrefillBudget();
        if (widget.autoSend) {
          // §2: the conference opened this workspace to send —
          // the auto-send flow drives pre-fill + click itself
          // (the normal _tryPrefill path must not run: its
          // success SnackBar tells the user to tap Send, which
          // the flow is about to do for them).
          unawaited(_autoSendFlow());
        } else {
          _tryPrefill();
          // §1: one-time read of the chat once the page has
          // settled — a single attempt per URL, not the 5s
          // pre-fill retry loop.
          unawaited(_captureAfterLoad());
        }
        if (!mounted) return;
        _clearLoadTimer();
        setState(() => _loading = false);
        unawaited(_refreshNavState(controller));
      },
      onUrlChange: (change) {
        final url = change.url;
        if (url != null && url.isNotEmpty && !_urlFieldFocus.hasFocus) {
          _urlFieldController.text = url;
        }
        // Finding 38: a navigation restarts the pre-fill budget.
        _resetPrefillBudget();
      },
      onNavigationRequest: (request) {
        final uri = Uri.tryParse(request.url);
        if (uri == null) return NavigationDecision.prevent;
        final scheme = uri.scheme;
        // http(s) stays in-app. So do the pseudo-schemes a login
        // flow uses internally (about:blank popups, blob:/data:
        // redirects, javascript: links): launching those externally
        // breaks the login and leaves the user stuck on the same
        // page. Only real external targets (tel:, mailto:, sms:,
        // intent:) open outside and are not a page navigation.
        if (scheme == 'http' ||
            scheme == 'https' ||
            scheme == 'about' ||
            scheme == 'blob' ||
            scheme == 'data' ||
            scheme == 'javascript') {
          return NavigationDecision.navigate;
        }
        launchUrl(Uri.parse(request.url),
            mode: LaunchMode.externalApplication);
        return NavigationDecision.prevent;
      },
      // Only a MAIN-FRAME error means the site itself failed to load.
      // Sub-resource errors (a tracking pixel, a font) must NOT kick
      // the user out of the in-app browser: login happens here,
      // inside the app, not in the system browser.
      onWebResourceError: (e) {
        if (e.isForMainFrame != true || !mounted) return;
        if (e.description.contains('ERR_CACHE_MISS') &&
            _cacheMissRetries < 3) {
          // The profile's cache store may not be ready on the very
          // first load yet: retry the same fresh GET a moment later,
          // WITHOUT clearing the cache (clearing it is what empties
          // the store the navigation needs). At most 3 retries for
          // one URL, then the error screen shows.
          _cacheMissRetries++;
          Future.delayed(const Duration(milliseconds: 500), () {
            if (mounted) _freshLoad();
          });
          return;
        }
        setState(() {
          _blocked = true;
          _loading = false;
          _errorText = e.description;
        });
      },
      // HTTP error on the main document (e.g. a login page returning
      // 403/500): show the blocked view with the status code, so the
      // user sees the real failure instead of a blank page. A
      // sub-resource error (different URL than the page itself) is
      // ignored — a failed font or pixel must not kick the user out.
      onHttpError: (e) {
        if (!mounted) return;
        final status = e.response?.statusCode;
        if (status == null || status < 400) return;
        final failedUrl = e.response?.uri?.toString() ??
            e.request?.uri.toString();
        final current = _urlFieldController.text.trim();
        if (failedUrl == null || failedUrl != current) return;
        setState(() {
          _blocked = true;
          _loading = false;
          _errorText = 'خطای HTTP $status در $failedUrl';
        });
      },
    ));
    await controller.setDownloadDelegate(WebViewDownloadDelegate(
      onDownloadRequest: (request) async {
        if (!request.supportedActions
            .contains(WebViewDownloadAction.platformDefault)) {
          return const WebViewDownloadDecision.cancel();
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(
                    'در حال دانلود: ${request.suggestedFilename ?? request.url}')),
          );
        }
        return const WebViewDownloadDecision.platformDefault();
      },
      onDownloadResult: (result) {
        if (!mounted) return;
        // Finding 41: say plainly whether the download landed or
        // failed — never swallow the outcome. On success the
        // SnackBar offers "save to...": the platform default puts
        // the file in Downloads, and this copies it to a storage
        // location the user picks.
        final failed = result.status.name.toLowerCase().contains('fail') ||
            result.status.name.toLowerCase().contains('cancel');
        final path = result.path ?? '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failed
                  ? 'دانلود انجام نشد.'
                  : 'دانلود ذخیره شد: $path',
            ),
            action: (!failed && path.isNotEmpty)
                ? SnackBarAction(
                    label: 'ذخیره در...',
                    onPressed: () => _saveDownloadedFile(path),
                  )
                : null,
          ),
        );
      },
    ));
    // File upload: <input type="file"> (e.g. attaching a file in
    // Gmail) needs a file-selector callback; without one the tap
    // does nothing on Android. On Windows the engine's native file
    // dialog works by default, so the callback is only installed
    // when the engine reports it supports a custom selector.
    // 1.1.70 attach fix: install UNCONDITIONALLY. Gating on
    // caps.fileSelector left the WhatsApp paperclip dead on
    // Android (capability reported false/null for profile
    // sessions, so no selector was ever registered and the
    // tap did nothing). The hidden sync host already installs
    // unconditionally; do the same here. Windows WebView2
    // either accepts the callback or throws, and its native
    // dialog remains the fallback.
    try {
      await controller.setFileSelector(_onFileSelector);
    } catch (_) {}
  }

  /// Save a downloaded file to a storage location the user picks:
  /// the platform default puts the download in Downloads, and
  /// this copies it to the folder the user chooses in the system
  /// save dialog. Verifies the copy before claiming success.
  Future<void> _saveDownloadedFile(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('فایل دانلودشده پیدا نشد.')),
        );
      }
      return;
    }
    final name = sourcePath.split('/').last.split('\\').last;
    try {
      final dest = await FilePicker.platform.saveFile(
        dialogTitle: 'ذخیره فایل',
        fileName: name.isEmpty ? 'download' : name,
      );
      if (dest == null) return; // The user cancelled.
      await source.copy(dest);
      if (!mounted) return;
      final saved = await File(dest).exists();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(saved
                ? 'فایل ذخیره شد.'
                : 'ذخیره فایل انجام نشد.')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ذخیره فایل انجام نشد.')),
        );
      }
    }
  }

  /// The system file picker behind <input type="file"> in the
  /// in-app browser. Returns the picked file paths; an empty list
  /// cancels. A "save" request (the page wants a save dialog, not
  /// a file pick) is declined.
  ///
  /// Finding 41: no silent failure — when the picker throws, the
  /// user gets a SnackBar with a Retry action, and the retry
  /// re-runs the picker inside the same callback (the page's
  /// input is still waiting for this Future).
  Future<List<String>> _onFileSelector(
      WebViewFileSelectorParams params) async {
    if (params.mode == WebViewFileSelectorMode.save) return <String>[];
    // 1.1.75: media permission first — picker silently
    // cancelled on some OEM builds without it.
    try { await Permission.photos.request(); } catch (_) {}
    try { await Permission.storage.request(); } catch (_) {}
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final result = await FilePicker.platform.pickFiles(
          allowMultiple:
              params.mode == WebViewFileSelectorMode.openMultiple,
          type: fileTypeForAccept(params.acceptTypes),
          // 1.1.74: Android photo picker returns content
          // URIs with path==null; filtering those out made
          // attach silently cancel. Load bytes and
          // materialize a temp file the WebView can read.
          withData: false,
        );
        if (result == null) return <String>[];
        final paths = <String>[];
        for (final f in result.files) {
          if (f.path != null) {
            paths.add(f.path!);
          } else if (f.bytes != null) {
            final tmp = File(
                '${Directory.systemTemp.path}/turkbot_attach_${DateTime.now().microsecondsSinceEpoch}_${f.name}');
            await tmp.writeAsBytes(f.bytes!);
            paths.add(tmp.path);
          }
        }
        return paths;
      } catch (_) {
        if (!mounted) return <String>[];
        final retry = await _showFilePickerError();
        if (!retry) return <String>[];
      }
    }
    return <String>[];
  }

  /// Finding 41: show the file-picker failure and wait for the
  /// user's choice. True when the user tapped "تلاش دوباره".
  Future<bool> _showFilePickerError() async {
    final controller = ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('انتخاب فایل انجام نشد'),
        action: SnackBarAction(
          label: 'تلاش دوباره',
          onPressed: () {},
        ),
      ),
    );
    final reason = await controller.closed;
    return reason == SnackBarClosedReason.action;
  }

  /// Web content (camera / microphone) may only use a device resource
  /// when the OS permission for it is granted. Otherwise the request
  /// is denied and the user is told where to enable it.
  Future<void> _onPermissionRequest(WebViewPermissionRequest request) async {
    bool ok = true;
    if (request.types.contains(WebViewPermissionResourceType.camera)) {
      ok = (await Permission.camera.request()).isGranted;
    }
    if (ok && request.types.contains(WebViewPermissionResourceType.microphone)) {
      ok = (await Permission.microphone.request()).isGranted;
    }
    if (ok) {
      await request.grant();
    } else {
      await request.deny();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'برای دوربین یا میکروفون، اول مجوز دستگاه را در «مجوزهای دستگاه» فعال کنید.')),
        );
      }
    }
  }

  String _viewportJs(bool desktop) => '''
(() => {
  try {
    let m = document.querySelector('meta[name="viewport"]');
    if (!m) { m = document.createElement('meta'); m.name = 'viewport'; document.head.appendChild(m); }
    const dw = ${desktop ? '1024' : '0'};
    const scale = dw ? Math.max(0.25, Math.min(1, window.innerWidth / dw)) : 1;
    m.content = dw
      ? 'width=' + dw + ', initial-scale=' + scale + ', maximum-scale=3, user-scalable=yes, interactive-widget=resizes-content'
      : 'width=device-width, initial-scale=1, maximum-scale=3, user-scalable=yes, interactive-widget=resizes-content';
    const st = document.createElement('style');
    st.textContent = 'html,body{max-width:100vw;overflow-x:hidden;} img,video{max-width:100%;} [data-testid="emoji-picker"], [class*="emoji" i]{max-width:100vw !important; box-sizing:border-box;}';
    document.head.appendChild(st);
  } catch(e) {}
})()
''';

  Future<void> _injectCustomJs() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.runJavaScript(_viewportJs(
          AgentAccount.needsDesktopUserAgent(
              desktopMode: widget.account.desktopMode,
              desktopModeSet: widget.account.desktopModeSet,
              url: _url)));
    } catch (_) {}
    if (_injectJs.isEmpty) return;
    try {
      await controller.runJavaScript(_injectJs);
    } catch (_) {
      // Page not ready yet: the onPageFinished injection retries it.
    }
    // Extensions, scoped to THIS page (D7): only extensions whose
    // site scope matches the current URL run, and never on a login
    // / credential page. The scope editor lives in the extensions
    // screen (UserExtension.sites; empty = everywhere).
    try {
      final url = _urlFieldController.text.trim();
      final extJs =
          await ExtensionStore().enabledScriptsJsFor(url);
      if (extJs.trim().isNotEmpty) {
        await controller.runJavaScript(extJs);
      }
    } catch (_) {
      // Extensions are best-effort; the page works without them.
    }
  }

  /// Pre-fills [_pendingPrefill] into the site's chat box — the
  /// first visible, EMPTY textarea, or an empty contenteditable
  /// box. Only <textarea>/contenteditable are targeted, never
  /// <input>: a login page's email/password fields must never
  /// receive the chat message. Only an empty box is filled, so a
  /// re-run can never overwrite text the user already typed.
  /// Uses the native value setter + an 'input' event so
  /// React-based sites pick the text up. The user still taps the
  /// site's own Send button — the app never submits for them.
  /// Retried on page finish and twice more (2s, 5s) for
  /// slow-rendering chat UIs, then the pending message is cleared.
  /// Pre-fills [_pendingPrefill] into the site's chat box — the
  /// first visible, EMPTY textarea, or an empty contenteditable
  /// box. Only <textarea>/contenteditable are targeted, never
  /// <input>: a login page's email/password fields must never
  /// receive the chat message. Only an empty box is filled, so a
  /// re-run can never overwrite text the user already typed.
  /// Uses the native value setter + an 'input' event so
  /// React-based sites pick the text up. The user still taps the
  /// site's own Send button — the app never submits for them.
  /// Retried on every page finish and every 5s for ~3 min for
  /// slow-rendering chat UIs and login redirect chains (finding
  /// 38: was ~30s). The JS reports whether an element was
  /// actually found — the "placed" SnackBar fires ONLY on
  /// found=true. On final failure the message stays on the
  /// clipboard and the user is told to paste it.
  /// Finding 38: a new page (or a return from the login flow)
  /// restarts the pre-fill retry budget.
  void _resetPrefillBudget() {
    _prefillAttempts = 0;
    _prefillRetryScheduled = false;
    _prefillTimer?.cancel();
    _prefillTimer = null;
  }

  Future<void> _tryPrefill() async {
    final message = _pendingPrefill;
    if (_controller == null || message == null || message.isEmpty) return;
    _prefillAttempts++;
    final outcome = await _runPrefillJs(message);
    if (outcome != 'missed') {
      _prefillTimer?.cancel();
      _prefillTimer = null;
      _pendingPrefill = null;
      _prefillRetryScheduled = false;
      _prefillAttempts = 0;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('پیامت را در کادر سایت گذاشتم — دکمه ارسال را در سایت بزن.'),
          ),
        );
      }
      return;
    }
    // Finding 38: 36 attempts at 5s (~3 min) instead of 6 (~30s):
    // login redirect chains can take longer than 30s to land on
    // the chat box, and the budget restarts on every page finish.
    if (_prefillAttempts >= 36) {
      // ~3 min of retries: stop, keep the message on the clipboard
      // and say so honestly instead of claiming success (L12).
      _prefillTimer?.cancel();
      _prefillTimer = null;
      _pendingPrefill = null;
      _prefillRetryScheduled = false;
      _prefillAttempts = 0;
      try {
        await Clipboard.setData(ClipboardData(text: message));
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('کادر سایت پیدا نشد — پیامت کپی شد؛ در کادر سایت بچسبانید.'),
          ),
        );
      }
      return;
    }
    if (!_prefillRetryScheduled) {
      _prefillRetryScheduled = true;
      _prefillTimer?.cancel();
      _prefillTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!mounted) return;
        _tryPrefill();
      });
    }
  }

  /// One pre-fill attempt: runs the composer JS once and reports
  /// 'found' (message placed just now), 'already' (the message
  /// already sits in the composer — placed by an earlier attempt
  /// or kept by the SPA across a reload; §2 needs this so the
  /// auto-send flow does not wait 30s for a pre-fill that already
  /// happened), or 'missed'. Never throws.
  Future<String> _runPrefillJs(String message) async {
    final controller = _controller;
    if (controller == null) return 'missed';
    final encoded = jsonEncode(message);
    final js = '''
      (function(){
        try {
          var msg = $encoded;
          // Finding 37: never fill an element inside a login form
          // (a form holding a password/email input).
          function inLoginForm(el) {
            var f = el;
            while (f) {
              if (f.tagName === 'FORM') {
                if (f.querySelector('input[type=password]') ||
                    f.querySelector('input[type=email]')) return true;
                return false;
              }
              f = f.parentElement;
            }
            return false;
          }
          function usable(el) {
            if (!el || inLoginForm(el)) return false;
            var r = el.getBoundingClientRect();
            if (r.width <= 0 || r.height <= 0) return false;
            if (el.disabled || el.readOnly) return false;
            return true;
          }
          // §2: the message may already sit in the composer.
          var all = document.querySelectorAll('textarea, [contenteditable="true"], div[role="textbox"], [role="textbox"]');
          for (var m = 0; m < all.length; m++) {
            var a = all[m];
            if (inLoginForm(a)) continue;
            var v = a.tagName === 'TEXTAREA' ? a.value : a.textContent;
            if ((v || '').indexOf(msg) !== -1) return 'already';
          }
          var el = null;
          var tas = document.querySelectorAll('textarea');
          for (var i = 0; i < tas.length; i++) {
            var t = tas[i];
            if (usable(t) && t.value.trim() === '') { el = t; break; }
          }
          if (!el) {
            var ces = document.querySelectorAll('[contenteditable="true"]');
            for (var j = 0; j < ces.length; j++) {
              var c = ces[j];
              if (usable(c) && c.textContent.trim() === '') { el = c; break; }
            }
          }
          if (!el) {
            // Finding 37: role=textbox composers (some chat UIs
            // use a plain div with role="textbox").
            var rbs = document.querySelectorAll('div[role="textbox"], [role="textbox"]');
            for (var k = 0; k < rbs.length; k++) {
              var rb = rbs[k];
              if (usable(rb) && rb.textContent.trim() === '') { el = rb; break; }
            }
          }
          if (!el) return 'missed';
          el.focus();
          if (el.tagName === 'TEXTAREA') {
            var setter = Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype, 'value').set;
            if (setter) { setter.call(el, msg); } else { el.value = msg; }
            el.dispatchEvent(new Event('input', {bubbles: true}));
          } else {
            el.textContent = msg;
            el.dispatchEvent(new Event('input', {bubbles: true}));
          }
          return 'found';
        } catch (e) { return 'missed'; }
      })()
    ''';
    try {
      final result = await controller.runJavaScriptReturningResult(js);
      final s = result.toString();
      if (s.contains('already')) return 'already';
      if (s.contains('found')) return 'found';
      return 'missed';
    } catch (_) {
      return 'missed';
    }
  }


  Future<void> _checkExitIp() async {
    // Re-verify per host (1.1.63): redirects to another domain
    // (e.g. flow.google.com) can route differently; the label
    // must reflect the current page's real exit.
    final host = Uri.tryParse(_urlFieldController.text.trim())?.host ?? '';
    if (_exitChecked && host == _exitCheckedHost) return;
    _exitChecked = true;
    _exitCheckedHost = host;
    final controller = _controller;
    if (controller == null) return;
    try {
      // In-page fetch so the result reflects THIS WebView's
      // route (proxy override / VPN), not the Dart HTTP stack.
      // evaluateJavascript does not await promises, so the JS
      // stores the result on window and we poll it back.
      await controller.runJavaScript(
          "window.__tbExit='';fetch('https://ipwho.is/').then(r=>r.json()).then(j=>{window.__tbExit=JSON.stringify({ip:j.ip,country:j.country,cc:j.country_code,lat:j.latitude,lon:j.longitude,tz:(j.timezone&&j.timezone.id)||''})}).catch(e=>{window.__tbExit='err'})");
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        final raw = await controller
            .runJavaScriptReturningResult("window.__tbExit||''")
            .timeout(const Duration(seconds: 4));
        var text = '$raw'.trim();
        if (text.startsWith('"')) text = jsonDecode(text) as String;
        if (text.isEmpty) continue;
        if (text == 'err') return;
        final j = jsonDecode(text) as Map<String, dynamic>;
        final cc = '${j['cc'] ?? ''}';
        if (!mounted) return;
        final dartCc = _dartExitCc;
        // 1.1.65: spoof must match the VERIFIED WebView exit,
        // not the Dart stack's route. On Aref's phone the two
        // differed (WebView traffic bypassing the route Dart
        // used), so Flow saw one country while the spoof said
        // another and still blocked. When they differ and the
        // WebView exit is foreign, re-derive the spoof from
        // the WebView exit and reload once.
        final mismatch =
            dartCc != null && dartCc.isNotEmpty && dartCc != cc;
        setState(() {
          _exitInfo = cc == 'IR'
              ? '⚠️ خروجی واقعی این مرورگر: ایران (${j['ip']}) — VPN روشن نیست یا TurkBot از VPN رد نمی‌شود؛ فیلترشکن را با سرور خارجی روشن کن و مطمئن شو TurkBot داخل VPN است'
              : mismatch
                  ? 'خروجی واقعی این مرورگر: ${j['country']} (${j['ip']}) — جعل مکان با همین کشور هماهنگ شد'
                  : 'خروجی واقعی این مرورگر: ${j['country']} (${j['ip']})';
        });
        if (mismatch && cc != 'IR' && cc.isNotEmpty &&
            widget.account.effectiveGeoPreset == 'auto-vpn' &&
            !_geoResynced) {
          _geoResynced = true;
          _dartExitCc = cc;
          _autoGeoCountry = cc;
          final geo = GeoSpoofSettings.fromExit(
            countryCode: cc,
            latitude: (j['lat'] as num?)?.toDouble() ?? 0,
            longitude: (j['lon'] as num?)?.toDouble() ?? 0,
            timezone: '${j['tz'] ?? ''}',
          );
          _injectJs = [
            WebNotificationBridge.js,
            WebContextMenu.js,
            _webRtcBlockJs,
            geo.toJs(),
          ].join('\n');
          await _registerDocumentStartScript(controller);
          try {
            await controller.reload();
          } catch (_) {}
        }
        return;
      }
    } catch (_) {}
  }

  UnreadProbe? _lastProbe;

  void _startWhatsappUnreadWatcher() {
    final slug = widget.account.providerSlug;
    // 1.1.71: watcher + secretary for ALL messenger webs,
    // not WhatsApp only.
    const messenger = {'whatsapp','telegram','rubika','instagram','gmail'};
    if (!messenger.contains(slug) &&
        !_url.contains('web.whatsapp.com')) {
      return;
    }
    // 1.1.74: 4s read-only probe — 8s missed incoming
    // that Aref answered within the interval (06:16
    // video: incoming silent, own reply notified). Probe never
    // clicks/types, so reply + read-receipt (تیک) flows in
    // the web page are untouched.
    _whatsappUnreadTimer =
        Timer.periodic(const Duration(seconds: 4), (_) async {
      final controller = _controller;
      if (controller == null || _vpnBlocked) return;
      try {
        final result = await controller
            .runJavaScriptReturningResult(unreadProbeJs)
            .timeout(const Duration(seconds: 4));
        final probe = UnreadProbe.tryParseRaw(result);
        if (probe == null) return;
        if (probe.conflictScreen) {
          // Reclaim the session for the open foreground section.
          try {
            await controller.runJavaScript(reclaimSessionJs);
          } catch (_) {}
          _lastProbe = null;
          return;
        }
        if (probe.loggedOut) {
          _lastProbe = null;
          return;
        }
        for (final t in probe.ownTexts) {
          WebNotificationBridge.noteOwnSent(widget.account.id, t);
        }
        if (_appResumed) {
          WebNotificationBridge.setOpenChat(
              widget.account.id, probe.chatHeader);
        }
        var decision = evaluateUnread(_lastProbe, probe);
        final prev = _lastProbe;
        if (!decision.notify && prev == null) {
          // 1.1.66: foreground first probe was baseline-only,
          // swallowing a message that arrived during load /
          // before the watcher started (18:14 live failure).
          // Same persisted-signature catch-up as background.
          final persisted = await BgSyncDiagnostics
              .persistedSignature(widget.account.id);
          decision = evaluateCatchUp(persisted, probe);
        }
        _lastProbe = probe;
        if (decision.notify) {
          // Clean ONLY (1.1.69): sender title, text body;
          // no proven incoming text = no notification.
          // (23:45 live: own «منتظرم» notified with junk
          // «پیام جدید در واتساپ (0 خوانده‌نشده)» body.)
          final clean = cleanMessageNotification(probe,
              preferIncoming:
                  decision.reason == 'incoming-bubble-change' ||
                      decision.reason == 'catch-up-incoming');
          if (clean == null && isOwnExplained(probe)) {
            // 1.1.73: already answered; preview is own
            // reply. Baseline already advanced above.
            // 1.1.74: persist signature so re-entry
            // catch-up cannot re-fire own text (06:18).
            unawaited(BgSyncDiagnostics.saveSignature(
                widget.account.id, probe.combinedSignature));
          } else if (clean == null) {
            // 1.1.70: retry next probe; never save signature
            // for a notification that was not sent.
            _lastProbe = prev;
          } else {
            // Rule 1 (06:21): inside this chat = no
            // NOTIFICATION for it. Secretary is auto-reply,
            // not a notification: it still triggers on
            // proven incoming regardless (06:23 order).
            final suppressNotif = suppressForOpenChat(
              appResumed: _appResumed,
              sectionOpen: true,
              openChatHeader: probe.chatHeader,
              notificationTitle: clean.title,
            );
            unawaited(BgSyncDiagnostics.saveSignature(
                widget.account.id, probe.combinedSignature));
            try {
              await ThreadStore().addMessage(
                agentId: widget.account.id,
                role: 'assistant',
                text: '${clean.title}: ${clean.body}',
              );
            } catch (_) {}
            if (!suppressNotif) {
              await NotificationService().add(AppNotification(
              id: newId('notif-wa'),
              accountId: widget.account.id,
              accountName: clean.title,
              body: clean.body,
              createdAt: DateTime.now(),
              ));
            }
            // Secretary in foreground too (1.1.71).
            unawaited(() async {
              try {
                final sec = await SecretaryService.forAccount(
                    widget.account.id);
                final trigger = SecretaryService.triggerReason(
                  slug: slug,
                  enabled: sec.enabled,
                  clean: clean,
                );
                if (trigger != 'incoming') {
                  await SecretaryService.logOutcome(
                      widget.account.id, 'منشی فعال نشد: $trigger');
                  return;
                }
                if (!SecretaryService.claimIncoming(
                    widget.account.id, clean.title, clean.body)) {
                  return;
                }
                final reply = await SecretaryService.generateReply(
                  settings: sec,
                  sender: clean.title,
                  incoming: clean.body,
                );
                if (reply == null) return;
                WebNotificationBridge.noteOwnSent(
                    widget.account.id, reply);
                await controller.runJavaScript(
                    SecretaryService.sendJs(clean.title, reply,
                        slug: slug));
                await Future<void>.delayed(
                    const Duration(milliseconds: 1500));
                final hdr = await controller
                    .runJavaScriptReturningResult(
                        SecretaryService.verifyHeaderJs(clean.title));
                if ('$hdr'.contains('mismatch')) {
                  await SecretaryService.logOutcome(widget.account.id,
                      'چت اشتباه باز شد، ارسال نشد ($hdr)');
                  return;
                }
                final res = await controller
                    .runJavaScriptReturningResult(
                        SecretaryService.typeAndSendJs(reply,
                            slug: slug));
                await SecretaryService.logOutcome(
                    widget.account.id, 'ارسال جلویی: $res');
              } catch (e) {
                await SecretaryService.logOutcome(
                    widget.account.id, 'خطای منشی جلویی: $e');
              }
            }());
          }
        }
      } catch (_) {}
    });
  }

  /// §1: one-time capture of the chat, right now. Silent on every
  /// failure path — a failed read simply saves nothing.
  Future<bool> _captureOnceNow() async {
    final controller = _controller;
    if (controller == null || _vpnBlocked) return false;
    try {
      return await WorkspaceCaptureService.captureOnce(
        controller,
        agentId: widget.account.id,
        accountName: widget.account.displayName,
        providerSlug: widget.account.providerSlug,
      ).timeout(const Duration(seconds: 10));
    } catch (_) {
      return false;
    }
  }

  /// §1: the enter-capture — one read per page, a couple of
  /// seconds after it finished loading so the reply has rendered.
  /// Runs only when the user is looking at this workspace (called
  /// from onPageFinished); never polled, never in the background.
  Future<void> _captureAfterLoad() async {
    final controller = _controller;
    if (controller == null || _vpnBlocked) return;
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted || _controller != controller) return;
    String currentUrl = '';
    try {
      currentUrl = await controller.currentUrl() ?? '';
    } catch (_) {}
    if (currentUrl.isEmpty) currentUrl = _url;
    if (_captureDoneForUrl == currentUrl) return;
    _captureDoneForUrl = currentUrl;
    await _captureOnceNow();
  }

  /// §2: the conference auto-send flow. Sequential, visible, and
  /// bounded: wait for the composer and pre-fill the message
  /// (up to ~30s), wait a short human-like delay (1–2s), click
  /// the site's own Send button, then capture the user's message
  /// (§1) and leave with a per-member result. Any failure marks
  /// the member as failed — never retried forever, never a crash.
  /// Runs ONLY when the conference opened this workspace with
  /// autoSend: true (the user tapped send in the conference room).
  Future<void> _autoSendFlow() async {
    if (_autoSendRunning) return;
    _autoSendRunning = true;
    // No message to send (e.g. opened without one): fail honestly
    // instead of clicking Send on an empty composer.
    final given = _pendingPrefill;
    if (given == null || given.isEmpty) {
      _autoSendResult = 'auto-failed';
      if (mounted) _goHome();
      return;
    }
    var sent = false;
    try {
      var placed = false;
      for (var i = 0; i < 15 && mounted; i++) {
        final message = _pendingPrefill;
        if (message == null || message.isEmpty) break;
        final outcome = await _runPrefillJs(message);
        if (outcome != 'missed') {
          placed = true;
          _pendingPrefill = null;
          break;
        }
        await Future.delayed(const Duration(seconds: 2));
      }
      if (placed && mounted) {
        // Human-like pause (1–2s) before the click.
        await Future.delayed(const Duration(milliseconds: 1500));
        if (!mounted) return;
        sent = await _clickSendOnce();
        if (sent) {
          // The user's own message is now on the site — save it
          // to the thread (§1, "حتی پیام من").
          await _captureOnceNow();
        }
      }
    } catch (_) {
      sent = false;
    }
    _autoSendResult = sent ? 'auto-sent' : 'auto-failed';
    if (mounted) _goHome();
  }

  /// §2: click the site's Send button, defensively. Tries the
  /// known send-button selectors first (ChatGPT's
  /// `button[data-testid='send-button']` and Claude's
  /// `button[aria-label='Send message']` are verified from the
  /// public selector registry; Muse/Grok have no verified send
  /// selector, so they fall through to the generic aria/type
  /// matches), then falls back to dispatching Enter on the
  /// composer. Returns false when nothing worked — the member is
  /// then marked failed, never retried forever. Never touches
  /// CAPTCHA/MFA: if the site shows a challenge, no button is
  /// found and the member fails honestly.
  Future<bool> _clickSendOnce() async {
    final controller = _controller;
    if (controller == null) return false;
    const js = r'''
(() => {
  try {
    var sels = [
      'button[data-testid="send-button"]',
      'button[aria-label="Send message"]',
      'button[aria-label*="Send"]',
      'button[data-testid*="send"]',
      'button[type="submit"]'
    ];
    for (var i = 0; i < sels.length; i++) {
      var b = document.querySelector(sels[i]);
      if (b && !b.disabled && b.offsetParent !== null) { b.click(); return 'clicked:' + sels[i]; }
    }
    var comp = document.querySelector('textarea') ||
      document.querySelector('[contenteditable="true"]') ||
      document.querySelector('div[role="textbox"]');
    if (comp) {
      comp.focus();
      comp.dispatchEvent(new KeyboardEvent('keydown', {key: 'Enter', code: 'Enter', bubbles: true, cancelable: true}));
      comp.dispatchEvent(new KeyboardEvent('keyup', {key: 'Enter', code: 'Enter', bubbles: true}));
      return 'enter';
    }
    return 'not-found';
  } catch (e) { return 'error'; }
})()
''';
    try {
      final result = await controller
          .runJavaScriptReturningResult(js)
          .timeout(const Duration(seconds: 10));
      final s = result.toString();
      return s.contains('clicked') || s.contains('enter');
    } catch (_) {
      return false;
    }
  }

  /// A fresh GET — never reload(), which replays the last navigation
  /// and causes ERR_CACHE_MISS on POST pages such as login redirects.
  /// Deliberately does NOT clear the cache first: clearCache() is
  /// asynchronous, and racing it with loadRequest() empties the
  /// fresh profile's cache store, so the navigation has nothing to
  /// read or write and fails with ERR_CACHE_MISS on every first load.
  /// Cache clearing belongs only to the logout / clear-data flows.
  /// Arm (or re-arm) the load watchdog: hide the loader if the
  /// page has not finished within [_loadTimeout]. Called on every
  /// page start and on every fresh load.
  void _armLoadTimer() {
    _loadTimer?.cancel();
    _loadTimer = Timer(_loadTimeout, () {
      if (!mounted) return;
      if (_loading) {
        setState(() => _loading = false);
      }
    });
  }

  /// Stop the load watchdog (page finished, or the screen is going
  /// away). Safe to call when no timer is running.
  void _clearLoadTimer() {
    _loadTimer?.cancel();
    _loadTimer = null;
  }

  /// Refreshes the address bar + back/forward buttons after a page
  /// finishes, in the background: a slow platform call must never
  /// keep the loader up (the loader is already hidden by then).
  /// canGoBack/canGoForward run in parallel with short timeouts;
  /// on any failure the last known values are kept.
  Future<void> _refreshNavState(WebViewController controller) async {
    String? url;
    try {
      url = await controller
          .currentUrl()
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (url != null && mounted && !_urlFieldFocus.hasFocus) {
      _urlFieldController.text = url;
    }
    var back = _canGoBack;
    var forward = _canGoForward;
    try {
      final results = await Future.wait([
        controller.canGoBack().timeout(const Duration(seconds: 5)),
        controller.canGoForward().timeout(const Duration(seconds: 5)),
      ]);
      back = results[0];
      forward = results[1];
    } catch (_) {}
    if (mounted) {
      setState(() {
        _canGoBack = back;
        _canGoForward = forward;
      });
    }
  }

  Future<void> _freshLoad() async {
    final controller = _controller;
    if (controller == null) return;
    // A new URL gets a fresh retry budget.
    if (_url != _retryUrl) {
      _retryUrl = _url;
      _cacheMissRetries = 0;
    }
    setState(() {
      _blocked = false;
      _errorText = '';
      _loading = true;
    });
    _armLoadTimer();
    try {
      await controller.loadRequest(Uri.parse(_url));
    } catch (e) {
      _clearLoadTimer();
      if (mounted) {
        setState(() {
          _blocked = true;
          _loading = false;
          _errorText = e.toString();
        });
      }
    }
  }

  // ignore: unused_element - address bar hidden 1.1.66; kept for allowlist logic
  Future<void> _loadUrl(String text) async {
    var raw = text.trim();
    if (raw.isEmpty) return;
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'https://$raw';
    }
    // Allowlist (D19): the address bar used to load ANY site
    // inside the isolated profile that holds logged-in sessions.
    // Leaving the account's own site needs an explicit confirm;
    // the user can also open it externally instead.
    final targetHost = Uri.tryParse(raw)?.host.toLowerCase() ?? '';
    final homeHost = Uri.tryParse(_url)?.host.toLowerCase() ?? '';
    if (targetHost.isNotEmpty &&
        homeHost.isNotEmpty &&
        targetHost != homeHost &&
        !targetHost.endsWith('.$homeHost')) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('خارج از سایت این حساب'),
            content: Text(
              '«$targetHost» سایت این حساب نیست. باز کردن آن در همین پروفایلِ واردشده می‌تواند نشست شما را در معرض خطر بگذارد.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: const Text('لغو'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, 'external'),
                child: const Text('باز کردن خارجی'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, 'here'),
                child: const Text('باز کردن همین‌جا'),
              ),
            ],
          ),
        ),
      );
      if (choice == 'external') {
        await openExternalForAccount(context, widget.account);
        return;
      }
      if (choice != 'here') return;
    }
    final controller = _controller;
    if (controller == null) return;
    // A new URL gets a fresh retry budget.
    _retryUrl = raw;
    _cacheMissRetries = 0;
    setState(() {
      _blocked = false;
      _errorText = '';
      _loading = true;
    });
    _armLoadTimer();
    try {
      await controller.loadRequest(Uri.parse(raw));
    } catch (e) {
      _clearLoadTimer();
      if (mounted) {
        setState(() {
          _blocked = true;
          _loading = false;
          _errorText = e.toString();
        });
      }
    }
  }

  /// Back means: straight to the dashboard (میز مدیریت) — it must
  /// never rewind the whole app or the page history step by step.
  /// SHARED C: pop ONCE with a result ('home'), so the caller
  /// underneath (AgentChat / ConferenceDetail) survives and its
  /// post-return code (login dialog / refresh) actually runs. The
  /// old popUntil(isFirst) destroyed the caller too.
  ///
  /// §1: before leaving, one last read of the chat — the reply
  /// the user just read is saved to the thread so it appears in
  /// the agent chat / conference. §2: when the auto-send flow
  /// finished, the pop result carries 'auto-sent' / 'auto-failed'
  /// so the conference can show the per-member status.
  Future<void> _goHome() async {
    if (_controller != null && !_vpnBlocked) {
      // Bounded (3s): leaving must never hang on a slow page.
      try {
        await _captureOnceNow().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    if (mounted) Navigator.pop(context, _autoSendResult ?? 'home');
  }

  Future<void> _goBackInPage() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
    }
  }

  Future<void> _goForwardInPage() async {
    final controller = _controller;
    if (controller != null && await controller.canGoForward()) {
      await controller.goForward();
    }
  }

  void _retry() {
    // Finding 24: reset the blocked state first, then re-init
    // when there is no controller at all (a null controller must
    // never silently end the retry — _freshLoad returns early on
    // it). Show the loading state while re-initialising.
    _blocked = false;
    _retryUrl = '';
    _cacheMissRetries = 0;
    if (mounted) setState(() => _loading = true);
    // A failed first capability probe is cached: forget it so
    // Retry re-probes (extra (d)) — installing WebView2 after a
    // failed probe must not need an app restart.
    ProfileBrowserService.clearCapabilityCache();
    // A VPN-blocked account never got a controller: re-run the whole
    // init (which re-checks the VPN) instead of loading a URL.
    if (_vpnBlocked || _controller == null) {
      _init();
      return;
    }
    _freshLoad();
  }

  /// Explicit VPN override (D6): continue without IP
  /// verification. The user was warned on the blocked view; the
  /// mid-session re-check stays off while overridden.
  void _continueWithoutVpnCheck() {
    _vpnOverride = true;
    _vpnRecheckTimer?.cancel();
    _init();
  }

  /// Log out of THIS account only: clears this profile's cookies and
  /// website data, then loads a fresh login page. Other accounts'
  /// profiles are untouched. In the shared fallback mode there is no
  /// per-account store, so this logs out of every account in the
  /// shared browser — the button label says so.
  /// Per-section desktop/mobile toggle (1.1.64): persisted on
  /// the account, applies immediately via UA switch + reload.
  Future<void> _toggleVpnTunnel() async {
    final updated = widget.account
        .copyWith(useVpnTunnel: !widget.account.useVpnTunnel);
    await ApiClient().saveAccount(updated);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(updated.useVpnTunnel
              ? 'تونل فیلترشکن برای این بخش روشن شد — بخش را دوباره باز کنید.'
              : 'این بخش بدون تونل مستقیم وصل می‌شود — بخش را دوباره باز کنید.')),
    );
  }

  Future<void> _toggleDesktopMode() async {
    final nowOn = AgentAccount.needsDesktopUserAgent(
        desktopMode: widget.account.desktopMode,
        desktopModeSet: widget.account.desktopModeSet,
        url: _url);
    final updated = widget.account
        .copyWith(desktopMode: !nowOn, desktopModeSet: true);
    await ApiClient().saveAccount(updated);
    final c = _controller;
    if (c != null) {
      try {
        // 1.1.71: session must survive desktop on/off.
        // Changing UA to mobile made WhatsApp/Telegram/Google
        // serve a fresh login/QR page (Aref 03:11). Messenger
        // hosts keep the desktop UA always; the toggle only
        // changes viewport scaling. Same profile/cookies,
        // reload the CURRENT url, never the root/login page.
        final host = Uri.tryParse(_url)?.host.toLowerCase() ?? '';
        const keepDesktopUa = {
          'web.whatsapp.com', 'web.telegram.org',
          'mail.google.com', 'accounts.google.com',
          'www.instagram.com', 'web.rubika.ir',
        };
        if (keepDesktopUa.contains(host)) {
          await c.setUserAgent(_desktopUserAgent);
        } else {
          await c.setUserAgent(!nowOn
              ? _desktopUserAgent
              : 'Mozilla/5.0 (Linux; Android 14; SM-G780G) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36');
        }
        await c.runJavaScript(_viewportJs(!nowOn));
        final current = await c.currentUrl();
        if (current != null && current.isNotEmpty) {
          await c.loadRequest(Uri.parse(current));
        } else {
          await c.reload();
        }
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(!nowOn
              ? 'حالت دسکتاپ روشن شد — لاگین حفظ شد.'
              : 'حالت دسکتاپ خاموش شد — لاگین حفظ شد.')));
      setState(() {});
    }
  }

  Future<void> _openExternal() async {
    // This screen IS the in-app workspace, so "stay in-app" is a
    // valid outcome, not a failure: a false return never gets a
    // "could not open" SnackBar. The launcher already reports the
    // reasons it knows (no URL registered, Kiwi/Firefox missing).
    // When a URL exists and the external launch still did not
    // happen, the honest feedback is simply that the user is
    // still here in-app. (D1 review fix: the old 'مرورگر خارجی
    // در دسترس نیست.' fired even for the in-app choice, which
    // is not a failure at all.)
    final ok = await openExternalForAccount(context, widget.account);
    if (!ok && _url.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('همین‌جا درون اپ هستی.')),
      );
    }
  }

  void _showProfileInfo() {
    showDialog<void>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('پروفایل مرورگر این حساب'),
          content: Text(
            _profileMode
                ? 'پروفایل جدا و ماندگار: ${widget.account.profileName}\n\nکوکی‌ها، localStorage، IndexedDB و کش این حساب فقط مال خودش است و با حساب‌های دیگر قاطی نمی‌شود. ورود بعد از بستن و باز کردن اپ باقی می‌ماند.'
                : 'مرورگر مشترک: این دستگاه پروفایل جدا را پشتیبانی نمی‌کند و ورود در مرورگر مشترک همه حساب‌ها انجام می‌شود. برای جدا بودن، مرورگر سیستم (WebView) دستگاه را به‌روز کنید یا از دکمه «باز کردن خارجی» استفاده کنید.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('باشه'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AgentLockGate(
      accountId: widget.account.id,
      accountName: widget.account.displayName,
      child: _buildBrowser(context),
    );
  }

  Widget _buildBrowser(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (!didPop) _goHome();
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          resizeToAvoidBottomInset: true,
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'بازگشت',
              onPressed: () async {
                final c = _controller;
                if (c != null && await c.canGoBack()) {
                  await c.goBack();
                } else if (mounted) {
                  Navigator.of(context).maybePop();
                }
              },
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.account.displayName),
                Text(
                  _exitInfo ??
                      (_profileMode
                          ? 'پروفایل جدا • ورود مخصوص این حساب'
                          : 'مرورگر مشترک'),
                  style: TextStyle(
                      fontSize: 11,
                      color: (_exitInfo?.contains('ایران') ?? false)
                          ? Colors.orange
                          : Colors.grey),
                ),
              ],
            ),
            actions: [
              const HomeButton(),
              // Finding 38: manual fallback — fill the pending
              // message into the site's chat box on tap.
              if (_pendingPrefill != null)
                IconButton(
                  icon: const Icon(Icons.input),
                  tooltip: 'پر کردن پیام آماده',
                  onPressed: () {
                    _resetPrefillBudget();
                    _tryPrefill();
                  },
                ),
              IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'برگشت در صفحه',
                onPressed: _canGoBack ? _goBackInPage : null,
              ),
              IconButton(
                icon: const Icon(Icons.arrow_forward),
                tooltip: 'جلو در صفحه',
                onPressed: _canGoForward ? _goForwardInPage : null,
              ),
              // Header-overflow fix: the "open in external
              // browser" actions moved into the ⋯ menu below (same
              // handlers) — with the prefill icon shown there were
              // 7 icons + home (~392px) and the ⋯ menu was clipped
              // off-screen on a ~360px phone. Now at most 5 actions
              // remain in the AppBar, so the ⋯ menu always fits.
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'بارگذاری دوباره',
                onPressed: _retry,
              ),
              PopupMenuButton<String>(
                tooltip: 'بیشتر',
                onSelected: (value) {
                  if (value == 'info') {
                    _showProfileInfo();
                  } else if (value == 'open_external') {
                    _openExternal();
                  } else if (value == 'desktop_mode') {
                    _toggleDesktopMode();
                  } else if (value == 'vpn_tunnel') {
                    _toggleVpnTunnel();
                  } else if (value == 'pip') {
                    PipService.toggle().then((ok) {
                      if (!ok && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text(
                                  'تصویر در تصویر روی این دستگاه پشتیبانی نمی‌شود.')),
                        );
                      }
                    });
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'desktop_mode',
                    child: Text(AgentAccount.needsDesktopUserAgent(
                            desktopMode: widget.account.desktopMode,
                            desktopModeSet: widget.account.desktopModeSet,
                            url: _url)
                        ? '✓ حالت دسکتاپ (روشن)'
                        : 'حالت دسکتاپ (خاموش)'),
                  ),
                  PopupMenuItem(
                    value: 'vpn_tunnel',
                    child: Text(widget.account.useVpnTunnel
                        ? '✓ استفاده از فیلترشکن (تونل)'
                        : 'استفاده از فیلترشکن (تونل) — خاموش'),
                  ),
                  const PopupMenuItem(
                    value: 'pip',
                    child: Text('تصویر در تصویر (شناور)'),
                  ),
                  const PopupMenuItem(
                    value: 'info',
                    child: Text('درباره پروفایل این حساب'),
                  ),
                  const PopupMenuItem(
                    value: 'open_external',
                    child: Text('باز کردن در مرورگر خارجی'),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: OfficialLoginNotice(),
              ),
              // Address bar hidden (Aref 2026-12-13): the site
              // name/domain must not be visible - only the
              // website itself shows. The URL controller stays
              // internal for navigation logic.
              // Finding 40: non-blocking "checking VPN…" banner —
              // the page stays usable while the re-check retries.
              if (_vpnChecking && !_blocked)
                Container(
                  width: double.infinity,
                  color: const Color(0xFF4A3600),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: TurkLoading(),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'در حال بررسی VPN…',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: _recheckVpnOnce,
                        child: const Text('تلاش دوباره'),
                      ),
                    ],
                  ),
                ),
              if (!_profileMode && !_initializing)
                Container(
                  width: double.infinity,
                  color: const Color(0xFF4A3600),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: const Text(
                    'پروفایل جدا در این دستگاه پشتیبانی نمی‌شود؛ ورود در مرورگر مشترک انجام می‌شود و ممکن است با حساب‌های دیگر قاطی شود.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              Expanded(
                child: Stack(
                  children: [
                    // The WebView stays mounted even when the page is blocked:
                    // on Windows its platform controller is created only when
                    // this widget is in the tree, and retry needs it.
                    if (_controller != null)
                      WebViewWidget(controller: _controller!),
                    // The big centered spinner shows ONLY while the
                    // screen is initializing (no WebView yet — there
                    // is nothing else to show). While a PAGE is
                    // loading, the top progress bar is the only
                    // indicator: the page stays fully visible and
                    // the user can type in the login form right
                    // away, instead of staring at a spinner that
                    // never goes away when a load stalls. The load
                    // watchdog (30s) also guarantees _loading can
                    // never stay true forever.
                    if ((_initializing || _loading) && !_blocked)
                      const Positioned.fill(
                        child: IgnorePointer(
                          child: LoadingOnly(),
                        ),
                      ),
                    if (_blocked)
                      _BlockedView(
                        errorText: _errorText,
                        url: _url,
                        account: widget.account,
                        profileMode: _profileMode,
                        vpnBlocked: _vpnBlocked,
                        onRetry: _retry,
                        onVpnOverride: _vpnBlocked
                            ? _continueWithoutVpnCheck
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BlockedView extends StatelessWidget {
  final String errorText;
  final String url;
  final AgentAccount account;
  final bool profileMode;
  /// True when the VPN kill switch blocked the page: no external
  /// open buttons are shown, because opening the page outside the
  /// app would bypass the kill switch and leak the IP.
  final bool vpnBlocked;
  final VoidCallback onRetry;
  /// Explicit override for a VPN block (D6): continue without IP
  /// verification. Null = no override offered.
  final VoidCallback? onVpnOverride;
  const _BlockedView({
    required this.errorText,
    required this.url,
    required this.account,
    required this.profileMode,
    this.vpnBlocked = false,
    required this.onRetry,
    this.onVpnOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isVpnBlocked = vpnBlocked || errorText == 'VPN_REQUIRED';
    final isCacheMiss = errorText.contains('ERR_CACHE_MISS');
    // An HTTP error is the server answering (403/500) — its text
    // is Persian ('خطای HTTP ...'), never a network timeout.
    final isHttpError = errorText.startsWith('خطای HTTP');
    // A network/timeout failure: the page never arrived. On a
    // computer this usually means the app's traffic is not going
    // through the VPN: the VPN may be in proxy mode with the
    // system proxy off, split-tunnelling may exclude this app,
    // or a phone hotspot does NOT route tethered traffic through
    // the phone's VPN, so the PC goes direct and the filtered
    // site times out. This is NOT the service blocking the
    // in-app browser, so it must not say that.
    final isNetworkTimeout = !isCacheMiss &&
        !isHttpError &&
        (errorText.contains('Timeout') ||
            errorText.contains('ERR_TIMED_OUT') ||
            errorText.contains('ERR_NAME_NOT_RESOLVED') ||
            errorText.contains('ERR_INTERNET_DISCONNECTED') ||
            errorText.contains('ERR_CONNECTION'));
    // WebView2 itself is missing or broken on this PC: no in-app
    // browser can work at all. This must say so plainly (and offer
    // the download) instead of claiming the service blocked it.
    final isWebView2Missing = errorText.contains('WebView2');
    // The account has no website to open (API-only provider or a
    // custom website without an address).
    final isNoUrl = errorText == 'NO_URL';
    final String headline;
    if (isVpnBlocked) {
      headline =
          'فیلترشکن وصل نیست — این حساب فقط با فیلترشکن باز می‌شود. فیلترشکن را روشن کنید و دوباره «تلاش دوباره» را بزنید. تا فیلترشکن وصل نباشد، این حساب اصلاً باز نمی‌شود تا آی‌پی و لوکیشن لو نرود.';
    } else if (isNoUrl) {
      headline =
          'این حساب آدرس وب ندارد — از ویرایش حساب یک آدرس معتبر برایش بگذارید.';
    } else if (isWebView2Missing) {
      headline =
          'مرورگر داخلی باز نشد — Microsoft Edge WebView2 Runtime روی کامپیوتر نصب نیست یا خراب است. آن را نصب کنید و «تلاش دوباره» را بزنید.';
    } else if (isCacheMiss) {
      headline =
          'صفحه باز نشد. «تلاش دوباره» را بزنید یا در مرورگر خارجی باز کنید.';
    } else if (isNetworkTimeout) {
      headline =
          'صفحه باز نشد (تایم‌اوت) — به نظر می‌رسد ترافیک اپ از فیلترشکن رد نمی‌شود. در تنظیمات فیلترشکن کامپیوتر، حالت System Proxy یا TUN را روشن کنید (یا TurkBot را به لیست برنامه‌ها اضافه کنید). اگر با هات‌اسپات گوشی وصل هستید، فیلترشکن گوشی ترافیک کامپیوتر را پوشش نمی‌دهد.';
    } else {
      headline = 'این سرویس نمایش درون‌برنامه‌ای را مسدود کرده است.';
    }
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                headline,
                textAlign: TextAlign.center,
              ),
              if (errorText.isNotEmpty &&
                  !isVpnBlocked &&
                  !isNoUrl) ...[
                const SizedBox(height: 12),
                Text(
                  errorText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                profileMode
                    ? 'پروفایل: جدا (${account.profileName})'
                    : 'پروفایل: مشترک',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey, fontSize: 12),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: onRetry,
                child: const Text('تلاش دوباره'),
              ),
              if (isVpnBlocked && onVpnOverride != null) ...[
                const SizedBox(height: 12),
                TextButton(
                  onPressed: onVpnOverride,
                  child: const Text(
                      'ادامه بدون تایید آی‌پی (آی‌پی ممکن است لو برود)'),
                ),
              ],
              if (isWebView2Missing) ...[
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () => launchUrl(
                      Uri.parse(
                          'https://go.microsoft.com/fwlink/p/?LinkId=2124703'),
                      mode: LaunchMode.externalApplication),
                  child: const Text('دانلود WebView2 Runtime'),
                ),
              ],
              const SizedBox(height: 12),
              // No external open buttons when the VPN kill switch
              // blocked the page (opening it outside the app would
              // bypass the switch and leak the real IP) or when
              // there is no URL at all (nothing to open).
              if (!isVpnBlocked && !isNoUrl) ...[
                ElevatedButton(
                  onPressed: () => openExternalForAccount(context, account),
                  child: const Text('باز کردن در مرورگر خارجی'),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () => launchUrl(Uri.parse(url),
                      mode: LaunchMode.externalApplication),
                  child: const Text('باز کردن در مرورگر سیستم'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
