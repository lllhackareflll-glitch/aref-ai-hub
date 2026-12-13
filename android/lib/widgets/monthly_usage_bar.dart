import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/data_usage_service.dart';

/// Monthly internet usage at the TOP of ALL pages (Aref
/// 2026-12-14 03:03): current month only, so it resets to
/// zero when a new month starts. Hide/show persisted
/// (03:04). Windows: no per-app counter — says so honestly.
class MonthlyUsageBar extends StatefulWidget {
  const MonthlyUsageBar({super.key});
  @override
  State<MonthlyUsageBar> createState() => _MonthlyUsageBarState();
}

class _MonthlyUsageBarState extends State<MonthlyUsageBar> {
  static const _hideKey = 'monthly_usage_bar_hidden_v1';
  bool _hidden = false;
  String _label = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      const storage = FlutterSecureStorage();
      final hidden = await storage.read(key: _hideKey) == 'true';
      await DataUsageService.sample();
      final months = await DataUsageService.monthly();
      final cur = months[DataUsageService.monthKey(DateTime.now())];
      if (!mounted) return;
      setState(() {
        _hidden = hidden;
        _label = !Platform.isAndroid
            ? 'مصرف اینترنت این ماه: در ویندوز شمارنده ندارد'
            : 'مصرف اینترنت این ماه: '
                '${DataUsageService.formatBytes((cur?.$1 ?? 0) + (cur?.$2 ?? 0))}';
      });
    } catch (_) {}
  }

  Future<void> _toggle() async {
    const storage = FlutterSecureStorage();
    final next = !_hidden;
    await storage.write(key: _hideKey, value: next ? 'true' : 'false');
    if (mounted) setState(() => _hidden = next);
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).viewInsets.bottom > 0) {
      return const SizedBox.shrink();
    }
    if (_hidden) {
      return SafeArea(
        bottom: false,
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: IconButton(
            icon: const Icon(Icons.data_usage, size: 18),
            tooltip: 'نمایش مصرف اینترنت ماهانه',
            onPressed: _toggle,
          ),
        ),
      );
    }
    return SafeArea(
      bottom: false,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        color: const Color(0xFF1B1035),
        child: Row(
          children: [
            const Icon(Icons.data_usage, size: 16, color: Color(0xFFFBBF24)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(_label,
                  style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
            IconButton(
              icon: const Icon(Icons.visibility_off, size: 16),
              tooltip: 'مخفی کردن مصرف ماهانه',
              onPressed: _toggle,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          ],
        ),
      ),
    );
  }
}
