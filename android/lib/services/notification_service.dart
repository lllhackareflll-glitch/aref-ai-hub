import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'safe_decode.dart';

/// One message notification: a new reply from a connected app
/// (an AI agent, Gmail, WhatsApp Web, ...), captured from that
/// app's workspace. This is the phone-notification-shade model:
/// a notification stays until the user reads it (opens the
/// account's chat, or taps the notification, or swipes it away)
/// and it survives app restarts. Read notifications are kept
/// until the user clears them.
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

  const AppNotification({
    required this.id,
    required this.accountId,
    required this.accountName,
    required this.body,
    required this.createdAt,
    this.read = false,
  });

  AppNotification copyWith({bool? read}) => AppNotification(
        id: id,
        accountId: accountId,
        accountName: accountName,
        body: body,
        createdAt: createdAt,
        read: read ?? this.read,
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
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'account_id': accountId,
        'account_name': accountName,
        'body': body,
        'created_at': createdAt.toIso8601String(),
        'read': read,
      };
}

class NotificationService {
  static const _key = 'turkbot_notifications';
  static const _storage = FlutterSecureStorage();

  /// Newest first. Never throws — on any read failure the list
  /// is empty (a corrupt blob must not break the messenger).
  static const _maxKept = 100;

  Future<List<AppNotification>> list() async {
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
  Future<void> add(AppNotification n) async {
    final items = await list();
    final now = DateTime.now();
    final dup = items.any((e) =>
        e.accountId == n.accountId &&
        e.body.trim() == n.body.trim() &&
        now.difference(e.createdAt).inMinutes < 1);
    if (dup) return;
    items.insert(0, n);
    if (items.length > _maxKept) items.removeRange(_maxKept, items.length);
    await _save(items);
  }

  Future<void> markRead(String id) async {
    final items = await list();
    var changed = false;
    for (var i = 0; i < items.length; i++) {
      if (items[i].id == id && !items[i].read) {
        items[i] = items[i].copyWith(read: true);
        changed = true;
      }
    }
    if (changed) await _save(items);
  }

  /// Opening an account's chat means its replies were read:
  /// mark all of that account's notifications read.
  Future<void> markAllReadForAccount(String accountId) async {
    final items = await list();
    var changed = false;
    for (var i = 0; i < items.length; i++) {
      if (items[i].accountId == accountId && !items[i].read) {
        items[i] = items[i].copyWith(read: true);
        changed = true;
      }
    }
    if (changed) await _save(items);
  }

  Future<void> markAllRead() async {
    final items = await list();
    var changed = false;
    for (var i = 0; i < items.length; i++) {
      if (!items[i].read) {
        items[i] = items[i].copyWith(read: true);
        changed = true;
      }
    }
    if (changed) await _save(items);
  }

  /// Remove read notifications; unread ones are never removed
  /// by this — they stay until the user reads them.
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
