import 'package:flutter_test/flutter_test.dart';

import 'package:aref_ai_hub/services/os_notification_target.dart';

void main() {
  group('OsNotificationTarget payload', () {
    test('account round-trips through the payload', () {
      const t = OsNotificationTarget(
        kind: OsNotificationKind.account,
        notificationId: 'notif-123',
        accountId: 'acc-9',
      );
      final back = OsNotificationTarget.tryParse(t.toPayload());
      expect(back, isNotNull);
      expect(back!.kind, OsNotificationKind.account);
      expect(back.notificationId, 'notif-123');
      expect(back.accountId, 'acc-9');
      expect(back.targetId, isNull);
      expect(back.replyable, isTrue);
    });

    test('council round-trips and stays replyable', () {
      const t = OsNotificationTarget(
        kind: OsNotificationKind.council,
        notificationId: 'council-notif-1',
        targetId: 'session-7',
      );
      final back = OsNotificationTarget.tryParse(t.toPayload());
      expect(back, isNotNull);
      expect(back!.kind, OsNotificationKind.council);
      expect(back.targetId, 'session-7');
      expect(back.accountId, isNull);
      expect(back.replyable, isTrue);
    });

    test('license / announcement / backup are not replyable', () {
      for (final kind in [
        OsNotificationKind.license,
        OsNotificationKind.announcement,
        OsNotificationKind.backup,
        OsNotificationKind.system,
      ]) {
        final t = OsNotificationTarget(
          kind: kind,
          notificationId: 'n-$kind',
        );
        final back = OsNotificationTarget.tryParse(t.toPayload());
        expect(back, isNotNull);
        expect(back!.kind, kind);
        expect(back.replyable, isFalse);
      }
    });

    test('garbage payloads parse to null, never throw', () {
      expect(OsNotificationTarget.tryParse(null), isNull);
      expect(OsNotificationTarget.tryParse(''), isNull);
      expect(OsNotificationTarget.tryParse('not json'), isNull);
      expect(OsNotificationTarget.tryParse('{"k":"nope","n":"x"}'), isNull);
      expect(OsNotificationTarget.tryParse('{"k":"account"}'), isNull);
      expect(OsNotificationTarget.tryParse('[]'), isNull);
    });

    test('forNotification mirrors the notification-centre routing', () {
      // Council session-ended.
      var t = OsNotificationTarget.forNotification(
        notificationId: 'c1',
        accountId: 'council',
        targetType: 'council',
        targetId: 'sess-1',
      );
      expect(t.kind, OsNotificationKind.council);
      expect(t.targetId, 'sess-1');

      // 1.1.71: generic system no longer routes to license
      // (tapping any notification opened activation).
      t = OsNotificationTarget.forNotification(
        notificationId: 't1',
        accountId: 'system',
      );
      expect(t.kind, OsNotificationKind.system);

      // License-expiring.
      t = OsNotificationTarget.forNotification(
        notificationId: 'l1',
        accountId: 'license',
        targetType: 'license',
      );
      expect(t.kind, OsNotificationKind.license);

      // Fresh announcement.
      t = OsNotificationTarget.forNotification(
        notificationId: 'a1',
        accountId: 'system',
        targetType: 'announcement',
        targetId: 'ann-5',
      );
      expect(t.kind, OsNotificationKind.announcement);
      expect(t.targetId, 'ann-5');

      // Backup done / failed.
      t = OsNotificationTarget.forNotification(
        notificationId: 'b1',
        accountId: 'backup',
        targetType: 'backup',
      );
      expect(t.kind, OsNotificationKind.backup);

      // A real account reply opens that account's own chat.
      t = OsNotificationTarget.forNotification(
        notificationId: 'r1',
        accountId: 'acc-42',
      );
      expect(t.kind, OsNotificationKind.account);
      expect(t.accountId, 'acc-42');
    });

    test('osId is stable, positive and distinct per id', () {
      expect(
        OsNotificationTarget.osIdFor('notif-abc'),
        OsNotificationTarget.osIdFor('notif-abc'),
      );
      expect(OsNotificationTarget.osIdFor('notif-abc'), greaterThan(0));
      expect(
        OsNotificationTarget.osIdFor('notif-abc'),
        isNot(OsNotificationTarget.osIdFor('notif-abd')),
      );
    });
  });
}
