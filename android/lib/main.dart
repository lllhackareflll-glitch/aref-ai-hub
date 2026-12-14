import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';
import 'council/council_backend_client.dart';
import 'council/council_code_service.dart';
import 'council/council_settings.dart';
import 'council/screens/council_session_screen.dart';
import 'models/account.dart';
import 'screens/agent_chat_screen.dart';
import 'screens/announcements_screen.dart';
import 'screens/backup_screen.dart';
import 'screens/license_screen.dart';
import 'screens/messenger_screen.dart';
import 'screens/settings_screen.dart';
import 'services/api_client.dart';
import 'services/account_service.dart';
import 'services/backup_service.dart';
import 'services/confirmation_service.dart';
import 'services/license_service.dart';
import 'services/notification_service.dart';
import 'services/os_notification_service.dart';
import 'services/os_notification_target.dart';
import 'services/proxy_service.dart';
import 'services/agent_lock_service.dart';
import 'services/trial_service.dart';
import 'services/windows_tray_service.dart';
import 'widgets/app_lock_gate.dart';
import 'widgets/background_sync_host.dart';
import 'widgets/loading_page.dart';
import 'widgets/auto_update_host.dart';
import 'widgets/email_auth_gate.dart';
import 'widgets/terms_gate.dart';
import 'widgets/monthly_usage_bar.dart';
import 'package:turkbot_fg/turkbot_fg.dart';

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

/// Item 5: cold start from a notification tap — set in main()
/// from the launch details, consumed by _RootGate once it has
/// decided licensed / trial (never on the license wall).
OsNotificationLaunch? _pendingNotificationLaunch;

/// Item 5: re-run the root gate's license check (set by
/// _RootGateState, so a license activated from a notification
/// route lands on the dashboard instead of a stale license
/// screen).
Future<void> Function()? _rerunRootGateCheck;

/// Desktop behind a proxy (1.1.74 Linux gate): Dart's HttpClient
/// ignores http_proxy/https_proxy env vars, so on a machine whose
/// only egress is a proxy every backend call timed out
/// («بک‌اند پاسخ نداد») while curl worked. Honour the standard
/// env vars when present; no env = direct, unchanged behaviour.
class _EnvProxyOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = HttpClient.findProxyFromEnvironment;
    return client;
  }
}

/// 1.1.75 background-sync engine entrypoint: started by the
/// foreground service after the app is swiped away / on boot,
/// so hidden webviews + probes + shade notifications survive
/// app close. Force-stop still kills everything (Android rule).
@pragma('vm:entry-point')
Future<void> backgroundSyncMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    NotificationService.osNotifier =
        OsNotificationService.showForNotification;
    NotificationService.osCanceller = OsNotificationService.cancelFor;
    await OsNotificationService.init(
      onAction: _handleOsNotificationAction,
    );
  } catch (_) {}
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: BackgroundSyncHost(child: SizedBox.expand()),
  ));
}

Future<void> main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Foreground engine owns sync now; stop any background
  // engine the service started after swipe/boot (no doubles).
  unawaited(TurkbotFg.stopBackgroundEngine());
  if (Platform.environment.keys.any(
      (k) => k.toLowerCase().endsWith('_proxy'))) {
    HttpOverrides.global = _EnvProxyOverrides();
  }
  await WindowsTrayService.init();
  for (final a in args) {
    if (a.startsWith('turkbot://')) {
      await ConfirmationService().handleDeepLink(a);
    }
  }
  // Launch-time council auto-activation (Item 1a). Best-effort
  // and never blocks startup: any failure is silent and the
  // manual CB- field in the council section stays the fallback.
  // The council home screen runs the same check on every open.
  unawaited(_activatePendingCouncilCode());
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
    await ProxyService.applyToAndroidWebView().timeout(
      const Duration(seconds: 5),
    );
  } catch (_) {
    // Proxy not applied; the app keeps its previous behaviour.
  }
  // ---- Item 5: live (local) OS notifications ----
  // Wired before runApp, so no event created afterwards can miss
  // the OS mirror. All of it is best-effort: any failure leaves
  // the in-app notification centre working on its own, and the
  // app never blocks startup on notifications.
  try {
    NotificationService.osNotifier =
        OsNotificationService.showForNotification;
    NotificationService.osCanceller = OsNotificationService.cancelFor;
    await OsNotificationService.init(
      onAction: _handleOsNotificationAction,
    );
    _pendingNotificationLaunch =
        await OsNotificationService.consumeLaunchTarget();
    // 1.1.54: ask for the notification permission at startup
    // (every launch until granted), not only when the first
    // notification happens to be created.
    unawaited(OsNotificationService.ensurePermission());
  } catch (_) {
    // OS notifications stay off; in-app notifications unaffected.
  }
  // Item 5: warn once when the stored license is about to expire
  // (fire-and-forget; the check itself never throws).
  unawaited(LicenseService().checkExpiringAndNotify());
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
      // 1.1.73: never toast raw internal errors (Aref
      // 05:32 dashboard: «Null check operator used on a
      // null value»). Log only; the app keeps running.
      final context = _rootNavigatorKey.currentContext;
      if (context != null &&
          !error.toString().contains('Null check operator')) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطایی رخ داد: $error')),
        );
      }
    },
  );
}

/// Item 5: the ONE place that handles OS notification responses
/// while the app is alive (foreground callback of
/// OsNotificationService; the background-isolate twin lives in
/// os_notification_service.dart and only records replies /
/// deletes — it never navigates).
Future<void> _handleOsNotificationAction(
  OsNotificationAction action,
) async {
  try {
    switch (action.kind) {
      case OsNotificationActionKind.markRead:
        await NotificationService().delete(action.target.notificationId);
        await OsNotificationService.cancelFor(
          action.target.notificationId,
        );
        break;
      case OsNotificationActionKind.reply:
        final text = action.replyText;
        if (text != null && text.isNotEmpty) {
          // Android inline reply: record it WITHOUT opening the
          // app (account: saved to the thread + staged for the
          // workspace; council: staged for the session composer).
          await OsNotificationService.saveInlineReply(
            action.target,
            text,
          );
          final context = _rootNavigatorKey.currentContext;
          if (context != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(action.target.kind ==
                        OsNotificationKind.council
                    ? 'پاسخ ذخیره شد — با باز کردن جلسه شورا، در کادر پیام می‌آید.'
                    : 'پاسخ ثبت شد — با باز کردن فضای کاری، در سایت ارسال می‌شود.'),
              ),
            );
          }
        } else {
          // No inline input (the device does not support inline
          // reply): open the target with the composer focused.
          await _openNotificationTarget(
            action.target,
            focusComposer: true,
          );
        }
        break;
      case OsNotificationActionKind.tap:
        await _openNotificationTarget(action.target);
        break;
    }
  } catch (_) {}
}

/// Item 5: open the right place for an OS notification target —
/// always that notification's own account / session, never
/// another account's workspace (per-account isolation).
Future<void> _openNotificationTarget(
  OsNotificationTarget target, {
  bool focusComposer = false,
}) async {
  final navigator = _rootNavigatorKey.currentState;
  if (navigator == null) return;
  // Never bypass the app-password lock from a notification tap.
  if (!AgentLockService.isUnlocked(AgentLockService.appLockId)) {
    _pendingNotificationLaunch = OsNotificationLaunch(target: target);
    return;
  }
  try {
    switch (target.kind) {
      case OsNotificationKind.council:
        final sessionId = target.targetId;
        if (sessionId == null) return;
        await navigator.push(
          MaterialPageRoute(
            builder: (_) => CouncilSessionScreen(
              sessionId: sessionId,
              focusComposer: focusComposer,
            ),
          ),
        );
        break;
      case OsNotificationKind.license:
      case OsNotificationKind.system:
        // The license screen's onActivated re-runs the root gate
        // and pops this route, so an activation lands on the
        // dashboard instead of a stale license screen.
        await navigator.push(
          MaterialPageRoute(
            builder: (_) => LicenseScreen(
              onActivated: () {
                _rerunRootGateCheck?.call();
                _rootNavigatorKey.currentState?.pop();
              },
            ),
          ),
        );
        break;
      case OsNotificationKind.announcement:
        await navigator.push(
          MaterialPageRoute(
            builder: (_) => const AnnouncementsScreen(),
          ),
        );
        break;
      case OsNotificationKind.confirmation:
      case OsNotificationKind.backup:
        await navigator.push(
          MaterialPageRoute(
            builder: (_) => const SettingsScreen(),
          ),
        );
        break;
      case OsNotificationKind.account:
        final accountId = target.accountId;
        if (accountId == null) return;
        final accounts = await ApiClient().listAccounts();
        AgentAccount? account;
        for (final a in accounts) {
          if (a.id == accountId) account = a;
        }
        if (account == null) {
          final context = _rootNavigatorKey.currentContext;
          if (context != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('این حساب دیگر وجود ندارد.'),
              ),
            );
          }
          return;
        }
        await navigator.push(
          MaterialPageRoute(
            builder: (_) => AgentChatScreen(
              account: account!,
              showBackButton: true,
              focusComposer: focusComposer,
            ),
          ),
        );
        break;
    }
  } catch (_) {}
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
      // 1.1.65: guarantee a Material ancestor for EVERY InkWell
      // in the tree. Screens built on gradient Containers /
      // transparent Scaffolds had InkWells with no Material
      // ancestor; InkState._build then null-checked inside
      // Material.of and the whole page became stacked error
      // cards («Null check operator used on a null value»,
      // Aref video 2026-12-13 17:10).
      builder: (context, child) => Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            const MonthlyUsageBar(),
            Expanded(
              child: child ?? const Scaffold(body: LoadingPage()),
            ),
          ],
        ),
      ),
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
        // One visual style everywhere (Aref 2026-12-13): every
        // section looks like home - same app bar, cards,
        // buttons, menus, switches and fields.
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0E1526),
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF0E1526),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFD4AF37),
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
          ),
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: const Color(0xFF0E1526),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12)),
        ),
        // Aref 2026-12-14: every on/off switch green = فعال,
        // red = غیرفعال, everywhere both platforms.
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? Colors.green
                  : Colors.red),
          trackColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? Colors.green.withOpacity(0.45)
                  : Colors.red.withOpacity(0.45)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12)),
        ),
        listTileTheme: const ListTileThemeData(
          iconColor: Color(0xFFD4AF37),
        ),
      ),
      // App password first (create on first run, required on
      // every launch, security-question recovery), then the
      // license/trial root gate.
      // Terms acceptance first (phone equivalent of the Windows
      // installer «قبول قوانین» checkbox), then app password.
      home: const TermsGate(
          child: EmailAuthGate(
              child: AppLockGate(
                  child: AutoUpdateHost(child: BackgroundSyncHost(child: _RootGate()))))),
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
    // Item 5: let a license activated from a notification route
    // re-run this gate (see _openNotificationTarget).
    _rerunRootGateCheck = _check;
    _check();
    _maybeOfferBackupRestore();
  }

  @override
  void dispose() {
    _rerunRootGateCheck = null;
    super.dispose();
  }

  /// Item 2 (C4): first-login restore offer. Secondary path — the
  /// primary path is the offer in AccountScreen right after
  /// sign-in. Only fires when signed in + this install has no
  /// local data + a server backup exists; opens BackupScreen when
  /// the user taps «بازیابی».
  Future<void> _maybeOfferBackupRestore() async {
    await Future<void>.delayed(const Duration(seconds: 1));
    if (!mounted) return;
    final restore = await BackupService.maybeOfferRestore(context);
    if (restore && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const BackupScreen()),
      );
    }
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
    bool autoActivated = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        autoActivated = await _license
            .tryAutoActivate(await AccountService().currentEmail);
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
    // Item 5: cold start from a notification tap — route once
    // the gate has decided, and only past the gate (licensed /
    // trial). On the license wall the launch stays pending for
    // the next successful check (e.g. after activation).
    if (autoActivated && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          builder: (ctx) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('لایسنس فعال شد ✅'),
              content: const Text(
                  'لایسنس شما خودکار فعال شد. برای اعمال کامل، برنامه راه‌اندازی مجدد می‌شود.'),
              actions: [
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    runApp(const ArefAiHubApp());
                  },
                  child: const Text('راه‌اندازی مجدد'),
                ),
              ],
            ),
          ),
        );
      });
    }
    final launch = _pendingNotificationLaunch;
    if (launch != null && mounted && (licensed || trial)) {
      _pendingNotificationLaunch = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openNotificationTarget(
          launch.target,
          focusComposer: launch.focusComposer,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final licensed = _licensed;
    if (licensed == null) {
      return const Scaffold(body: LoadingPage());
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
                const Text('T U R K   B O T',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                        fontSize: 30, fontWeight: FontWeight.w800)),
                const Text('aref',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                        color: Color(0xFFFBBF24),
                        fontSize: 16,
                        letterSpacing: 6)),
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
                        TurkLoading(),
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
    if (_showLicense) {
      return LicenseScreen(
        onActivated: _check,
        onBack: () => setState(() => _showLicense = false),
      );
    }
    // 1.1.55: plan/free time ended — NO blocking license page.
    // The user enters, sees own work/data/settings and can buy/
    // renew; paid features stay disabled until renewal.
    return MessengerScreen(
      expiredMode: true,
      onGoToLicense: () => setState(() => _showLicense = true),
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
        // One visual style everywhere (Aref 2026-12-13): every
        // section looks like home - same app bar, cards,
        // buttons, menus, switches and fields.
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0E1526),
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF0E1526),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFD4AF37),
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
          ),
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: const Color(0xFF0E1526),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12)),
        ),
        // Aref 2026-12-14: every on/off switch green = فعال,
        // red = غیرفعال, everywhere both platforms.
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? Colors.green
                  : Colors.red),
          trackColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? Colors.green.withOpacity(0.45)
                  : Colors.red.withOpacity(0.45)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12)),
        ),
        listTileTheme: const ListTileThemeData(
          iconColor: Color(0xFFD4AF37),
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

/// One-shot launch-time council auto-activation (Item 1a): picks up
/// a CB- code the Telegram bot registered for this device, validates
/// it locally and activates it. Silent on every failure.
Future<void> _activatePendingCouncilCode() async {
  try {
    final settings = await CouncilSettings.load();
    if (!settings.isBackendConfigured) return;
    final deviceId = await CouncilCodeService.deviceId();
    if (deviceId.isEmpty) return;
    final client =
        CouncilBackendClient(baseUrl: settings.normalizedBaseUrl);
    final pending = await client.getPendingCode(deviceId);
    if (pending == null) return;
    final result = await CouncilCodeService().validate(pending.code);
    if (!result.valid) return;
    await CouncilCodeService().activate(pending.code);
    try {
      await client.consumePendingCode(
          deviceId: deviceId, code: pending.code);
    } catch (_) {
      // Best-effort: local activation stands; the council screen's
      // check retries the consume.
    }
  } catch (_) {
    // Silent: manual entry stays the fallback.
  }
}
