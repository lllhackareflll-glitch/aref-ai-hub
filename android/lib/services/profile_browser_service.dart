import 'package:webview_all/webview_all.dart';

/// Owns the per-account browser profiles.
///
/// Each account gets one named, persistent profile (webview_all's
/// `WebViewProfile`, backed on Android by AndroidX WebKit's
/// MULTI_PROFILE feature). A profile owns its own website-data store:
/// cookies, localStorage, IndexedDB, cache and service-worker storage.
/// Two profiles never share a login, and a named profile's data
/// survives an app restart — reopening the same name restores the
/// same session.
///
/// This is the fix for the old bug: every account used to open in the
/// same Chrome Custom Tab / the same shared WebView, i.e. one cookie
/// jar for all accounts, so every Muse account showed the same
/// logged-in session. Multiple WebView widgets were never the fix —
/// they shared the same underlying store. Profiles are.
///
/// When the device's System WebView does not support named profiles,
/// `namedProfilesSupported` is false and the app falls back to the
/// shared WebView with a visible banner — it never pretends the
/// sessions are isolated when they are not.
class ProfileBrowserService {
  static bool? _namedProfilesSupported;
  static bool? _webViewAvailable;

  /// ONE shared capability probe (L3): [webViewAvailable] and
  /// [namedProfilesSupported] used to run getCapabilities() twice
  /// (15s each) back to back. The shared future is cleared on
  /// failure so a later retry re-probes instead of replaying the
  /// error (extra (d)).
  static Future<dynamic>? _probe;

  static Future<dynamic> _sharedProbe() {
    final probe = _probe ??= WebViewSession.getCapabilities()
        .timeout(const Duration(seconds: 15));
    return probe.catchError((Object e) {
      // Only clear when THIS future is still the cached one, so a
      // concurrent re-probe is not wiped.
      if (identical(_probe, probe)) _probe = null;
      throw e;
    });
  }

  /// Forget every cached capability result, so the next open
  /// re-probes (extra (d)). Call it from Retry and on app resume:
  /// installing WebView2 after a failed first probe must not
  /// report "unavailable" until restart.
  static void clearCapabilityCache() {
    _probe = null;
    _webViewAvailable = null;
    _namedProfilesSupported = null;
  }

  /// True when the platform WebView itself is usable at all.
  ///
  /// Distinct from [namedProfilesSupported]: a missing or broken
  /// WebView2 on Windows makes getCapabilities() throw, which means
  /// NO WebView (not even the shared fallback) can work. The caller
  /// must then show an "install WebView2" screen instead of creating
  /// a WebViewController — creating one crashes the app with
  /// "Null check operator used on a null value".
  static Future<bool> get webViewAvailable async {
    final cached = _webViewAvailable;
    if (cached != null) return cached;
    try {
      await _sharedProbe();
      _webViewAvailable = true;
      return true;
    } catch (_) {
      _webViewAvailable = false;
      return false;
    }
  }

  /// True when this device can run isolated named profiles.
  ///
  /// The capability probe has a timeout: if it hangs (a broken
  /// WebView2 on Windows, a wedged System WebView), the caller must
  /// fall back to the shared WebView instead of spinning forever —
  /// a hung probe is how the browser screen got stuck on a loading
  /// spinner before the login page ever appeared.
  static Future<bool> get namedProfilesSupported async {
    final cached = _namedProfilesSupported;
    if (cached != null) return cached;
    try {
      final caps = await _sharedProbe();
      final ok = caps.canClose &&
          caps.relatedControllers &&
          caps.namedProfiles &&
          caps.supports(WebViewSessionMode.shared);
      _namedProfilesSupported = ok;
      return ok;
    } catch (_) {
      _namedProfilesSupported = false;
      return false;
    }
  }

  /// Opens (or reopens) the persistent profile with this name.
  /// Returns null when profiles are unsupported on this device, or
  /// when creating the profile hangs (timeout) — the caller then
  /// falls back to the shared WebView instead of hanging.
  static Future<WebViewProfile?> openProfile(String profileName) async {
    try {
      return await WebViewProfile.create(name: profileName)
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
  }

  /// Deletes a profile's whole website-data store (cookies, storage,
  /// cache) for ONE account only. Other profiles are untouched.
  ///
  /// Android cannot delete a profile that is loaded in the current
  /// process, so the caller must close the profile's sessions and
  /// the profile itself first (see ProfileBrowserScreen._clearThisProfile).
  /// Returns (deleted, status-name) so the caller can explain the
  /// outcome honestly instead of claiming success.
  static Future<({bool deleted, String status})> deleteProfile(
      String profileName) async {
    try {
      // 10s budget: a wedged platform call must not hang the
      // delete flow (the caller then reports the failure instead
      // of spinning). The catch below turns a timeout into the
      // same (false, 'error') the callers already handle.
      final result = await WebViewProfileManager()
          .requestDeletion(profileName)
          .timeout(const Duration(seconds: 10));
      return (deleted: result.isDeleted, status: result.status.name);
    } catch (_) {
      return (deleted: false, status: 'error');
    }
  }
}
