import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:turkbot_fg/turkbot_fg.dart';

/// Monthly internet usage of TurkBot itself (1.1.70, Aref:
/// «مصرف اینترنت ماهانه»). Android: TrafficStats per-uid
/// rx/tx counters (cumulative since boot); each sample adds
/// the delta since the last sample to the current month and
/// persists it, so history survives restarts/reboots (a
/// reboot resets the counters; a negative delta re-baselines
/// instead of subtracting). Windows has no per-app counter
/// available to the app, so it reports unavailable honestly.
class DataUsageService {
  static const _key = 'data_usage_monthly_v1';
  static const _lastKey = 'data_usage_last_counters_v1';
  static const _storage = FlutterSecureStorage();

  static String monthKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}';

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes بایت';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} کیلوبایت';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} مگابایت';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} گیگابایت';
  }

  /// Pure delta math (tested): reboot/reset -> 0, never negative.
  static int delta(int now, int? last) {
    if (last == null || now < last) return 0;
    return now - last;
  }

  static Future<void> sample() async {
    if (!Platform.isAndroid) return;
    final counters = await TurkbotFg.trafficCounters();
    if (counters == null) return;
    final lastRaw = await _storage.read(key: _lastKey);
    int? lastRx, lastTx;
    if (lastRaw != null) {
      try {
        final m = jsonDecode(lastRaw) as Map<String, dynamic>;
        lastRx = (m['rx'] as num?)?.toInt();
        lastTx = (m['tx'] as num?)?.toInt();
      } catch (_) {}
    }
    final addRx = delta(counters.$1, lastRx);
    final addTx = delta(counters.$2, lastTx);
    if (addRx > 0 || addTx > 0) {
      final months = await monthly();
      final k = monthKey(DateTime.now());
      final cur = months[k] ?? (0, 0);
      months[k] = (cur.$1 + addRx, cur.$2 + addTx);
      await _storage.write(
          key: _key,
          value:
          jsonEncode({
            for (final e in months.entries)
              e.key: {'rx': e.value.$1, 'tx': e.value.$2}
          }));
    }
    await _storage.write(
        key: _lastKey,
        value: jsonEncode({'rx': counters.$1, 'tx': counters.$2}));
  }

  /// monthKey -> (receivedBytes, sentBytes), newest first.
  static Future<Map<String, (int, int)>> monthly() async {
    final raw = await _storage.read(key: _key);
    final out = <String, (int, int)>{};
    if (raw != null) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        for (final e in m.entries) {
          final v = e.value as Map<String, dynamic>;
          out[e.key] = (
            (v['rx'] as num?)?.toInt() ?? 0,
            (v['tx'] as num?)?.toInt() ?? 0
          );
        }
      } catch (_) {}
    }
    final keys = out.keys.toList()..sort((a, b) => b.compareTo(a));
    return {for (final k in keys) k: out[k]!};
  }
}
