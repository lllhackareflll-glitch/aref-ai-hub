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

  /// Capability result, non-nullable with false defaults
  /// (finding 25): a failed probe yields "nothing supported"
  /// instead of a dynamic/null that crashes a caller.
  static const _noCaps = (
    canClose: false,
    relatedControllers: false,
    namedProfiles: false,
    sharedMode: false,
  );

  /// ONE shared capability probe (L3): [webViewAvailable] and
  /// [namedProfilesSupported] used to run getCapabilities() twice
  /// (15s each) back to back. The shared future is memoised for
  /// the session (finding 26): a failed probe is KEPT (all-false
  /// caps), never cleared and re-probed immediately — the Retry
  /// button (via [clearCapabilityCache]) is the only re-probe.
  /// The probe gets a 5s timeout (finding 26).
  static Future<
      ({
        bool canClose,
        bool relatedControllers,
        bool namedProfiles,
        bool sharedMode,
      })>? _probe;

  static Future<
      ({
        bool canClose,
        bool relatedControllers,
        bool namedProfiles,
        bool sharedMode,
      })> _sharedProbe() {
    final probe = _probe ??= WebViewSession.getCapabilities()
        .timeout(const Duration(seconds: 5))
        .then<({
          bool canClose,
          bool relatedControllers,
          bool namedProfiles,
          bool sharedMode,
        })>((dynamic caps) {
      try {
        return (
          canClose: caps.canClose == true,
          relatedControllers: caps.relatedControllers == true,
          namedProfiles: caps.namedProfiles == true,
          sharedMode: caps.supports(WebViewSessionMode.shared) == true,
        );
      } catch (_) {
        return _noCaps;
      }
    }).catchError((Object _) => _noCaps);
    return probe;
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
  ///
  /// Non-nullable (finding 25): a failed probe reports all-false
  /// caps, so "available" is false rather than a crash. Any
  /// capability answering true means a WebView exists.
  static Future<bool> get webViewAvailable async {
    final cached = _webViewAvailable;
    if (cached != null) return cached;
    final caps = await _sharedProbe();
    final ok = caps.canClose ||
        caps.relatedControllers ||
        caps.namedProfiles ||
        caps.sharedMode;
    _webViewAvailable = ok;
    return ok;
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
    final caps = await _sharedProbe();
    final ok = caps.canClose &&
        caps.relatedControllers &&
        caps.namedProfiles &&
        caps.sharedMode;
    _namedProfilesSupported = ok;
    return ok;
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
  ///
  /// A profile that was never created (the account's workspace was
  /// never opened) reports status 'notFound'. That is NOT a failure:
  /// there is no browser data to delete, so the cleanup goal is
  /// already met and the caller may proceed to delete the account.
  /// Only a profile that still exists and still holds data
  /// ('pending', 'requiresRestart', 'error') blocks the delete.
  static Future<({bool deleted, String status})> deleteProfile(
      String profileName) async {
    // 1.1.71: retry while busy/pending — hidden view close
    // is async; a single attempt dead-ended with (busy).
    for (var attempt = 0; attempt < 6; attempt++) {
    try {
      // 10s budget: a wedged platform call must not hang the
      // delete flow (the caller then reports the failure instead
      // of spinning). The catch below turns a timeout into the
      // same (false, 'error') the callers already handle.
      final result = await WebViewProfileManager()
          .requestDeletion(profileName)
          .timeout(const Duration(seconds: 10));
      final status = result.status.name;
      // 'notFound' = no such profile (workspace never opened):
      // nothing to delete, so the cleanup is complete.
      if (!result.isDeleted && status == 'notFound') {
        return (deleted: true, status: status);
      }
      if (result.isDeleted) return (deleted: true, status: status);
      if (attempt < 5) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      return (deleted: false, status: status);
    } catch (_) {
      if (attempt < 5) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      return (deleted: false, status: 'error');
    }
    }
    return (deleted: false, status: 'error');
  }

  /// Short Persian retry hint for a profile-delete failure, so the
  /// caller shows the right advice for the actual status instead
  /// of a generic "close the browser" line.
  static String deleteFailureHint(String status) {
    switch (status) {
      case 'requiresRestart':
        return 'برای حذف کامل، اپ را کاملاً ببندید و دوباره باز کنید، بعد دوباره تلاش کنید.';
      case 'pending':
        return 'مرورگر این حساب هنوز باز است؛ فضای کاری‌اش را ببندید و دوباره تلاش کنید.';
      default:
        return 'بعد از بستن کامل مرورگر دوباره تلاش کنید.';
    }
  }
}
