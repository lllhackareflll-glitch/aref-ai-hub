import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Shared own-sent registry (1.1.74).
///
/// ROOT CAUSE of the 06:17 video (1.1.73 still failing):
/// own-sent evidence lived in three disconnected places —
/// the probe's per-view ownTexts, the bridge's in-memory
/// map, and nothing at all in NotificationService.add,
/// which every path funnels through. The background view
/// could fire (site Notification / unread preview) seconds
/// after Aref sent in the foreground, before any probe
/// registered his text anywhere that view checked; on
/// re-entry the catch-up path fired the same own text
/// again because the persisted signature was never saved
/// on the own-explained branch.
///
/// This registry is THE single own-sent record: static
/// (shared by foreground + background views in-process),
/// persisted (survives view recreation / app restart),
/// time-windowed (a text Aref sent 30+ minutes ago that
/// someone else later sends him is a real message).
/// NotificationService.add drops any body registered here,
/// whatever path produced it.
class OwnSentRegistry {
  static const _key = 'turkbot_own_sent';
  static const _storage = FlutterSecureStorage();
  static const window = Duration(minutes: 30);
  static const _capPerAccount = 50;

  /// accountId -> [(normalizedText, epochMs)]
  static final Map<String, List<(String, int)>> _mem = {};
  static bool _loaded = false;

  static String normalize(String v) => v
      .replaceAll(RegExp(r'^(you|شما)\s*:\s*', caseSensitive: false), '')
      .replaceAll(RegExp(r'^[✓✔]{1,2}\s*'), '')
      .replaceAll('ي', 'ی')
      .replaceAll('ك', 'ک')
      .replaceAll('\u200c', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      decoded.forEach((account, entries) {
        if (entries is List) {
          _mem['$account'] = entries
              .whereType<List>()
              .where((e) => e.length == 2)
              .map((e) => ('${e[0]}', (e[1] as num).toInt()))
              .toList();
        }
      });
    } catch (_) {}
  }

  static Future<void> _save() async {
    try {
      await _storage.write(
        key: _key,
        value: jsonEncode(_mem.map((k, v) =>
            MapEntry(k, v.map((e) => [e.$1, e.$2]).toList()))),
      );
    } catch (_) {}
  }

  static void _prune(String accountId, int nowMs) {
    final list = _mem[accountId];
    if (list == null) return;
    list.removeWhere(
        (e) => nowMs - e.$2 > window.inMilliseconds);
  }

  /// Register an own-sent text. Synchronous in-memory
  /// effect (callers on the send path must not await
  /// before the other view can fire); persistence is
  /// fire-and-forget.
  static void note(String accountId, String text) {
    final t = normalize(text);
    if (t.isEmpty || accountId.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = _mem.putIfAbsent(accountId, () => []);
    _prune(accountId, now);
    list.removeWhere((e) => e.$1 == t);
    list.add((t, now));
    if (list.length > _capPerAccount) {
      list.removeRange(0, list.length - _capPerAccount);
    }
    _load().then((_) => _save());
  }

  static bool isOwn(String accountId, String body) {
    final t = normalize(body);
    if (t.isEmpty) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    _prune(accountId, now);
    return (_mem[accountId] ?? const []).any((e) => e.$1 == t);
  }

  /// Async variant that first restores persisted entries
  /// (app restart / view recreation before any probe ran).
  static Future<bool> isOwnPersisted(
      String accountId, String body) async {
    await _load();
    return isOwn(accountId, body);
  }

  /// Test hook.
  static void resetForTest() {
    _mem.clear();
    _loaded = true;
  }
}
