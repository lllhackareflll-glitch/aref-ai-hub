import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:file_picker/file_picker.dart';
import 'package:webview_all/webview_all.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/confirmation_service.dart';
import '../services/notification_service.dart';
import '../services/profile_browser_service.dart';
import '../services/provider_urls.dart';
import '../services/safe_decode.dart';
import '../services/thread_service.dart';
import '../services/unread_detector.dart';
import 'package:turkbot_fg/turkbot_fg.dart';
import '../services/workspace_capture_service.dart';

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
  bool suspended = false;
  bool opening = false;
  int ticks = 0;
  final Set<String> seenMedia = {};
  _BgView(this.account);
}

class _BackgroundSyncHostState extends State<BackgroundSyncHost>
    with WidgetsBindingObserver {
  final List<_BgView> _views = [];
  Timer? _timer;
  bool _started = false;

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
    if (state != AppLifecycleState.resumed) return;
    () async {
      final n = await ConfirmationService().markRefreshed();
      if (n == 0) return;
      for (final v in _views) {
        try {
          await v.controller?.reload();
        } catch (_) {}
      }
      await NotificationService().add(AppNotification(
        id: newId('notif-confirm'),
        accountId: 'system',
        accountName: 'مرکز تأییدها',
        body: '$n تأیید خارجی بررسی و وضعیت ورودها داخل برنامه به‌روز شد.',
        createdAt: DateTime.now(),
      ));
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
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _poll());
    await _rescan();
    // Accounts added AFTER app start must preload too (1.1.57):
    // before, _start ran once, so a WhatsApp account added in
    // the app never synced in background until a full restart.
    Timer.periodic(const Duration(seconds: 60), (_) => _rescan());
  }

  Future<void> _rescan() async {
    try {
      if (!await BackgroundSyncHost.isEnabled()) return;
      if (!await ProfileBrowserService.webViewAvailable) return;
      final accounts = await ApiClient().listAccounts();
      // Messaging first so the cap can never push WhatsApp /
      // Telegram / Instagram / Gmail out (1.1.57).
      const priority = {'whatsapp': 0, 'telegram': 1, 'instagram': 2, 'gmail': 3};
      final sorted = [...accounts]..sort((a, b) => (priority[a.providerSlug] ?? 9)
          .compareTo(priority[b.providerSlug] ?? 9));
      for (final account in sorted.take(12)) {
        if (!mounted) return;
        if (account.requireVpn) continue;
        if (_views.any((v) => v.account.id == account.id)) continue;
        final url = providerUrlFor(account);
        if (url.isEmpty) continue;
        final view = _BgView(account);
        _views.add(view);
        await _openView(view, url);
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    } catch (_) {}
  }

  /// Open (or reopen after foreground suspend) one hidden view.
  /// NEVER falls back to the shared/default profile (1.1.57):
  /// that profile is logged out, so the old fallback silently
  /// watched a QR/login page forever and no message could ever
  /// be detected. If the named profile cannot open, retry on
  /// the next rescan/poll instead.
  Future<void> _openView(_BgView view, String url) async {
    if (view.opening || view.controller != null) return;
    view.opening = true;
    try {
      if (!await ProfileBrowserService.namedProfilesSupported) return;
      final profile =
          await ProfileBrowserService.openProfile(view.account.profileName);
      if (profile == null) return;
      WebViewSession? session;
      try {
        session = await profile
            .createSession()
            .timeout(const Duration(seconds: 15));
      } catch (_) {
        await profile.close();
        return;
      }
      final controller = session?.controller;
      if (controller == null) {
        await session?.close();
        await profile.close();
        return;
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      try {
        await controller.setFileSelector((params) async {
          if (params.mode == WebViewFileSelectorMode.save) {
            return <String>[];
          }
          final result = await FilePicker.platform.pickFiles(
            allowMultiple:
                params.mode == WebViewFileSelectorMode.openMultiple,
          );
          if (result == null) return <String>[];
          return result.files
              .where((f) => f.path != null)
              .map((f) => f.path!)
              .toList();
        });
      } catch (_) {}
      if (AgentAccount.needsDesktopUserAgent(
          desktopMode: view.account.desktopMode, url: url)) {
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
      view.suspended = false;
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await controller.loadRequest(Uri.parse(url));
        } catch (_) {}
      });
    } catch (_) {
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
    view.suspended = true;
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
        final inForeground =
            BackgroundSyncHost.foregroundAccounts.contains(view.account.id);
        if (inForeground) {
          // Foreground owns the session; background must not
          // fight it (WhatsApp single-active-window rule).
          if (view.controller != null) await _suspendView(view);
          continue;
        }
        if (view.controller == null) {
          final url = providerUrlFor(view.account);
          if (url.isNotEmpty) await _openView(view, url);
          continue;
        }
        final controller = view.controller!;
        view.ticks++;
        try {
          final result = await controller
              .runJavaScriptReturningResult(unreadProbeJs)
              .timeout(const Duration(seconds: 4));
          final probe = UnreadProbe.tryParseRaw(result);
          if (probe != null) {
            if (probe.conflictScreen) {
              // Another window took the session; reclaim it for
              // the background view (foreground is closed here).
              try {
                await controller.runJavaScript(reclaimSessionJs);
              } catch (_) {}
              view.lastProbe = null;
            } else if (probe.loggedOut) {
              view.lastProbe = null;
            } else {
              final decision = evaluateUnread(view.lastProbe, probe);
              final prev = view.lastProbe;
              view.lastProbe = probe;
              if (decision.notify && prev != null) {
                final preview = probe.unreadSignature.isEmpty
                    ? ''
                    : '\n${probe.unreadSignature.split(' | ').first}';
                // Record in the in-app messages/inbox too
                // (1.1.58): before, background detection only
                // made a notification entry and messaging
                // providers were excluded from capture, so the
                // agent page still said «هنوز پیامی نیست» even
                // though a WhatsApp message had arrived.
                try {
                  await ThreadStore().addMessage(
                    agentId: view.account.id,
                    role: 'assistant',
                    text:
                        '📩 پیام جدید در ${view.account.displayName}$preview',
                  );
                } catch (_) {}
                await NotificationService().add(AppNotification(
                  id: newId('notif-bg'),
                  accountId: view.account.id,
                  accountName: view.account.displayName.trim().isEmpty
                      ? 'TurkBot'
                      : view.account.displayName.trim(),
                  // Unique body per event (count + preview) so
                  // the 1-minute dedup can never swallow a
                  // second real message (1.1.57).
                  body:
                      'پیام جدید (${probe.count} خوانده‌نشده) — بدون باز کردن بخش رسید.$preview',
                  createdAt: DateTime.now(),
                ));
              }
            }
          }
        } catch (_) {}
        const messaging = {'whatsapp', 'telegram', 'instagram'};
        if (view.ticks % 3 == 0 &&
            !messaging.contains(view.account.providerSlug)) {
          try {
            await WorkspaceCaptureService.captureOnce(
              controller,
              agentId: view.account.id,
              accountName: view.account.displayName,
            ).timeout(const Duration(seconds: 8));
          } catch (_) {}
        }
        await _scanMedia(view, controller);
      }
    } finally {
      _polling = false;
    }
  }

  /// Photo/media registration: new image/video in any app/agent
  /// is recorded into its conversation history + notification,
  /// without opening the section. First scan is baseline only.
  Future<void> _scanMedia(_BgView view, WebViewController c) async {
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
        widget.child,
        // Hidden but mounted (WebView2/Android WebView need a
        // real surface to load): parked far off-screen.
        for (final v in _views)
          if (v.controller != null)
            Positioned(
              left: -3000,
              top: 0,
              width: 900,
              height: 700,
              child: IgnorePointer(
                child: WebViewWidget(controller: v.controller!),
              ),
            ),
      ],
    );
  }
}
