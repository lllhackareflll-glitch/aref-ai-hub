import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// One activity-log entry: something the user did in the app
/// (an account added or deleted). The log is local-only, newest
/// first, capped at 30 entries. Nothing is invented here — entries
/// are only created by explicit record() calls from real actions.
class ActivityEntry {
  final DateTime time;
  final String title;
  final String subtitle;

  const ActivityEntry({
    required this.time,
    required this.title,
    required this.subtitle,
  });

  factory ActivityEntry.fromJson(Map<String, dynamic> j) => ActivityEntry(
        time: DateTime.tryParse(j['time'] as String? ?? '') ?? DateTime.now(),
        title: j['title'] as String? ?? '',
        subtitle: j['subtitle'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'title': title,
        'subtitle': subtitle,
      };
}

/// Local activity log, stored encrypted on the device.
class ActivityService {
  static const _storage = FlutterSecureStorage();
  static const _key = 'turkbot_activity';
  static const _cap = 30;

  /// Records one entry (newest first). Failures are swallowed:
  /// the log must never break the action it describes.
  Future<void> record(String title, String subtitle) async {
    try {
      final items = await list();
      items.insert(
        0,
        ActivityEntry(time: DateTime.now(), title: title, subtitle: subtitle),
      );
      final capped = items.take(_cap).toList();
      await _storage.write(
        key: _key,
        value: jsonEncode(capped.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // Activity log is best-effort only.
    }
  }

  /// All entries, newest first. Empty when nothing was recorded.
  Future<List<ActivityEntry>> list() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List;
      return decoded
          .map((e) => ActivityEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// Persian relative time, e.g. 'همین حالا', '2 دقیقه پیش',
/// '1 ساعت پیش', '3 روز پیش'. Falls back to a short date.
String persianRelativeTime(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inSeconds < 60) return 'همین حالا';
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes;
    return '$m دقیقه پیش';
  }
  if (diff.inHours < 24) {
    final h = diff.inHours;
    return '$h ساعت پیش';
  }
  if (diff.inDays < 30) {
    final d = diff.inDays;
    return '$d روز پیش';
  }
  return '${time.year}/${time.month}/${time.day}';
}
