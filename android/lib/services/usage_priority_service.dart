import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/account.dart';

/// Most-used-first ordering (1.1.70, Aref: «اپ‌ها/وب‌ها/
/// ایجنت‌هایی که بیشتر استفاده می‌کنم اول با اولویت بالا»).
/// Every open records count + last-open time per account;
/// lists sort pinned first, then by usage score (frequency
/// with a recency bonus). A manual drag order, once set,
/// wins over usage sorting.
class UsagePriorityService {
  static const _usageKey = 'usage_priority_v1';
  static const _manualKey = 'usage_manual_order_v1';
  static const _storage = FlutterSecureStorage();

  static Future<void> recordOpen(String accountId) async {
    try {
      final usage = await loadUsage();
      final cur = usage[accountId] ?? (0, 0);
      usage[accountId] =
          (cur.$1 + 1, DateTime.now().millisecondsSinceEpoch);
      await _storage.write(
          key: _usageKey,
          value: jsonEncode({
            for (final e in usage.entries)
              e.key: {'count': e.value.$1, 'last': e.value.$2}
          }));
    } catch (_) {}
  }

  static Future<Map<String, (int, int)>> loadUsage() async {
    final out = <String, (int, int)>{};
    try {
      final raw = await _storage.read(key: _usageKey);
      if (raw != null) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        for (final e in m.entries) {
          final v = e.value as Map<String, dynamic>;
          out[e.key] = (
            (v['count'] as num?)?.toInt() ?? 0,
            (v['last'] as num?)?.toInt() ?? 0
          );
        }
      }
    } catch (_) {}
    return out;
  }

  static Future<void> saveManualOrder(List<String> ids) async {
    try {
      await _storage.write(key: _manualKey, value: jsonEncode(ids));
    } catch (_) {}
  }

  static Future<List<String>> loadManualOrder() async {
    try {
      final raw = await _storage.read(key: _manualKey);
      if (raw != null) {
        return (jsonDecode(raw) as List).map((e) => '$e').toList();
      }
    } catch (_) {}
    return [];
  }

  /// Pure ordering (tested): manual order wins when present;
  /// otherwise pinned, then score = count + recency bonus
  /// (opened in last day +5, last week +2), then last-open.
  static List<AgentAccount> sortAccounts(
    List<AgentAccount> accounts, {
    required Map<String, (int, int)> usage,
    required List<String> manualOrder,
    required int nowMs,
  }) {
    final list = [...accounts];
    if (manualOrder.isNotEmpty) {
      final rank = {
        for (var i = 0; i < manualOrder.length; i++) manualOrder[i]: i
      };
      list.sort((a, b) => (rank[a.id] ?? 1 << 30)
          .compareTo(rank[b.id] ?? 1 << 30));
      return list;
    }
    double score(AgentAccount a) {
      final u = usage[a.id];
      if (u == null) return 0;
      final ageDays = (nowMs - u.$2) / 86400000;
      return u.$1 + (ageDays < 1 ? 5 : ageDays < 7 ? 2 : 0);
    }

    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final byScore = score(b).compareTo(score(a));
      if (byScore != 0) return byScore;
      return (usage[b.id]?.$2 ?? 0).compareTo(usage[a.id]?.$2 ?? 0);
    });
    return list;
  }

  static Future<List<AgentAccount>> sorted(
      List<AgentAccount> accounts) async {
    final usage = await loadUsage();
    final manual = await loadManualOrder();
    return sortAccounts(accounts,
        usage: usage,
        manualOrder: manual,
        nowMs: DateTime.now().millisecondsSinceEpoch);
  }
}
