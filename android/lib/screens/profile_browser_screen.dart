import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';
import '../models/account.dart';
import '../services/browser_launcher.dart';
import '../services/extension_service.dart';
import '../services/geo_spoof_service.dart';
import '../services/profile_browser_service.dart';
import '../services/provider_urls.dart';
import '../services/vpn_guard_service.dart';

/// A normal Chrome user-agent WITHOUT the WebView ("wv") marker.
///
/// Many services refuse embedded browsers and show an "unsupported
/// browser" error when they detect one. Pretending to be a regular
/// browser tab is what lets the login page load inside the app at all
/// (same trick as community WebView shells for muse.ai).
String _browserUserAgent() {
  if (defaultTargetPlatform == TargetPlatform.windows) {
    return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  }
  return 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
}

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
  try {
    window.RTCPeerConnection = undefined;
    window.webkitRTCPeerConnection = undefined;
    window.mozRTCPeerConnection = undefined;
  } catch (e) {}
})();
''';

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
  const ProfileBrowserScreen({
    super.key,
    required this.account,
    this.initialMessage,
  });
  @override
  State<ProfileBrowserScreen> createState() => _ProfileBrowserScreenState();
}

class _ProfileBrowserScreenState extends State<ProfileBrowserScreen> {
  WebViewProfile? _profile;
  WebViewSession? _session;
  WebViewController? _controller;
  bool _initializing = true;
  bool _profileMode = false;
  bool _blocked = false;
  /// True when the page was blocked by the VPN kill switch (never
  /// got a controller). Retry must re-run [_init] (which re-checks
  /// the VPN) instead of loading a URL.
  bool _vpnBlocked = false;
  String _errorText = '';
  bool _loading = true;
  int _progress = 0;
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
  bool _prefillHintShown = false;
  bool _prefillRetryScheduled = false;

  String get _url => providerUrlFor(widget.account);

  @override
  void initState() {
    super.initState();
    _urlFieldController.text = _url;
    _pendingPrefill = widget.initialMessage;
    _init();
  }

  @override
  void dispose() {
    _clearLoadTimer();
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

  Future<void> _init() async {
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
    if (_url.isEmpty) {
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
    // Load the user's geo spoof + extensions once, so every page load
    // injects them (WebView only — external browsers cannot be scripted).
    // The WebRTC block is always first: it must run before any page
    // script can open a peer connection and leak the real IP.
    try {
      final geo = await GeoSpoofStore().load();
      final extJs = await ExtensionStore().enabledScriptsJs();
      _injectJs = [
        _webRtcBlockJs,
        if (geo.enabled) geo.toJs(),
        if (extJs.trim().isNotEmpty) extJs,
      ].join('\n');
    } catch (_) {
      _injectJs = _webRtcBlockJs;
    }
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
    if (widget.account.requireVpn) {
      bool vpnOk = false;
      try {
        vpnOk = await VpnGuardService()
            .isVpnActive()
            .timeout(const Duration(seconds: 15));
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
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(_browserUserAgent());
    await controller.setNavigationDelegate(NavigationDelegate(
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
      onPageStarted: (_) {
        if (mounted) setState(() => _loading = true);
        _armLoadTimer();
        _injectCustomJs();
      },
      onPageFinished: (_) async {
        _clearLoadTimer();
        _injectCustomJs();
        _tryPrefill();
        if (!mounted) return;
        final url = await controller.currentUrl();
        if (url != null && !_urlFieldFocus.hasFocus) {
          _urlFieldController.text = url;
        }
        final back = await controller.canGoBack();
        final forward = await controller.canGoForward();
        if (mounted) {
          setState(() {
            _loading = false;
            _canGoBack = back;
            _canGoForward = forward;
          });
        }
      },
      onUrlChange: (change) {
        final url = change.url;
        if (url != null && url.isNotEmpty && !_urlFieldFocus.hasFocus) {
          _urlFieldController.text = url;
        }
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'دانلود: ${result.status.name} — ${result.path ?? ''}')),
        );
      },
    ));
    // File upload: <input type="file"> (e.g. attaching a file in
    // Gmail) needs a file-selector callback; without one the tap
    // does nothing on Android. On Windows the engine's native file
    // dialog works by default, so the callback is only installed
    // when the engine reports it supports a custom selector.
    try {
      final caps = await controller.getBrowserCapabilities();
      if (caps.fileSelector) {
        await controller.setFileSelector(_onFileSelector);
      }
    } catch (_) {
      // No custom file selector on this engine: the platform
      // default applies (Windows WebView2 shows its own file
      // dialog; an older Android WebView may ignore the tap).
    }
  }

  /// The system file picker behind <input type="file"> in the
  /// in-app browser. Returns the picked file paths; an empty list
  /// cancels. A "save" request (the page wants a save dialog, not
  /// a file pick) is declined.
  Future<List<String>> _onFileSelector(
      WebViewFileSelectorParams params) async {
    if (params.mode == WebViewFileSelectorMode.save) return <String>[];
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple:
            params.mode == WebViewFileSelectorMode.openMultiple,
        type: _fileTypeFor(params.acceptTypes),
      );
      if (result == null) return <String>[];
      return result.files
          .where((f) => f.path != null)
          .map((f) => f.path!)
          .toList();
    } catch (_) {
      return <String>[];
    }
  }

  /// The page's accepted MIME types are only a hint for the picker;
  /// the picked file itself is whatever the user chooses.
  FileType _fileTypeFor(List<String> acceptTypes) {
    final joined = acceptTypes.join(',').toLowerCase();
    if (joined.contains('image/')) return FileType.image;
    if (joined.contains('video/')) return FileType.video;
    if (joined.contains('audio/')) return FileType.audio;
    return FileType.any;
  }

  /// Web content (camera / microphone) may only use a device resource
  /// when the OS permission for it is granted. Otherwise the request
  /// is denied and the user is told where to enable it.
  Future<void> _onPermissionRequest(WebViewPermissionRequest request) async {
    bool ok = true;
    if (request.types.contains(WebViewPermissionResourceType.camera)) {
      ok = (await Permission.camera.status).isGranted;
    }
    if (ok && request.types.contains(WebViewPermissionResourceType.microphone)) {
      ok = (await Permission.microphone.status).isGranted;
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

  Future<void> _injectCustomJs() async {
    final controller = _controller;
    if (controller == null || _injectJs.isEmpty) return;
    try {
      await controller.runJavaScript(_injectJs);
    } catch (_) {
      // Page not ready yet: the onPageFinished injection retries it.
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
  Future<void> _tryPrefill() async {
    final controller = _controller;
    final message = _pendingPrefill;
    if (controller == null || message == null || message.isEmpty) return;
    final encoded = jsonEncode(message);
    final js = '''
      (function(){
        try {
          var msg = $encoded;
          var el = null;
          var tas = document.querySelectorAll('textarea');
          for (var i = 0; i < tas.length; i++) {
            var t = tas[i];
            var r = t.getBoundingClientRect();
            if (r.width > 0 && r.height > 0 && !t.disabled && !t.readOnly && t.value.trim() === '') { el = t; break; }
          }
          if (!el) {
            var ces = document.querySelectorAll('[contenteditable="true"]');
            for (var j = 0; j < ces.length; j++) {
              var c = ces[j];
              var cr = c.getBoundingClientRect();
              if (cr.width > 0 && cr.height > 0 && c.textContent.trim() === '') { el = c; break; }
            }
          }
          if (!el) return;
          el.focus();
          if (el.tagName === 'TEXTAREA') {
            var setter = Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype, 'value').set;
            if (setter) { setter.call(el, msg); } else { el.value = msg; }
            el.dispatchEvent(new Event('input', {bubbles: true}));
          } else {
            el.textContent = msg;
            el.dispatchEvent(new Event('input', {bubbles: true}));
          }
        } catch (e) {}
      })()
    ''';
    try {
      await controller.runJavaScript(js);
    } catch (_) {
      // Page not ready yet: the delayed retries try again.
    }
    if (!_prefillHintShown && mounted) {
      _prefillHintShown = true;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('پیامت را در کادر سایت می‌گذارم — دکمه ارسال را در سایت بزن.'),
        ),
      );
    }
    if (!_prefillRetryScheduled) {
      _prefillRetryScheduled = true;
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) _tryPrefill();
      });
      Future.delayed(const Duration(seconds: 5), () {
        if (!mounted) return;
        _tryPrefill();
        _pendingPrefill = null;
      });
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

  Future<void> _loadUrl(String text) async {
    var raw = text.trim();
    if (raw.isEmpty) return;
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'https://$raw';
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
  void _goHome() {
    if (mounted) Navigator.popUntil(context, (route) => route.isFirst);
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
    _cacheMissRetries = 0;
    _retryUrl = '';
    // A VPN-blocked account never got a controller: re-run the whole
    // init (which re-checks the VPN) instead of loading a URL.
    if (_vpnBlocked) {
      _init();
      return;
    }
    _freshLoad();
  }

  /// Log out of THIS account only: clears this profile's cookies and
  /// website data, then loads a fresh login page. Other accounts'
  /// profiles are untouched. In the shared fallback mode there is no
  /// per-account store, so this logs out of every account in the
  /// shared browser — the button label says so.
  Future<void> _freshLogin() async {
    try {
      if (_session != null) {
        await _session!.cookieManager.clearCookies();
        await _session!.dataManager.clearAllWebsiteData();
      } else {
        await WebViewCookieManager().clearCookies();
      }
    } catch (_) {
      // Cookies already clear or unavailable.
    }
    _retry();
  }

  /// Deletes THIS account's whole profile store (cookies, storage,
  /// cache) and reopens a fresh profile for it. Other accounts are
  /// untouched. The profile must be closed before Android lets it be
  /// deleted, so the session is closed first and the screen is
  /// rebuilt from a fresh profile afterwards.
  Future<void> _clearThisProfile() async {
    final session = _session;
    final profile = _profile;
    setState(() {
      _controller = null;
      _session = null;
      _profile = null;
      _initializing = true;
    });
    String message;
    try {
      await session?.close();
      await profile?.close();
      if (profile != null) {
        try {
          await profile.whenReleased
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          // Timed out waiting for the native store to release.
        }
      }
      final result = await ProfileBrowserService.deleteProfile(
          widget.account.profileName);
      message = result.deleted
          ? 'داده‌های مرورگر این حساب پاک شد.'
          : 'حذف کامل نشد (${result.status})؛ بعد از بستن کامل مرورگر دوباره تلاش کنید.';
    } catch (_) {
      message = 'پاک کردن داده‌های این حساب ناموفق بود.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
    await _init();
  }

  Future<void> _openExternal() async {
    final ok = await openExternalForAccount(context, widget.account);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مرورگر خارجی در دسترس نیست.')),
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
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (!didPop) _goHome();
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.home),
              tooltip: 'میز مدیریت',
              onPressed: _goHome,
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.account.displayName),
                Text(
                  _profileMode ? 'پروفایل جدا • ورود مخصوص این حساب' : 'مرورگر مشترک',
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
            actions: [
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
              IconButton(
                icon: const Icon(Icons.logout),
                tooltip: _profileMode
                    ? 'خروج از این حساب'
                    : 'خروج از همه حساب‌ها (مرورگر مشترک)',
                onPressed: _freshLogin,
              ),
              IconButton(
                icon: const Icon(Icons.open_in_browser),
                tooltip: 'باز کردن در مرورگر خارجی',
                onPressed: _openExternal,
              ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'بارگذاری دوباره',
                onPressed: _retry,
              ),
              PopupMenuButton<String>(
                tooltip: 'بیشتر',
                onSelected: (value) {
                  if (value == 'clear') {
                    _clearThisProfile();
                  } else if (value == 'info') {
                    _showProfileInfo();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'clear',
                    child: Text('پاک کردن داده‌های این حساب'),
                  ),
                  PopupMenuItem(
                    value: 'info',
                    child: Text('درباره پروفایل این حساب'),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              // Address bar.
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: TextField(
                  controller: _urlFieldController,
                  focusNode: _urlFieldFocus,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.left,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.lock_outline, size: 18),
                    hintText: 'https://…',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  onSubmitted: _loadUrl,
                ),
              ),
              if (_loading && !_blocked)
                LinearProgressIndicator(
                  value: _progress > 0 ? _progress / 100 : null,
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
                    if (_initializing && !_blocked)
                      const IgnorePointer(
                        child:
                            Center(child: CircularProgressIndicator()),
                      ),
                    if (_blocked)
                      _BlockedView(
                        errorText: _errorText,
                        url: _url,
                        account: widget.account,
                        profileMode: _profileMode,
                        vpnBlocked: _vpnBlocked,
                        onRetry: _retry,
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
  const _BlockedView({
    required this.errorText,
    required this.url,
    required this.account,
    required this.profileMode,
    this.vpnBlocked = false,
    required this.onRetry,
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
