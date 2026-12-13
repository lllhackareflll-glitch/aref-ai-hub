import 'dart:async';

import 'package:flutter/material.dart';

import '../services/notification_service.dart';
import '../services/safe_decode.dart' show newId;
import '../services/update_service.dart';

/// In-app auto-update (1.1.65, Aref order 2026-12-13 16:54:
/// «no manual reinstall for every change»). Checks the remote
/// turkbot/version.json on launch and every 6 hours; when a
/// newer version exists it offers ONE tap: download inside the
/// app with progress, then trigger installation (Android
/// package installer — one system «نصب» tap, unavoidable
/// without root; Windows silent in-place upgrade).
/// Sections/prices/announcements are already remote config and
/// apply without any new version.
class AutoUpdateHost extends StatefulWidget {
  final Widget child;
  const AutoUpdateHost({super.key, required this.child});

  @override
  State<AutoUpdateHost> createState() => _AutoUpdateHostState();
}

class _AutoUpdateHostState extends State<AutoUpdateHost> {
  Timer? _timer;
  String? _offeredVersion;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(seconds: 8), _check);
    });
    _timer = Timer.periodic(const Duration(hours: 6), (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (!mounted || _busy) return;
    final info = await UpdateService.check();
    if (!mounted || info == null) return;
    if (_offeredVersion == info.version) return;
    _offeredVersion = info.version;
    await NotificationService().add(AppNotification(
      id: newId('notif-update'),
      accountId: 'system',
      accountName: 'به‌روزرسانی TurkBot',
      body:
          'نسخه جدید ${info.version} آماده است. برای به‌روزرسانی خودکار داخل برنامه تأیید کن.',
      createdAt: DateTime.now(),
    ));
    if (!mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('نسخه جدید TurkBot ${info.version}'),
        content: Text(
          'به‌روزرسانی داخل خود برنامه دانلود و نصب می‌شود؛ '
          'نیازی به دانلود دستی نیست.'
          '${info.notes.isEmpty ? '' : '\n\n${info.notes}'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('بعداً'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('به‌روزرسانی خودکار'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    _busy = true;
    final progress = ValueNotifier<double>(0);
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('در حال دانلود به‌روزرسانی…'),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, v, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: v == 0 ? null : v),
              const SizedBox(height: 12),
              Text('${(v * 100).round()}٪'),
            ],
          ),
        ),
      ),
    ));
    final error = await UpdateService.downloadAndInstall(info,
        onProgress: (v) => progress.value = v);
    _busy = false;
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // progress
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          'دانلود تمام شد؛ نصب را تأیید کن تا نسخه ${info.version} نصب شود.'),
    ));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
