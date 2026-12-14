import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:file_picker/file_picker.dart';
import 'package:webview_all/webview_all.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/bg_sync_diagnostics.dart';
import '../services/data_usage_service.dart';
import '../services/secretary_service.dart';
import '../services/confirmation_service.dart';
import '../services/notification_service.dart';
import '../services/os_notification_service.dart';
import '../services/profile_browser_service.dart';
import '../services/provider_urls.dart';
import '../services/safe_decode.dart';
import '../services/thread_service.dart';
import '../services/unread_detector.dart';
import '../services/vpn_guard_service.dart';
import 'package:turkbot_fg/turkbot_fg.dart';
import '../services/workspace_capture_service.dart';
import '../services/web_notification_bridge.dart';

/// Background sync (1.1.55, user order): on app start, preload
/// EVERY logged-in web account/agent (WhatsApp, Telegram,
/// Instagram, Gmail, AI agents, ...) in a hidden off-screen
/// WebView with its own profile, keep it alive while the app
/// runs (minimized on Windows / backgrounded on Android), poll
/// the page title unread count + capture new agent replies,
/// and raise a notification with sound — WITHOUT the user
/// opening each app/section first.
///
/// Honest limits: this lives inside the app process. If the
/// user fully closes TurkBot, or Android kills it, sync stops
/// until the next launch (autostart on Windows helps). Sites
/// that never put an unread count in the title and are not
/// capturable chat pages cannot be detected this way.
/// VPN-gated accounts are skipped here (never load without VPN).
class BackgroundSyncHost extends StatefulWidget {
  final Widget child;
  const BackgroundSyncHost({super.key, required this.child});

  static const enabledKey = 'turkbot_background_sync_enabled';

  /// Accounts whose foreground section is currently open
  /// (1.1.57). WhatsApp Web allows ONE active window per
  /// companion session: when the hidden background view and
  /// the foreground section both held the same profile, one
  /// was parked on the "open in another window" screen and
  /// silently stopped receiving messages — a root cause of
  /// "no notification" on both platforms. The foreground
  /// screen registers here; the background view for that
  /// account suspends (session closed) while it is open and
  /// resumes + reclaims the session after it closes.
  static final Set<String> foregroundAccounts = {};

  static void foregroundOpened(String accountId) =>
      foregroundAccounts.add(accountId);

  /// Close hidden view for an account before deleting its
  /// profile data (1.1.71 busy fix): profile deletion fails
  /// while the hidden WebView holds it.
  static final Set<String> closedAccounts = {};
  static void closeAccount(String accountId) =>
      closedAccounts.add(accountId);
  static void foregroundClosed(String accountId) =>
      foregroundAccounts.remove(accountId);

  static Future<bool> isEnabled() async {
    try {
      return await const FlutterSecureStorage()
              .read(key: enabledKey) !=
          'false';
    } catch (_) {
      return true;
    }
  }

  static Future<void> setEnabled(bool v) async {
    try {
      await const FlutterSecureStorage()
          .write(key: enabledKey, value: v ? 'true' : 'false');
    } catch (_) {}
  }

  /// Windows autostart (HKCU Run key) toggle for Settings.
  static Future<bool> autostartEnabled() async {
    if (!Platform.isWindows) return false;
    try {
      final r = await Process.run('reg', [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
        '/v',
        'TurkBot',
      ]);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setAutostart(bool v) async {
    if (!Platform.isWindows) return;
    try {
      if (v) {
        await Process.run('reg', [
          'add',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
          '/v',
          'TurkBot',
          '/t',
          'REG_SZ',
          '/d',
          '"${Platform.resolvedExecutable}"',
          '/f',
        ]);
      } else {
        await Process.run('reg', [
          'delete',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
          '/v',
          'TurkBot',
          '/f',
        ]);
      }
    } catch (_) {}
  }

  @override
  State<BackgroundSyncHost> createState() => _BackgroundSyncHostState();
}

class _BgView {
  final AgentAccount account;
  WebViewController? controller;
  WebViewProfile? profile;
  WebViewSession? session;
  UnreadProbe? lastProbe;
  bool opening = false;
  int ticks = 0;
  final Set<String> seenMedia = {};

  // 1.1.63 self-reporting state (Settings + persisted log).
  String state = 'opening';
  String detail = '';
  bool sharedMode = false;
  DateTime? lastProbeAt;
  DateTime? lastOkProbeAt;
  int probeFailures = 0;
  bool catchUpDone = false;
  _BgView(this.account);

  BgAccountStatus get status => BgAccountStatus(
        accountId: account.id,
        accountName: account.displayName,
        providerSlug: account.providerSlug,
        state: state,
        detail: detail,
        unreadCount: lastProbe?.count ?? 0,
        lastProbeAt: lastProbeAt,
      );
}

class _BackgroundSyncHostState extends State<BackgroundSyncHost>
    with WidgetsBindingObserver {
  final List<_BgView> _views = [];
  Timer? _timer;
  bool _started = false;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  /// Returning from an external browser confirmation/login:
  /// reload every hidden account view so its session/login
  /// state refreshes inside TurkBot, and mark pending
  /// confirmations refreshed in the centre.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (state != AppLifecycleState.resumed) return;
    // Back in foreground: probe + rescan immediately instead
    // of waiting for the next timer tick (1.1.63) — a message
    // that arrived while Android froze the hidden page is
    // caught the moment the user returns.
    unawaited(_poll());
    unawaited(_rescan());
    () async {
      final n = await ConfirmationService().markRefreshed();
      if (n == 0) return;
      for (final v in _views) {
        try {
          await v.controller?.reload();
        } catch (_) {}
      }
      // 1.1.71: no junk «مرکز تأییدها» notification.
    }();
  }

  Future<void> _start() async {
    if (_started) return;
    _started = true;
    // Android: foreground service keeps the process alive in
    // background so polling + shade notifications continue
    // without opening the app (1.1.57).
    unawaited(TurkbotFg.start());
    // Windows: enable autostart once by default (1.1.57) so
    // TurkBot returns to the Tray after a reboot and message
    // notifications work without the user opening the app.
    // The Settings toggle can turn it off afterwards; the
    // one-time flag means we never re-enable against a choice.
    unawaited(() async {
      if (!Platform.isWindows) return;
      try {
        const storage = FlutterSecureStorage();
        const flag = 'turkbot_autostart_default_1_1_57';
        if (await storage.read(key: flag) != 'done') {
          await BackgroundSyncHost.setAutostart(true);
          await storage.write(key: flag, value: 'done');
        }
      } catch (_) {}
    }());
    // 1.1.70 heat + fast start: poll 20s; first rescan
    // delayed 4s so cold start/login UI is never competing
    // with 5 hidden WebViews loading at once. Messaging
    // views open first (priority sort in _rescan).
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _poll());
    await Future<void>.delayed(const Duration(seconds: 4));
    await _rescan();
    // Accounts added AFTER app start must preload too (1.1.57):
    // before, _start ran once, so a WhatsApp account added in
    // the app never synced in background until a full restart.
    Timer.periodic(const Duration(seconds: 300), (_) {
      _rescan();
      // Monthly data-usage accounting sample (cheap counter read).
      DataUsageService.sample();
    });
  }

  void _publishStatus() {
    BgSyncDiagnostics.publish([for (final v in _views) v.status]);
  }

  Future<void> _rescan() async {
    try {
      if (!await BackgroundSyncHost.isEnabled()) {
        unawaited(BgSyncDiagnostics.log('background sync disabled in settings'));
        return;
      }
      if (!await ProfileBrowserService.webViewAvailable) {
        unawaited(BgSyncDiagnostics.log('webview unavailable on this device'));
        return;
      }
      final named = await ProfileBrowserService.namedProfilesSupported;
      final accounts = await ApiClient().listAccounts();
      // Messaging first so the cap can never push WhatsApp /
      // Telegram / Instagram / Gmail out (1.1.57).
      const priority = {'whatsapp': 0, 'telegram': 1, 'rubika': 2, 'instagram': 3, 'gmail': 4};
      final sorted = [...accounts]..sort((a, b) => (priority[a.providerSlug] ?? 9)
          .compareTo(priority[b.providerSlug] ?? 9));
      // 1.1.70 heat fix: max 5 hidden WebViews alive (was 8;
      // Aref phone overheated + VPN killed). Messaging
      // priority first; AI/tool sections lazy-open on entry
      // and notify via bridge while open. Tradeoff stated
      // honestly in release notes.
      for (final account in sorted.where((a) => a.status != 'paused' && !BackgroundSyncHost.closedAccounts.contains(a.id)).take(5)) {
        if (!mounted) return;
        if (_views.any((v) => v.account.id == account.id)) continue;
        final url = providerUrlFor(account);
        if (url.isEmpty) continue;
        final view = _BgView(account);
        if (account.effectiveRequireVpn &&
            !await VpnGuardService().isVpnActive()) {
          // 1.1.66: requireVpn accounts were skipped in
          // background FOREVER, so their messages could never
          // notify. Now: watch them whenever the verified exit
          // is foreign; _poll re-checks and opens once VPN is up.
          view.state = 'skipped-vpn';
          _views.add(view);
          continue;
        }
        // Shared-store mode (no named profiles on this device):
        // one cookie jar for the whole app, so two accounts of
        // the SAME provider would fight over one login. Watch
        // the first (highest priority) account per provider;
        // different providers in one jar are fine (1.1.63).
        if (!named &&
            _views.any((v) =>
                v.account.providerSlug == account.providerSlug &&
                v.state != 'skipped-vpn')) {
          view.state = 'error';
          view.detail = 'حساب دوم همین سرویس در حالت مشترک پایش نمی‌شود';
          _views.add(view);
          continue;
        }
        _views.add(view);
        await _openView(view, url);
        await Future<void>.delayed(const Duration(seconds: 3));
      }
      _publishStatus();
    } catch (e) {
      unawaited(BgSyncDiagnostics.log('rescan error: $e'));
    }
  }

  /// Open (or reopen after foreground suspend) one hidden view.
  ///
  /// 1.1.63 root-cause fix: this used to RETURN SILENTLY when
  /// named profiles were unsupported, while the foreground
  /// workspace fell back to the shared WebView — so on such a
  /// device the user could log in in the foreground, yet the
  /// background watcher never opened any view at all and no
  /// message could ever be captured, with no error anywhere.
  /// Now the background uses the same shared store the
  /// foreground login lives in (one account per provider,
  /// enforced in _rescan), and every failure is logged +
  /// shown in Settings instead of swallowed.
  Future<void> _openView(_BgView view, String url) async {
    if (view.opening || view.controller != null) return;
    if (view.state == 'skipped-vpn') view.state = 'opening';
    view.opening = true;
    view.state = 'opening';
    _publishStatus();
    try {
      WebViewProfile? profile;
      WebViewSession? session;
      WebViewController? controller;
      if (await ProfileBrowserService.namedProfilesSupported) {
        profile =
            await ProfileBrowserService.openProfile(view.account.profileName);
        if (profile != null) {
          try {
            session = await profile
                .createSession()
                .timeout(const Duration(seconds: 15));
          } catch (e) {
            unawaited(BgSyncDiagnostics.log(
                '${view.account.providerSlug}: profile session failed: $e'));
            session = null;
          }
          controller = session?.controller;
          if (controller == null) {
            await session?.close();
            await profile.close();
            profile = null;
            session = null;
          }
        }
      }
      if (controller == null) {
        // Shared-store fallback: same store as the foreground
        // workspace login on devices without named profiles.
        controller = WebViewController();
        view.sharedMode = true;
        view.detail = 'حالت مشترک (پروفایل جدا در این دستگاه نیست)';
        unawaited(BgSyncDiagnostics.log(
            '${view.account.providerSlug}: shared-store background view'));
      } else {
        view.sharedMode = false;
        view.detail = '';
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      // Web Notification bridge (1.1.64): hidden views get the
      // granted-permission shim too, so a site's own new-message
      // notification reaches the OS even while TurkBot is in
      // the background — no address-bar button needed.
      try {
        await controller.setNavigationDelegate(NavigationDelegate(
          onWebResourceError: (e) {
            if (e.isForMainFrame == false) return;
            view.probeFailures = 2;
            view.state = 'load-error';
            view.detail = '${e.errorCode} ${e.description}';
            unawaited(BgSyncDiagnostics.log(
                '${view.account.providerSlug}: LOAD ERROR ${e.errorCode} ${e.description} url=${e.url}'));
          },
          onPageFinished: (url) {
            unawaited(BgSyncDiagnostics.log(
                '${view.account.providerSlug}: page finished $url'));
          },
        ));
      } catch (_) {}
      await WebNotificationBridge.attach(controller,
          accountId: view.account.id,
          accountName: view.account.displayName);
      try {
        await controller.tryAddUserScript(WebViewUserScript(
          source: WebNotificationBridge.jsBackground,
          injectionTime: WebViewUserScriptInjectionTime.documentStart,
          forMainFrameOnly: false,
        ));
      } catch (_) {}
      try {
        await controller.setFileSelector((params) async {
          if (params.mode == WebViewFileSelectorMode.save) {
            return <String>[];
          }
          final result = await FilePicker.platform.pickFiles(
            allowMultiple:
                params.mode == WebViewFileSelectorMode.openMultiple,
            withData: true,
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
        });
      } catch (_) {}
      if (AgentAccount.needsDesktopUserAgent(
          desktopMode: view.account.desktopMode,
          desktopModeSet: view.account.desktopModeSet, url: url)) {
        try {
          await controller.setUserAgent(
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 (KHTML, like Gecko) '
              'Chrome/131.0.0.0 Safari/537.36');
        } catch (_) {}
      }
      view.profile = profile;
      view.session = session;
      view.controller = controller;
      view.lastProbe = null; // fresh baseline after (re)open
      view.catchUpDone = false;
      view.probeFailures = 0;
      view.lastOkProbeAt = DateTime.now();
      if (!mounted) return;
      setState(() {});
      _publishStatus();
      final loadController = controller;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await loadController.loadRequest(Uri.parse(url));
          unawaited(BgSyncDiagnostics.log(
              '${view.account.providerSlug}: background page loading $url'));
        } catch (e) {
          view.state = 'error';
          view.detail = '$e';
          unawaited(BgSyncDiagnostics.log(
              '${view.account.providerSlug}: load failed: $e'));
          _publishStatus();
        }
      });
    } catch (e) {
      view.state = 'error';
      view.detail = '$e';
      unawaited(
          BgSyncDiagnostics.log('${view.account.providerSlug}: open failed: $e'));
      _publishStatus();
    } finally {
      view.opening = false;
    }
  }

  Future<void> _suspendView(_BgView view) async {
    final session = view.session;
    final profile = view.profile;
    view.controller = null;
    view.session = null;
    view.profile = null;
    view.lastProbe = null;
    if (mounted) setState(() {});
    try {
      await session?.close();
      await profile?.close();
    } catch (_) {}
  }

  bool _polling = false;

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      for (final view in List.of(_views)) {
        if (BackgroundSyncHost.closedAccounts.contains(view.account.id)) {
          if (view.controller != null) await _suspendView(view);
          view.state = 'closed';
          continue;
        }
        final inForeground =
            BackgroundSyncHost.foregroundAccounts.contains(view.account.id);
        if (inForeground) {
          // Foreground owns the session; background must not
          // fight it (WhatsApp single-active-window rule).
          view.state = 'suspended-foreground';
          if (view.controller != null) await _suspendView(view);
          continue;
        }
        if (view.controller == null) {
          if (view.account.effectiveRequireVpn &&
              !await VpnGuardService().isVpnActive()) {
            view.state = 'skipped-vpn';
            continue;
          }
          final url = providerUrlFor(view.account);
          if (url.isNotEmpty) await _openView(view, url);
          continue;
        }
        final controller = view.controller!;
        view.ticks++;
        // 1.1.75: drain shade inline-replies into this web
        // chat before probing (same webview, no JS race).
        await _drainPendingReplies(view, controller);
        // 1.1.69 stagger: WhatsApp/Telegram probe every tick
        // (15s); other sections every 3rd tick (45s) offset by
        // index — bridge notifications remain instant, probe
        // is the backup path. Cuts simultaneous JS/DOM work.
        const fast = {'whatsapp', 'telegram', 'rubika', 'instagram'};
        if (!fast.contains(view.account.providerSlug) &&
            (view.ticks + _views.indexOf(view)) % 3 != 0) {
          continue;
        }
        // Screen off / app paused (1.1.70 heat): only
        // WhatsApp/Telegram probe; bridge notifications from
        // other sections still fire instantly when delivered.
        if (!_appResumed && !fast.contains(view.account.providerSlug)) {
          continue;
        }
        view.lastProbeAt = DateTime.now();
        try {
          final result = await controller
              .runJavaScriptReturningResult(unreadProbeJs)
              .timeout(const Duration(seconds: 4));
          final probe = UnreadProbe.tryParseRaw(result);
          if (probe == null) {
            throw StateError('probe parse failed: $result');
          }
          if (probe.errorPage) {
            // Browser error/offline page (1.1.64): probe
            // failure only — never notify/record. Reload on
            // the same watchdog cadence as probe failures.
            view.probeFailures++;
            view.state = 'error-page';
            view.detail = 'صفحه خطای اتصال';
            view.lastProbe = null;
            view.catchUpDone = false;
            if (view.probeFailures == 1 || view.probeFailures % 6 == 0) {
              unawaited(BgSyncDiagnostics.log(
                  '${view.account.providerSlug}: error page x${view.probeFailures} at ${probe.href} — not notified'));
            }
            if (view.probeFailures >= 2) {
              // 1.1.71: timed-out hidden web reloads fresh
              // (not reload(), which can ERR_CACHE_MISS).
              view.probeFailures = 0;
              try {
                final url = providerUrlFor(view.account);
                if (url.isNotEmpty) {
                  await controller.loadRequest(Uri.parse(url));
                }
              } catch (_) {}
            }
          } else if (probe.conflictScreen) {
            view.state = 'conflict';
            // Another window took the session; reclaim it for
            // the background view (foreground is closed here).
            try {
              await controller.runJavaScript(reclaimSessionJs);
            } catch (_) {}
            view.lastProbe = null;
            view.catchUpDone = false;
            unawaited(BgSyncDiagnostics.log(
                '${view.account.providerSlug}: conflict screen, reclaim clicked'));
          } else if (probe.loggedOut) {
            view.probeFailures = 0;
            view.lastOkProbeAt = DateTime.now();
            // 1.1.63: a logged-out account can NEVER capture a
            // message. Say so (throttled) instead of failing
            // silently forever — the user just has to open the
            // workspace once and log in / scan the QR.
            view.state = 'logged-out';
            view.lastProbe = null;
            view.catchUpDone = false;
            if (await BgSyncDiagnostics.claimAlert(
                'logged-out-${view.account.id}')) {
              unawaited(BgSyncDiagnostics.log(
                  '${view.account.providerSlug}: LOGGED OUT at ${probe.href} — user alerted'));
              // 1.1.71: logged-out is diagnostics-only, never a shade notification.
            }
          } else {
            if (view.state == 'logged-out' || view.state == 'conflict') {
              unawaited(BgSyncDiagnostics.clearAlert(
                  'logged-out-${view.account.id}'));
              unawaited(BgSyncDiagnostics.log(
                  '${view.account.providerSlug}: watching again (${probe.href})'));
            }
            view.probeFailures = 0;
            view.lastOkProbeAt = DateTime.now();
            view.state = 'watching';
            if (probe.loggedIn && view.account.status != 'connected') {
              unawaited(ApiClient()
                  .saveAccount(view.account.copyWith(status: 'connected')));
            }
            // 1.1.73: every proven own text from this probe
            // joins the bridge registry, so the site
            // Notification path can never echo own sends.
            for (final t in probe.ownTexts) {
              WebNotificationBridge.noteOwnSent(view.account.id, t);
            }
            final prev = view.lastProbe;
            var decision = evaluateUnread(prev, probe);
            if (!decision.notify && prev == null && !view.catchUpDone) {
              // First probe after (re)open: catch up on unread
              // that arrived while closed / logging in (1.1.63),
              // exactly once per signature across restarts.
              final persisted =
                  await BgSyncDiagnostics.persistedSignature(view.account.id);
              decision = evaluateCatchUp(persisted, probe);
            }
            view.catchUpDone = true;
            view.lastProbe = probe;
            // Visible diagnostics (1.1.70): last decision +
            // probe summary in Settings/notifications page,
            // so a silent failure explains itself on device.
            view.detail =
                'خوانده‌نشده ${probe.count} • ${decision.reason}'
                '${probe.incomingProven ? ' • ورودی ثابت‌شده' : ''}';
            // NOTE (1.1.65): do NOT clear the persisted
            // signature when unread hits 0 — that erased the
            // catch-up baseline and, combined with instant-read
            // in the open chat, swallowed real messages. The
            // combined signature is only overwritten on notify.
            if (decision.notify &&
                probe.unreadSignature.trim().isNotEmpty &&
                WorkspaceCaptureService.isJunkCaptureText(
                    probe.unreadSignature) &&
                (probe.lastIncoming.trim().isEmpty ||
                    WorkspaceCaptureService.isJunkCaptureText(
                        probe.lastIncoming))) {
              // 1.1.66: empty signature/bubble is NOT junk
              // evidence — isJunkCaptureText('') is true, so a
              // real count-increase with no row text (badge-icon
              // pass) was suppressed as a banner (18:14 failure).
              // Banner/loading DOM masquerading as a message:
              // update baseline, never notify (1.1.65).
              unawaited(BgSyncDiagnostics.log(
                  '${view.account.providerSlug}: junk banner suppressed'));
            } else if (decision.notify) {
              // Clean notification ONLY (1.1.69): title =
              // sender/chat, body = message text. No proven
              // incoming text = send nothing (no generic /
              // sent-echo notification).
              final clean = cleanMessageNotification(probe,
                  preferIncoming: decision.reason ==
                          'incoming-bubble-change' ||
                      decision.reason == 'catch-up-incoming');
              if (clean == null && isOwnExplained(probe)) {
                // 1.1.73: incoming already answered before
                // this probe; row preview is Aref's own
                // reply. Advance baseline, send NOTHING
                // (05:32 video own-text notifications).
                // 1.1.74: persist signature too — without
                // this, re-entry catch-up re-fired the same
                // own text (06:18 video).
                unawaited(BgSyncDiagnostics.saveSignature(
                    view.account.id, probe.combinedSignature));
                view.detail = 'پاسخ داده شده — اعلان ارسال نشد';
                unawaited(BgSyncDiagnostics.log(
                    '${view.account.providerSlug}: own-preview explained, baseline advanced (${decision.reason})'));
              } else if (clean == null) {
                // 1.1.70 ROOT FIX: do NOT save signature and
                // do NOT advance baseline — retry next poll
                // until preview/bubble text is extractable.
                // Before, signature was saved first and the
                // message was lost forever (00:39 failure).
                view.lastProbe = prev;
                view.catchUpDone = false;
                view.detail =
                    'پیام جدید دیده شد ولی متن خوانده نشد — تلاش دوباره';
                unawaited(BgSyncDiagnostics.log(
                    '${view.account.providerSlug}: notify retry, no proven incoming text yet (${decision.reason}, count=${probe.count}, sig=${probe.unreadSignature})'));
              } else {
                unawaited(BgSyncDiagnostics.saveSignature(
                    view.account.id, probe.combinedSignature));
                unawaited(BgSyncDiagnostics.log(
                    '${view.account.providerSlug}: NEW MESSAGE (${decision.reason}, count=${probe.count})'));
                try {
                  await ThreadStore().addMessage(
                    agentId: view.account.id,
                    role: 'assistant',
                    text: '${clean.title}: ${clean.body}',
                  );
                } catch (_) {}
                // Secretary (منشی, 1.1.70): auto-answer this
                // PROVEN incoming message when enabled for
                // this web. Never own-sent (this path only
                // fires on proven incoming), held topics skip.
                unawaited(() async {
                  try {
                    final sec = await SecretaryService.forAccount(
                        view.account.id);
                    final trigger = SecretaryService.triggerReason(
                      slug: view.account.providerSlug,
                      enabled: sec.enabled,
                      clean: clean,
                    );
                    if (trigger != 'incoming') {
                      await SecretaryService.logOutcome(
                          view.account.id, 'منشی فعال نشد: $trigger');
                      return;
                    }
                    if (!SecretaryService.claimIncoming(
                        view.account.id, clean.title, clean.body)) {
                      return;
                    }
                    final history = (await ThreadStore()
                            .messagesFor(view.account.id))
                        .where((m) => m.text.contains(clean.title))
                        .toList();
                    final recent = history.length > 10
                        ? history.sublist(history.length - 10)
                        : history;
                    final reply =
                        await SecretaryService.generateReply(
                      settings: sec,
                      sender: clean.title,
                      incoming: clean.body,
                      history: recent.map((m) => m.text).toList(),
                    );
                    if (reply == null) {
                      await SecretaryService.logOutcome(
                          view.account.id,
                          'تولید پاسخ ناموفق بود');
                      return;
                    }
                    final slug = view.account.providerSlug;
                    final clicked = await controller
                        .runJavaScriptReturningResult(
                            SecretaryService.sendJs(clean.title, reply,
                                slug: slug));
                    await Future<void>.delayed(
                        const Duration(milliseconds: 1500));
                    final hdr = await controller
                        .runJavaScriptReturningResult(
                            SecretaryService.verifyHeaderJs(
                                clean.title));
                    if ('$hdr'.contains('mismatch') ||
                        ('$clicked'.contains('notfound') &&
                            !'$hdr'.contains('ok'))) {
                      await SecretaryService.logOutcome(
                          view.account.id,
                          'چت فرستنده باز/تأیید نشد، ارسال نشد (clicked=$clicked hdr=$hdr)');
                      return;
                    }
                    // Register BEFORE sending: secretary reply
                    // must never echo back as incoming.
                    WebNotificationBridge.noteOwnSent(
                        view.account.id, reply);
                    final res = await controller
                        .runJavaScriptReturningResult(
                            SecretaryService.typeAndSendJs(reply,
                                slug: slug));
                    await Future<void>.delayed(
                        const Duration(milliseconds: 1200));
                    final verify = await controller
                        .runJavaScriptReturningResult(
                            SecretaryService.verifySentJs(reply,
                                slug: slug));
                    await SecretaryService.logOutcome(
                        view.account.id,
                        'ارسال: clicked=$clicked res=$res verify=$verify');
                    await BgSyncDiagnostics.log(
                        '${view.account.providerSlug}: secretary $clicked/$res/$verify');
                  } catch (e) {
                    await SecretaryService.logOutcome(
                        view.account.id, 'خطای منشی: $e');
                  }
                }());
                await NotificationService().add(AppNotification(
                  id: newId('notif-bg'),
                  accountId: view.account.id,
                  accountName: clean.title,
                  body: clean.body,
                  createdAt: DateTime.now(),
                ));
              }
            }
          }
        } catch (e) {
          // Probe failed (frozen hidden page, JS timeout...).
          // Record it, and reload the page after repeated
          // failures instead of polling a dead page forever.
          view.probeFailures++;
          view.state = 'probe-error';
          view.detail = 'تلاش ناموفق ${view.probeFailures}';
          if (view.probeFailures == 1 || view.probeFailures % 6 == 0) {
            unawaited(BgSyncDiagnostics.log(
                '${view.account.providerSlug}: probe failed x${view.probeFailures}: $e'));
          }
          final lastOk = view.lastOkProbeAt;
          if (view.probeFailures >= 6 &&
              (lastOk == null ||
                  DateTime.now().difference(lastOk) >
                      const Duration(minutes: 1))) {
            view.probeFailures = 0;
            view.lastProbe = null;
            view.catchUpDone = false;
            unawaited(BgSyncDiagnostics.log(
                '${view.account.providerSlug}: reloading page after probe failures'));
            try {
              await controller.reload();
            } catch (_) {}
          }
        }
        _publishStatus();
        const messaging = {'whatsapp', 'telegram', 'instagram'};
        // 1.1.64: background capture/notify only for messenger
        // providers (rubika/gmail/outlook/slack here; whatsapp/
        // telegram/instagram via the unread probe above). AI/
        // tool sections never notify page text.
        if (view.ticks % 15 == 0 &&
            view.state != 'error-page' &&
            !messaging.contains(view.account.providerSlug)) {
          try {
            await WorkspaceCaptureService.captureOnce(
              controller,
              agentId: view.account.id,
              accountName: view.account.displayName,
              providerSlug: view.account.providerSlug,
              background: true,
            ).timeout(const Duration(seconds: 8));
          } catch (_) {}
        }
        if (view.state != 'error-page') {
          await _scanMedia(view, controller);
        }
      }
    } finally {
      _polling = false;
    }
  }

  /// Send queued shade replies for this account: open the
  /// chat by title, verify header, register own-sent, type
  /// + send, verify. Failure keeps the item queued for the
  /// next poll — a reply is never lost.
  Future<void> _drainPendingReplies(
      _BgView view, WebViewController controller) async {
    try {
      final items = (await OsNotificationService.pendingReplies())
          .where((e) => e['accountId'] == view.account.id)
          .toList();
      for (final item in items) {
        final text = '${item['text'] ?? ''}'.trim();
        final title = '${item['chatTitle'] ?? ''}'.trim();
        if (text.isEmpty) {
          await OsNotificationService.removePendingReply(
              item['ts'] as int? ?? 0, '${item['text'] ?? ''}');
          continue;
        }
        final slug = view.account.providerSlug;
        if (title.isNotEmpty) {
          final clicked = await controller
              .runJavaScriptReturningResult(
                  SecretaryService.sendJs(title, text, slug: slug))
              .timeout(const Duration(seconds: 6));
          await Future<void>.delayed(
              const Duration(milliseconds: 1500));
          final hdr = await controller
              .runJavaScriptReturningResult(
                  SecretaryService.verifyHeaderJs(title))
              .timeout(const Duration(seconds: 6));
          if ('$hdr'.contains('mismatch') ||
              ('$clicked'.contains('notfound') &&
                  !'$hdr'.contains('ok'))) {
            unawaited(BgSyncDiagnostics.log(
                '$slug: pending reply chat not opened ($title), kept queued'));
            continue;
          }
        }
        WebNotificationBridge.noteOwnSent(view.account.id, text);
        await controller
            .runJavaScriptReturningResult(
                SecretaryService.typeAndSendJs(text, slug: slug))
            .timeout(const Duration(seconds: 6));
        await Future<void>.delayed(
            const Duration(milliseconds: 1200));
        final verify = await controller
            .runJavaScriptReturningResult(
                SecretaryService.verifySentJs(text, slug: slug))
            .timeout(const Duration(seconds: 6));
        unawaited(BgSyncDiagnostics.log(
            '$slug: pending reply sent verify=$verify'));
        await OsNotificationService.removePendingReply(
            item['ts'] as int? ?? 0, '${item['text'] ?? ''}');
      }
    } catch (_) {}
  }

  /// Photo/media registration: new image/video in any app/agent
  /// is recorded into its conversation history + notification,
  /// without opening the section. First scan is baseline only.
  Future<void> _scanMedia(_BgView view, WebViewController c) async {
    // 1.1.69: DISABLED. Page img/video scan cannot prove
    // incoming vs own-sent media — it could record/notify
    // Aref's own sent photo (sent-echo). No proof = no
    // capture, no notification.
    return;
    // ignore: dead_code
    if (!WorkspaceCaptureService.isMessengerProvider(
        view.account.providerSlug)) {
      return;
    }
    try {
      final raw = await c
          .runJavaScriptReturningResult(
              "(function(){var out=[];document.querySelectorAll('img,video').forEach(function(e){var s=e.currentSrc||e.src||'';if(s.indexOf('http')===0)out.push(s)});return JSON.stringify(out.slice(-20))})()")
          .timeout(const Duration(seconds: 4));
      var text = '$raw';
      if (text.startsWith('"')) text = jsonDecode(text) as String;
      final urls = (jsonDecode(text) as List).map((e) => '$e').toList();
      final first = view.seenMedia.isEmpty;
      for (final url in urls) {
        if (!view.seenMedia.add(url) || first) continue;
        await ThreadStore().addMessage(
          agentId: view.account.id,
          role: 'assistant',
          text: '📷 رسانه جدید در ${view.account.displayName}\n$url',
          attachmentName: 'رسانه',
          attachmentPath: url,
        );
        await NotificationService().add(AppNotification(
          id: newId('notif-media'),
          accountId: view.account.id,
          accountName: view.account.displayName,
          body: '📷 عکس/رسانه جدید ثبت شد.',
          createdAt: DateTime.now(),
        ));
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    for (final v in _views) {
      final session = v.session;
      final profile = v.profile;
      session?.close().then((_) => profile?.close());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Hidden but mounted AND on-screen (1.1.63): the old
        // left:-3000 parking let Android/Flutter cull or freeze
        // the platform view — the page then never loaded or its
        // JS/socket froze, so no message was ever captured on
        // the phone. Views now sit inside the viewport, behind
        // an opaque cover + the real UI, so the WebView stays
        // attached and alive while remaining invisible.
        for (final v in _views)
          if (v.controller != null)
            Positioned(
              left: 0,
              top: 0,
              // 1.1.69: smaller raster (was 900x700) — hidden
              // views still render on-screen; less GPU/CPU heat.
              width: 320,
              height: 560,
              child: IgnorePointer(
                child: WebViewWidget(controller: v.controller!),
              ),
            ),
        const Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(color: Color(0xFF05070F)),
          ),
        ),
        widget.child,
      ],
    );
  }
}
