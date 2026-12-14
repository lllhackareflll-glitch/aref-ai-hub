import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Self-reporting diagnostics for background sync (1.1.63).
///
/// Before this, every background-sync failure was swallowed by
/// `catch (_) {}`: on the user's phone WhatsApp capture failed
/// silently three releases in a row and neither the user nor
/// we could see WHY (logged-out page? named profiles
/// unsupported? probe timing out on a frozen hidden WebView?).
/// Now each account's live state is published here, shown in
/// Settings, and a short ring log is persisted so the next
/// failure explains itself on the device.
class BgAccountStatus {
  final String accountId;
  final String accountName;
  final String providerSlug;

  /// watching | logged-out | conflict | opening | probe-error |
  /// suspended-foreground | skipped-vpn | shared-mode | error
  final String state;
  final String detail;
  final int unreadCount;
  final DateTime? lastProbeAt;

  const BgAccountStatus({
    required this.accountId,
    required this.accountName,
    required this.providerSlug,
    required this.state,
    this.detail = '',
    this.unreadCount = 0,
    this.lastProbeAt,
  });

  /// One-line Persian summary for the Settings screen.
  String get summaryFa {
    final rawName = accountName.trim();
    final name = (rawName.isEmpty || RegExp(r'^\d+$').hasMatch(rawName))
        ? providerSlug
        : rawName;
    final stateFa = switch (state) {
      'watching' => 'در حال پایش ✅',
      'logged-out' => 'لاگین نیست ⚠️ (فضای کاری را باز کن و وارد شو)',
      'conflict' => 'تداخل پنجره ⚠️',
      'opening' => 'در حال باز شدن…',
      'probe-error' => 'خطای بررسی صفحه ⚠️',
      'suspended-foreground' => 'فضای کاری باز است (پایش با همان صفحه)',
      'skipped-vpn' => 'به‌خاطر نیاز به VPN در پس‌زمینه باز نمی‌شود',
      'error' => 'خطا ⚠️',
      'error-page' => 'صفحه خطای اتصال ⚠️ (دوباره تلاش می‌شود)',
      'load-error' => 'خطای بارگذاری ⚠️ (دوباره تلاش می‌شود)',
      _ => state,
    };
    final when = lastProbeAt == null
        ? ''
        : ' — آخرین بررسی ${lastProbeAt!.hour.toString().padLeft(2, '0')}:${lastProbeAt!.minute.toString().padLeft(2, '0')}:${lastProbeAt!.second.toString().padLeft(2, '0')}';
    final extra = detail.isEmpty ? '' : ' (\u2066$detail\u2069)';
    return '$name: $stateFa$extra\u2066$when\u2069';
  }
}

class BgSyncDiagnostics {
  static const _logKey = 'turkbot_bg_sync_log_v1';
  static const _alertKey = 'turkbot_bg_sync_alerts_v1';
  static const _sigKey = 'turkbot_bg_sync_unread_sig_v1';
  static const _storage = FlutterSecureStorage();

  /// Live per-account states, listened to by Settings.
  static final ValueNotifier<List<BgAccountStatus>> statuses =
      ValueNotifier(const []);

  static void publish(List<BgAccountStatus> next) {
    statuses.value = List.unmodifiable(dedupeStatuses(next));
  }

  /// 1.1.74: screenshot showed روبیکا/rubika x3 and
  /// همه‌کاره x2 — duplicate account records for the same
  /// real section. One monitoring entry per real
  /// account/section: dedupe by accountId, then by
  /// provider slug + normalized display name (fa/en
  /// aliases collapsed), preferring a watching entry.
  static List<BgAccountStatus> dedupeStatuses(
      List<BgAccountStatus> input) {
    const aliases = {
      'rubika': 'روبیکا', 'whatsapp': 'واتساپ',
      'telegram': 'تلگرام', 'instagram': 'اینستاگرام',
      'gmail': 'جیمیل',
    };
    String norm(String v) {
      var t = v.trim().toLowerCase()
          .replaceAll('ي', 'ی').replaceAll('ك', 'ک')
          .replaceAll(RegExp(r'\s+'), ' ');
      return aliases[t] ?? t;
    }
    final byKey = <String, BgAccountStatus>{};
    for (final st in input) {
      final key = st.accountId.isNotEmpty
          ? 'id:${st.accountId}'
          : 'slug:${st.providerSlug}|${norm(st.accountName)}';
      final slugKey =
          'slug:${st.providerSlug}|${norm(st.accountName)}';
      final existing = byKey[key] ?? byKey[slugKey];
      if (existing == null ||
          (existing.state != 'watching' && st.state == 'watching')) {
        byKey[key] = st;
        byKey[slugKey] = st;
      }
    }
    final winners = byKey.values.toSet();
    final seen = <BgAccountStatus>{};
    return [
      for (final st in input)
        if (winners.contains(st) && seen.add(st)) st,
    ];
  }

  /// Append one timestamped line to the persisted ring log
  /// (newest last, capped). Never throws.
  static Future<void> log(String line) async {
    try {
      final now = DateTime.now();
      final stamp =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
      final existing = await readLog();
      final next = [...existing, '$stamp $line'];
      final trimmed =
          next.length > 60 ? next.sublist(next.length - 60) : next;
      await _storage.write(key: _logKey, value: jsonEncode(trimmed));
    } catch (_) {}
  }

  static Future<List<String>> readLog() async {
    try {
      final raw = await _storage.read(key: _logKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.map((e) => '$e').toList();
    } catch (_) {}
    return const [];
  }

  /// Pure throttle decision (testable): alert at most once per
  /// [gap] for the same key.
  static bool alertDue(DateTime? last, DateTime now, Duration gap) =>
      last == null || now.difference(last) >= gap;

  /// Returns true (and records the alert) when an alert for
  /// [key] is due; false when throttled.
  static Future<bool> claimAlert(String key,
      {Duration gap = const Duration(hours: 6)}) async {
    try {
      final raw = await _storage.read(key: _alertKey);
      final map = <String, dynamic>{};
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) map.addAll(decoded);
      }
      final lastMs = (map[key] as num?)?.toInt();
      final last = lastMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastMs);
      final now = DateTime.now();
      if (!alertDue(last, now, gap)) return false;
      map[key] = now.millisecondsSinceEpoch;
      await _storage.write(key: _alertKey, value: jsonEncode(map));
      return true;
    } catch (_) {
      return true;
    }
  }

  /// Forget the throttle for [key] (e.g. account logged back
  /// in), so a future logout alerts again immediately.
  static Future<void> clearAlert(String key) async {
    try {
      final raw = await _storage.read(key: _alertKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && decoded.remove(key) != null) {
        await _storage.write(key: _alertKey, value: jsonEncode(decoded));
      }
    } catch (_) {}
  }

  /// Last unread signature we already notified for [accountId],
  /// persisted across restarts. This is what lets a message
  /// that arrived while TurkBot was closed (or before the
  /// first baseline probe) still notify exactly once instead
  /// of being swallowed as "baseline".
  static Future<String?> persistedSignature(String accountId) async {
    try {
      final raw = await _storage.read(key: _sigKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final v = decoded[accountId];
        return v is String && v.isNotEmpty ? v : null;
      }
    } catch (_) {}
    return null;
  }

  static Future<void> saveSignature(String accountId, String sig) async {
    try {
      final raw = await _storage.read(key: _sigKey);
      final map = <String, dynamic>{};
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) map.addAll(decoded);
      }
      if (sig.isEmpty) {
        map.remove(accountId);
      } else {
        map[accountId] = sig;
      }
      await _storage.write(key: _sigKey, value: jsonEncode(map));
    } catch (_) {}
  }
}
