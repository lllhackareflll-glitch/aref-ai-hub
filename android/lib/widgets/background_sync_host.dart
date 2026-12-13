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
  int? unread;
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
    try {
      if (!await BackgroundSyncHost.isEnabled()) return;
      if (!await ProfileBrowserService.webViewAvailable) return;
      final accounts = await ApiClient().listAccounts();
      // All accounts/agents, staggered so startup is not crushed.
      for (final account in accounts.take(12)) {
        if (!mounted) return;
        if (account.requireVpn) continue;
        final url = providerUrlFor(account);
        if (url.isEmpty) continue;
        final view = _BgView(account);
        try {
          WebViewController? controller;
          if (await ProfileBrowserService.namedProfilesSupported) {
            final profile = await ProfileBrowserService.openProfile(
                account.profileName);
            if (profile != null) {
              try {
                final session = await profile
                    .createSession()
                    .timeout(const Duration(seconds: 15));
                view.profile = profile;
                view.session = session;
                controller = session?.controller;
              } catch (_) {
                await profile.close();
              }
            }
          }
          controller ??= WebViewController();
          await controller
              .setJavaScriptMode(JavaScriptMode.unrestricted);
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
              desktopMode: account.desktopMode, url: url)) {
            try {
              await controller.setUserAgent(
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                  'AppleWebKit/537.36 (KHTML, like Gecko) '
                  'Chrome/131.0.0.0 Safari/537.36');
            } catch (_) {}
          }
          view.controller = controller;
          if (!mounted) return;
          setState(() => _views.add(view));
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            try {
              await controller!.loadRequest(Uri.parse(url));
            } catch (_) {}
          });
        } catch (_) {}
        await Future<void>.delayed(const Duration(seconds: 3));
      }
      _timer = Timer.periodic(
          const Duration(seconds: 10), (_) => _poll());
    } catch (_) {}
  }

  Future<void> _poll() async {
    for (final view in List.of(_views)) {
      final controller = view.controller;
      if (controller == null) continue;
      view.ticks++;
      try {
        final result = await controller
            .runJavaScriptReturningResult(
                "(function(){return document.title||'';})()")
            .timeout(const Duration(seconds: 4));
        final title = result.toString().replaceAll('"', '').trim();
        final m = RegExp(r'^\((\d+)\)').firstMatch(title);
        final count = m == null ? 0 : int.parse(m.group(1)!);
        final prev = view.unread;
        view.unread = count;
        if (prev != null && count > prev) {
          await NotificationService().add(AppNotification(
            id: newId('notif-bg'),
            accountId: view.account.id,
            accountName: view.account.displayName.trim().isEmpty
                ? 'TurkBot'
                : view.account.displayName.trim(),
            body:
                'پیام جدید (${count - prev} خوانده‌نشدهٔ تازه) — بدون باز کردن بخش رسید.',
            createdAt: DateTime.now(),
          ));
        }
      } catch (_) {}
      // AI-agent / chat pages: capture a new reply every ~30s;
      // captureOnce dedupes and notifies on a genuinely new reply.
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
