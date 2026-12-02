import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';
import 'screens/license_screen.dart';
import 'screens/messenger_screen.dart';
import 'services/license_service.dart';
import 'services/proxy_service.dart';
import 'services/trial_service.dart';

/// Startup is wrapped so a failure never leaves the user with a
/// silent black window: widget errors render a readable error view,
/// and uncaught async errors fall back to a startup error screen
/// with the error text and a retry button.

/// True once the app has rendered its first frame. The zone
/// handler (D3) only replaces the whole app with the startup
/// error screen BEFORE this flips; afterwards errors are logged
/// + shown as a SnackBar instead.
bool _startupComplete = false;

/// Root navigator, so the zone handler can show a SnackBar for a
/// post-startup uncaught error without a BuildContext (D3).
final _rootNavigatorKey = GlobalKey<NavigatorState>();
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // If the user enabled the VPN's local proxy (Settings →
  // پروکسی فیلترشکن), hand it to WebView2 before any WebView is
  // created, so the in-app browser uses the VPN even when the VPN
  // has no System Proxy / TUN mode. This used to be fire-and-
  // forget: the first WebView could be created before the env var
  // landed and run WITHOUT the proxy until restart (L14). Await
  // it now, capped at 5s — a timeout only means the proxy is not
  // applied, never a blocked startup.
  try {
    await ProxyService.applyToWebView2().timeout(
      const Duration(seconds: 5),
    );
  } catch (_) {
    // Proxy not applied; the app keeps its previous behaviour.
  }
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return _StartupErrorView(details: details);
  };
  runZonedGuarded(
    () => runApp(const ArefAiHubApp()),
    (Object error, StackTrace stack) {
      // Startup-only fallback (D3): an uncaught error AFTER the
      // app has started used to replace the WHOLE app with the
      // startup error screen. After startup, log + show a
      // SnackBar instead; only a pre-startup error rebuilds the
      // error app.
      if (!_startupComplete) {
        runApp(_StartupErrorApp(error: error, stack: stack));
        return;
      }
      debugPrint('Uncaught async error: $error\n$stack');
      final context = _rootNavigatorKey.currentContext;
      if (context != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطایی رخ داد: $error')),
        );
      }
    },
  );
}

class ArefAiHubApp extends StatelessWidget {
  const ArefAiHubApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Mark startup complete after the first frame, so the zone
    // handler (D3) stops replacing the whole app on later errors.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startupComplete = true;
    });
    return MaterialApp(
      navigatorKey: _rootNavigatorKey,
      title: 'TurkBot',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa'),
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF05070F),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFD4AF37), // gold accent
          surface: Color(0xFF0E1526),
        ),
      ),
      home: const _RootGate(),
    );
  }
}

/// App root: license or daily free plan, then the dashboard.
///
/// - Valid license (from the Telegram bot) → Dashboard.
/// - No license but today's 30-minute free plan still has time
///   → Dashboard in trial mode (with a countdown banner showing
///   the remaining minutes; the plan resets every day).
/// - No license and today's free plan is used up → License screen.
/// The free plan is started on first launch without a license;
/// the bot (which receives the device ID) is the authority for
/// licenses — see TrialService.
class _RootGate extends StatefulWidget {
  const _RootGate();
  @override
  State<_RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<_RootGate> {
  final _license = LicenseService();
  static const _storage = FlutterSecureStorage();
  /// Finding 30: cached trial flag, written whenever the trial
  /// status is positively known. On a timeout the gate falls back
  /// to this instead of showing the license wall on no evidence.
  static const _cachedTrialKey = 'turkbot_trial_active_cached';
  bool? _licensed; // null = still checking
  bool _trialActive = false;
  bool _showLicense = false; // user tapped "get license" in the trial banner
  /// Finding 30: the trial was entered from the cached flag after
  /// a timeout — show a non-blocking "در حال بررسی…" state with a
  /// Retry button instead of pretending the check succeeded.
  bool _checkingTimedOut = false;
  /// Finding 30: the check timed out with no cached trial to fall
  /// back on — show a checking screen with Retry, never the
  /// license wall on a timeout alone.
  bool _checkTimedOut = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    // A storage failure here must never leave the app on its
    // loading spinner forever (_licensed stays null -> spinner).
    // On ANY error, fall through to the License screen: the user
    // can proceed and enter a key.
    // A HUNG platform channel (DeviceInfo / secure storage) used
    // to spin forever too — catch only handles throws (L7). The
    // whole check gets a 10s budget with one retry; on timeout the
    // license screen shows instead of a spinner.
    //
    // Finding 30: a timeout is NOT evidence of "no license, no
    // trial". Only a check that positively returns licensed=false
    // and trial=false shows the license wall. On timeout the gate
    // falls back to the cached trial flag (written whenever the
    // trial status was positively known); a cached active trial
    // enters trial mode with a "در حال بررسی…" state + Retry, and
    // a timeout with no cache shows a checking screen with Retry.
    bool licensed = false;
    bool trial = false;
    bool timedOut = false;
    bool positiveResult = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        licensed = await _license.hasValidLicense().timeout(
              const Duration(seconds: 10),
              onTimeout: () => throw TimeoutException('license check'),
            );
        if (!licensed) {
          await TrialService.startTrialIfNeeded().timeout(
                const Duration(seconds: 10),
              );
          // Single license evaluation per start: pass the result
          // in instead of isTrialActive() calling
          // hasValidLicense() a second time (L7).
          trial = await TrialService.isTrialActive(licensed: licensed)
              .timeout(const Duration(seconds: 10));
        }
        positiveResult = true;
        break;
      } on TimeoutException {
        licensed = false;
        trial = false;
        timedOut = true;
        // Retry once; the next pass is the last chance before
        // falling back to the cached trial flag.
      } catch (_) {
        licensed = false;
        trial = false;
        timedOut = true;
        // Storage/platform error: retry once like a timeout, and
        // never show the license wall on no evidence (Finding 30) —
        // a transient check failure must not lock a paying user
        // out of an app whose stored key is still valid.
      }
    }
    if (positiveResult) {
      try {
        await _storage.write(
            key: _cachedTrialKey, value: trial ? 'true' : 'false');
      } catch (_) {}
    } else if (timedOut) {
      try {
        final cached = await _storage.read(key: _cachedTrialKey);
        if (cached == 'true') trial = true;
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _licensed = licensed;
        _trialActive = trial;
        _showLicense = false;
        _checkingTimedOut = timedOut && trial;
        _checkTimedOut = timedOut && !positiveResult && !trial;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final licensed = _licensed;
    if (licensed == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    // Finding 30: timed out with nothing cached — a checking
    // screen with Retry, never the license wall on a timeout.
    if (_checkTimedOut) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                const Text(
                  'در حال بررسی وضعیت لایسنس…',
                  style: TextStyle(fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'بررسی طول کشید؛ هنوز مشخص نیست لایسنس دارید یا نه.',
                  style: TextStyle(color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _check,
                  child: const Text('تلاش دوباره'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (licensed == true) {
      return const MessengerScreen();
    }
    if (_trialActive && !_showLicense) {
      final messenger = MessengerScreen(
        trialMode: true,
        onTrialExpired: _check,
        onGoToLicense: () => setState(() => _showLicense = true),
      );
      if (!_checkingTimedOut) return messenger;
      // Trial entered from the cached flag after a timeout:
      // non-blocking "checking…" banner with Retry on top.
      return Scaffold(
        body: Column(
          children: [
            Container(
              width: double.infinity,
              color: const Color(0xFF4A3600),
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child:
                        CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'در حال بررسی وضعیت لایسنس…',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: _check,
                    child: const Text('تلاش دوباره'),
                  ),
                ],
              ),
            ),
            Expanded(child: messenger),
          ],
        ),
      );
    }
    return LicenseScreen(
      onActivated: _check,
      // A trial user who opened the license screen from the banner
      // can go back to use the remaining trial time; a user whose
      // trial is over has no way back without a license.
      onBack: _trialActive
          ? () => setState(() => _showLicense = false)
          : null,
    );
  }
}

/// Shown in place of a widget that threw during build, instead of a
/// blank or red screen.
class _StartupErrorView extends StatelessWidget {
  final FlutterErrorDetails details;
  const _StartupErrorView({required this.details});

  @override
  Widget build(BuildContext context) {
    // First lines of the stack trace, so the exact location can
    // be read from a screenshot — a bare "Null check operator"
    // tells us nothing about WHERE it happened.
    final stackLines = (details.stack?.toString() ?? '')
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .take(6)
        .join('\n');
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0xFF05070F),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.error_outline,
                  color: Color(0xFFD4AF37), size: 48),
              const SizedBox(height: 16),
              const Text(
                'برنامه با خطا مواجه شد',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                details.exceptionAsString(),
                style: const TextStyle(color: Colors.grey),
                textAlign: TextAlign.center,
              ),
              if (stackLines.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  stackLines,
                  style: const TextStyle(color: Colors.grey, fontSize: 11),
                  textAlign: TextAlign.left,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 16),
              ElevatedButton(
                // Finding 23: a retry is a fresh startup — reset
                // the flag first so a second startup error is
                // again treated as a startup error (error screen),
                // not as a post-startup SnackBar.
                onPressed: () {
                  _startupComplete = false;
                  runApp(const ArefAiHubApp());
                },
                child: const Text('تلاش دوباره'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fallback app shown when an uncaught error escapes startup.
class _StartupErrorApp extends StatelessWidget {
  final Object error;
  final StackTrace stack;
  const _StartupErrorApp({required this.error, required this.stack});

  @override
  Widget build(BuildContext context) {
    // On Windows a "Null check operator used on a null value" at
    // startup almost always means the WebView2 Runtime is missing
    // or broken: the in-app browser cannot be created at all. Say
    // so plainly and offer the download, instead of a cryptic
    // null error with no way forward.
    //
    // WebView2 is WINDOWS-ONLY. On Android a null check is a
    // different bug entirely — showing the Windows WebView2
    // download on a phone is nonsense (reported 2026-11-30).
    // So the WebView2 diagnosis applies only on Windows; on
    // mobile the message is generic and there is no WebView2
    // download button.
    final isWindows = Platform.isWindows;
    final isWebView2Error = isWindows &&
        (error.toString().contains('Null check operator') ||
            error.toString().contains('WebView2'));
    // First lines of the stack trace, so the exact location can
    // be read from a screenshot — a bare "Null check operator"
    // tells us nothing about WHERE it happened.
    final stackLines = stack
        .toString()
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .take(6)
        .join('\n');
    return MaterialApp(
      title: 'TurkBot',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa'),
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF05070F),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFD4AF37),
          surface: Color(0xFF0E1526),
        ),
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.error_outline,
                    color: Color(0xFFD4AF37), size: 48),
                const SizedBox(height: 16),
                const Text(
                  'TurkBot باز نشد',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  error.toString(),
                  style: const TextStyle(color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  isWebView2Error
                      ? 'مرورگر داخلی باز نشد — Microsoft Edge WebView2 Runtime روی کامپیوتر نصب نیست یا خراب است. آن را نصب کنید و دوباره تلاش کنید.'
                      : isWindows
                          ? 'اگر این خطا درباره WebView2 است، Microsoft Edge WebView2 Runtime را نصب کنید و دوباره تلاش کنید.'
                          : 'خطایی در راه‌اندازی رخ داد. «تلاش دوباره» را بزنید؛ اگر دوباره همین خطا آمد، از این صفحه اسکرین‌شات بگیرید و بفرستید تا دقیق بررسی کنم.',
                  style: const TextStyle(color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
                if (stackLines.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    stackLines,
                    style:
                        const TextStyle(color: Colors.grey, fontSize: 11),
                    textAlign: TextAlign.left,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 16),
                if (isWebView2Error) ...[
                  ElevatedButton(
                    onPressed: () => launchUrl(
                        Uri.parse(
                            'https://go.microsoft.com/fwlink/p/?LinkId=2124703'),
                        mode: LaunchMode.externalApplication),
                    child: const Text('دانلود WebView2 Runtime'),
                  ),
                  const SizedBox(height: 12),
                ],
                ElevatedButton(
                  // Finding 23: a retry is a fresh startup — reset
                  // the flag first (see _StartupErrorView).
                  onPressed: () {
                    _startupComplete = false;
                    runApp(const ArefAiHubApp());
                  },
                  child: const Text('تلاش دوباره'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
