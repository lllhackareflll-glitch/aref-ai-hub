import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'safe_decode.dart';

/// One message notification: a new reply from a connected app
/// (an AI agent, Gmail, WhatsApp Web, ...), captured from that
/// app's workspace. This is the phone-notification-shade model:
/// a notification stays until the user reads it (opens the
/// account's chat, or taps the notification, or swipes it away)
/// and it survives app restarts.
///
/// NEW RULE (user order 2026-12-02 — replaces the build 0adaea0
/// rule where a banner faded after 2 minutes but the entry stayed
/// in the notification center): a notification/ad message
/// VANISHES COMPLETELY after 1 minute OR after being read.
/// (Shortened from 2 minutes to 1 minute by user order
/// 2026-12-03; the banner timer in messenger_screen.dart is
/// changed separately to match.)
/// The two kinds are treated differently (see [purgeExpiredSystem]
/// and [markRead]):
///   * System/council entries (accountId 'system' — e.g. the free
///     plan ended — or 'council' — e.g. a council session ended):
///     auto-deleted 1 minute after they were created, even if
///     never read.
///   * Agent-reply entries (a real accountId): stay until read,
///     and reading one DELETES it completely (tap, swipe, or
///     opening that account's chat).
///
/// The `read` field stays in the model and in JSON only for
/// backward compatibility with data stored before this rule; it
/// has NO operational meaning anymore — nothing is ever kept as
/// "read", it is deleted instead. Old stored entries with
/// read=true are cleaned up by [clearRead].
///
/// HONEST SCOPE: the app has no background service and never
/// polls a site — a notification is created only when a reply is
/// actually captured, i.e. when the user (or the conference
/// control room) opens that account's workspace and the capture
/// reads a new reply there. So this is a catch-up list for
/// replies the app has seen, not live push notifications.
class AppNotification {
  final String id;
  final String accountId;
  final String accountName;
  final String body;
  final DateTime createdAt;
  final bool read;

  /// Routing target for the tap action (optional). E.g. a council
  /// session-ended notification carries targetType 'council' and
  /// targetId = the session id, so tapping it opens that session
  /// room instead of an account chat. Null = no special target.
  final String? targetType;
  final String? targetId;

  const AppNotification({
    required this.id,
    required this.accountId,
    required this.accountName,
    required this.body,
    required this.createdAt,
    this.read = false,
    this.targetType,
    this.targetId,
  });

  AppNotification copyWith({
    bool? read,
    String? targetType,
    String? targetId,
  }) =>
      AppNotification(
        id: id,
        accountId: accountId,
        accountName: accountName,
        body: body,
        createdAt: createdAt,
        read: read ?? this.read,
        targetType: targetType ?? this.targetType,
        targetId: targetId ?? this.targetId,
      );

  factory AppNotification.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('notification without id');
    final createdRaw = safeStr(j['created_at']);
    return AppNotification(
      id: id,
      accountId: safeStr(j['account_id']),
      accountName: safeStr(j['account_name']),
      body: safeStr(j['body']),
      createdAt:
          DateTime.tryParse(createdRaw) ?? DateTime.fromMillisecondsSinceEpoch(0),
      read: safeBool(j['read']),
      // Lenient: missing/wrong-typed target fields mean "no target",
      // never a throw — old stored entries have no such keys.
      targetType: safeStrOrNull(j['target_type']),
      targetId: safeStrOrNull(j['target_id']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'account_id': accountId,
        'account_name': accountName,
        'body': body,
        'created_at': createdAt.toIso8601String(),
        'read': read,
        if (targetType != null) 'target_type': targetType,
        if (targetId != null) 'target_id': targetId,
      };
}

class NotificationService {
  static const _key = 'turkbot_notifications';
  static const _storage = FlutterSecureStorage();

  /// Newest first. Never throws — on any read failure the list
  /// is empty (a corrupt blob must not break the messenger).
  static const _maxKept = 100;

  /// System/council entries older than this are auto-deleted,
  /// even unread (rule 2026-12-02, shortened to 1 minute 2026-12-03).
  static const _systemExpiry = Duration(minutes: 1);

  /// True for the entries the 1-minute rule applies to:
  /// accountId 'system' (e.g. free plan ended) or 'council'
  /// (e.g. council session ended). Agent-reply entries (a real
  /// accountId) are never expired by time — only by being read.
  static bool _isExpiredSystem(AppNotification n, DateTime now) =>
      (n.accountId == 'system' || n.accountId == 'council') &&
      now.difference(n.createdAt) > _systemExpiry;

  /// Raw read + lenient parse + newest-first sort. No expiry
  /// filtering here — callers that need a clean list use [list]
  /// or [purgeExpiredSystem].
  Future<List<AppNotification>> _readAll() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <AppNotification>[];
      for (final e in decoded) {
        if (e is Map<String, dynamic>) {
          try {
            out.add(AppNotification.fromJson(e));
          } catch (_) {
            // Skip one corrupt entry, keep the rest.
          }
        }
      }
      out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Newest first. Expired system/council entries are deleted
  /// first, so a caller never sees a notification that should
  /// already have vanished.
  Future<List<AppNotification>> list() async {
    await purgeExpiredSystem();
    return _readAll();
  }

  Future<void> _save(List<AppNotification> items) async {
    try {
      await _storage.write(
        key: _key,
        value: jsonEncode(items.map((n) => n.toJson()).toList()),
      );
    } catch (_) {
      // Best-effort: a failed notification write must never
      // break the capture that triggered it.
    }
  }

  /// Add a notification for a newly captured agent reply.
  /// Skips an exact duplicate (same account + same body within
  /// the last minute) so a re-capture never spams the list.
  ///
  /// [targetType]/[targetId] (optional) override the routing
  /// target on the stored entry — e.g. targetType 'council',
  /// targetId = session id for a council session-ended
  /// notification. Existing call sites that pass only the
  /// notification are unaffected.
  Future<void> add(
    AppNotification n, {
    String? targetType,
    String? targetId,
  }) async {
    await purgeExpiredSystem();
    var item = n;
    if (targetType != null || targetId != null) {
      item = n.copyWith(targetType: targetType, targetId: targetId);
    }
    final items = await list();
    final now = DateTime.now();
    final dup = items.any((e) =>
        e.accountId == item.accountId &&
        e.body.trim() == item.body.trim() &&
        now.difference(e.createdAt).inMinutes < 1);
    if (dup) return;
    items.insert(0, item);
    if (items.length > _maxKept) items.removeRange(_maxKept, items.length);
    await _save(items);
  }

  /// Delete the entry with this [id]. No-op if it is not there.
  Future<void> delete(String id) async {
    final items = await list();
    final kept = items.where((n) => n.id != id).toList();
    if (kept.length != items.length) await _save(kept);
  }

  /// Delete every entry belonging to [accountId].
  Future<void> deleteForAccount(String accountId) async {
    final items = await list();
    final kept = items.where((n) => n.accountId != accountId).toList();
    if (kept.length != items.length) await _save(kept);
  }

  /// Delete system/council entries created more than 1 minute
  /// ago, even if unread (rule 2026-12-02, shortened to 1 minute
  /// 2026-12-03). Agent-reply
  /// entries are never touched by this. Called at the start of
  /// [list] and [add], so expired entries vanish on the next
  /// read — no live timer is needed. No-op when nothing expired.
  Future<void> purgeExpiredSystem() async {
    final items = await _readAll();
    final now = DateTime.now();
    final kept = items.where((n) => !_isExpiredSystem(n, now)).toList();
    if (kept.length != items.length) await _save(kept);
  }

  /// NEW MEANING (2026-12-02): reading a notification DELETES
  /// it completely — it is no longer just flipped to read=true.
  /// Call sites are unchanged: opening an account's chat, tapping
  /// a notification, or swiping it away now makes it vanish, per
  /// the user's rule. The `read` field stays in the model/JSON
  /// only for backward compatibility with old stored data.
  Future<void> markRead(String id) async {
    await delete(id);
  }

  /// Opening an account's chat means its replies were read:
  /// NEW MEANING — all of that account's notifications are now
  /// DELETED, not just marked read (see [markRead]). Existing
  /// call sites (e.g. AgentChatScreen on open) get the new
  /// behaviour with no code change.
  Future<void> markAllReadForAccount(String accountId) async {
    await deleteForAccount(accountId);
  }

  /// NEW MEANING (2026-12-02): deletes ALL notifications, not
  /// just flips them to read (see [markRead]).
  Future<void> markAllRead() async {
    final items = await list();
    if (items.isNotEmpty) await _save(const []);
  }

  /// Remove legacy read notifications (entries stored with
  /// read=true before the 2026-12-02 rule change). Unread entries
  /// are never removed by this — they stay until the user reads
  /// them (which now deletes them via [markRead]). In the new
  /// model no fresh entry is ever kept as "read", so this only
  /// ever cleans up old data.
  Future<void> clearRead() async {
    final items = await list();
    final kept = items.where((n) => !n.read).toList();
    if (kept.length != items.length) await _save(kept);
  }

  Future<int> unreadCount() async {
    final items = await list();
    return items.where((n) => !n.read).length;
  }
}
