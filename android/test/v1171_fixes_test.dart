import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/bg_sync_diagnostics.dart';
import 'package:aref_ai_hub/services/data_usage_service.dart';
import 'package:aref_ai_hub/services/os_notification_target.dart';
import 'package:aref_ai_hub/services/secretary_service.dart';
import 'package:aref_ai_hub/services/unread_detector.dart';

void main() {
  group('1.1.71 Aref live-test fixes', () {
    test('own-sent preview never becomes notification body', () {
      for (final own in ['You: سلام', 'شما: سلام', '✓✓ سلام']) {
        final c = cleanMessageNotification(UnreadProbe(
            badgeCount: 1, unreadName: 'طاها', unreadText: own));
        expect(c, isNull, reason: own);
      }
    });

    test('incoming preview notifies with sender + text', () {
      final c = cleanMessageNotification(const UnreadProbe(
          badgeCount: 1,
          unreadName: 'نگهبان VPN5G',
          unreadText: 'تست اعلان پیام'));
      expect(c!.title, 'نگهبان VPN5G');
      expect(c.body, 'تست اعلان پیام');
    });

    test('probe JS: visible-QR login detection + own-row guard', () {
      expect(unreadProbeJs, contains('qrVisible'));
      expect(unreadProbeJs, contains('msg-dblcheck'));
      expect(unreadProbeJs, contains('ownRow'));
    });

    test('confirmation notification routes to confirmation, not license',
        () {
      final t = OsNotificationTarget.forNotification(
        notificationId: 'c1',
        accountId: 'system',
        targetType: 'confirmation',
      );
      expect(t.kind, OsNotificationKind.confirmation);
      final sys = OsNotificationTarget.forNotification(
        notificationId: 's1',
        accountId: 'system',
      );
      expect(sys.kind, isNot(OsNotificationKind.license));
    });

    test('secretary supported webs + per-web selectors', () {
      expect(SecretaryService.isSupported('whatsapp'), isTrue);
      expect(SecretaryService.isSupported('telegram'), isTrue);
      expect(SecretaryService.isSupported('rubika'), isTrue);
      expect(SecretaryService.isSupported('instagram'), isTrue);
      expect(SecretaryService.isSupported('gmail'), isFalse);
      expect(SecretaryService.typeAndSendJs('سلام', slug: 'telegram'),
          contains('input-message-input'));
      expect(SecretaryService.typeAndSendJs('سلام', slug: 'whatsapp'),
          contains('data-tab'));
      expect(SecretaryService.sendJs('طاها', 'سلام', slug: 'rubika'),
          contains('chat'));
      expect(SecretaryService.verifyHeaderJs('طاها'), contains('mismatch'));
      expect(SecretaryService.shouldHold('رمز کارت را بفرست'), isTrue);
      expect(SecretaryService.shouldHold('سلام خوبی؟'), isFalse);
    });

    test('monthly usage resets by month key', () {
      expect(DataUsageService.monthKey(DateTime(2026, 12, 14)), '2026-12');
      expect(DataUsageService.monthKey(DateTime(2027, 1, 1)), '2027-01');
      expect(DataUsageService.delta(100, 40), 60);
      expect(DataUsageService.delta(10, 40), 0);
    });

    test('diagnostics: numeric junk name cleaned, error states mapped',
        () {
      const st = BgAccountStatus(
        accountId: 'x',
        accountName: '9402',
        providerSlug: 'rubika',
        state: 'load-error',
        detail: '-8 net::ERR_TIMED_OUT',
      );
      expect(st.summaryFa, startsWith('rubika:'));
      expect(st.summaryFa, contains('خطای بارگذاری'));
      expect(st.summaryFa, isNot(startsWith('9402')));
    });
  });
}
