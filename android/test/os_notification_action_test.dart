import 'package:aref_ai_hub/services/os_notification_service.dart';
import 'package:aref_ai_hub/services/os_notification_target.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final target = OsNotificationTarget.forNotification(
    notificationId: 'n1',
    accountId: 'wa-1',
    targetType: null,
    targetId: null,
  );
  NotificationResponse resp(String? actionId, {String? input}) =>
      NotificationResponse(
        notificationResponseType:
            NotificationResponseType.selectedNotificationAction,
        actionId: actionId,
        input: input,
        payload: target.toPayload(),
      );

  test('خوانده شد action parses to markRead', () {
    final a = OsNotificationService.parseResponse(resp('mark_read'));
    expect(a?.kind, OsNotificationActionKind.markRead);
    expect(a?.target.notificationId, 'n1');
  });

  test('payload carries chat title + body for tombstone/reply', () {
    final t = OsNotificationTarget.forNotification(
      notificationId: 'n2', accountId: 'wa-1',
      chatTitle: 'نگهبان ربات', body: 'سلام عارف');
    final back = OsNotificationTarget.tryParse(t.toPayload());
    expect(back?.chatTitle, 'نگهبان ربات');
    expect(back?.body, 'سلام عارف');
    expect(back?.replyable, isTrue);
  });

  test('پاسخ action parses with inline text', () {
    final a =
        OsNotificationService.parseResponse(resp('reply', input: ' سلام '));
    expect(a?.kind, OsNotificationActionKind.reply);
    expect(a?.replyText, 'سلام');
  });
}
