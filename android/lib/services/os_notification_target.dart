import 'dart:convert';

/// Routing target carried in an OS notification's payload.
///
/// PURE DART (no Flutter/plugin imports) on purpose: the payload
/// encode/decode is covered by `test/os_notification_target_test.dart`
/// without needing flutter_local_notifications installed.
///
/// [kind] decides where a tap / reply goes — always the account
/// (or session) the notification belongs to, never another
/// account's workspace (per-account isolation).
enum OsNotificationKind {
  /// A real account's chat (agent reply captured in a workspace).
  account,

  /// A council session room (session finished).
  council,

  /// The license screen (trial ended / license expiring).
  license,

  /// The announcements screen (a fresh promo announcement).
  announcement,

  /// Settings (backup done / failed).
  backup,
  confirmation,

  /// Legacy fallback: treated like [license] by the router.
  system,
}

class OsNotificationTarget {
  final OsNotificationKind kind;

  /// The in-app notification id (NotificationService entry).
  /// Mark-as-read deletes this entry; the OS id derives from it.
  final String notificationId;

  /// Account id for [OsNotificationKind.account]; null otherwise.
  final String? accountId;

  /// Session id for [OsNotificationKind.council], announcement id
  /// for [OsNotificationKind.announcement]; null otherwise.
  final String? targetId;

  const OsNotificationTarget({
    required this.kind,
    required this.notificationId,
    this.accountId,
    this.targetId,
  });

  /// Build the target from an in-app notification's routing
  /// fields, mirroring NotificationsScreen._open. Specific
  /// targetTypes are checked FIRST: an announcement uses
  /// accountId 'system' (like the trial-ended entry), so the
  /// license/system catch-all must come AFTER the announcement
  /// check, or announcements would route to the license screen.
  ///   * targetType 'council' -> the session room.
  ///   * targetType 'announcement' -> the announcements screen.
  ///   * targetType 'backup' / accountId 'backup' -> settings.
  ///   * targetType 'license' / accountId 'license' or 'system'
  ///     -> the license screen (the trial-ended notification
  ///     uses accountId 'system' and already routes to license).
  ///   * anything else -> that account's own chat.
  factory OsNotificationTarget.forNotification({
    required String notificationId,
    required String accountId,
    String? targetType,
    String? targetId,
  }) {
    if (targetType == 'council') {
      return OsNotificationTarget(
        kind: OsNotificationKind.council,
        notificationId: notificationId,
        targetId: targetId,
      );
    }
    if (targetType == 'announcement') {
      return OsNotificationTarget(
        kind: OsNotificationKind.announcement,
        notificationId: notificationId,
        targetId: targetId,
      );
    }
    if (targetType == 'confirmation') {
      return OsNotificationTarget(
        kind: OsNotificationKind.confirmation,
        notificationId: notificationId,
        targetId: targetId,
      );
    }
    if (targetType == 'backup' || accountId == 'backup') {
      return OsNotificationTarget(
        kind: OsNotificationKind.backup,
        notificationId: notificationId,
        targetId: targetId,
      );
    }
    if (targetType == 'license' || accountId == 'license') {
      return OsNotificationTarget(
        kind: OsNotificationKind.license,
        notificationId: notificationId,
        targetId: targetId,
      );
    }
    if (accountId == 'system' || accountId.isEmpty) {
      return OsNotificationTarget(
        kind: OsNotificationKind.system,
        notificationId: notificationId,
        targetId: targetId,
      );
    }
    return OsNotificationTarget(
      kind: OsNotificationKind.account,
      notificationId: notificationId,
      accountId: accountId,
    );
  }

  /// A notification is replyable only when there is a composer
  /// to reply in: an account chat or a council session room.
  /// License / announcement / backup notifications get no reply
  /// action (there is nothing to reply to).
  bool get replyable =>
      kind == OsNotificationKind.account ||
      kind == OsNotificationKind.council;

  /// Stable OS notification id derived from the in-app id, so
  /// the OS notification can be cancelled by id later. A plain
  /// hash (not String.hashCode — that is not stable across runs).
  static int osIdFor(String notificationId) {
    var h = 0;
    for (final c in notificationId.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h == 0 ? 1 : h;
  }

  int get osId => osIdFor(notificationId);

  String toPayload() => jsonEncode({
        'k': kind.name,
        'n': notificationId,
        if (accountId != null) 'a': accountId,
        if (targetId != null) 't': targetId,
      });

  static OsNotificationTarget? tryParse(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final data = jsonDecode(payload);
      if (data is! Map<String, dynamic>) return null;
      final kindRaw = data['k'];
      final idRaw = data['n'];
      if (kindRaw is! String || idRaw is! String || idRaw.isEmpty) {
        return null;
      }
      OsNotificationKind? kind;
      for (final k in OsNotificationKind.values) {
        if (k.name == kindRaw) kind = k;
      }
      if (kind == null) return null;
      final accountRaw = data['a'];
      final targetRaw = data['t'];
      return OsNotificationTarget(
        kind: kind,
        notificationId: idRaw,
        accountId: accountRaw is String && accountRaw.isNotEmpty
            ? accountRaw
            : null,
        targetId:
            targetRaw is String && targetRaw.isNotEmpty ? targetRaw : null,
      );
    } catch (_) {
      return null;
    }
  }
}
