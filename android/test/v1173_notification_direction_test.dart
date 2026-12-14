import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:aref_ai_hub/services/web_notification_bridge.dart';

/// 1.1.73: Aref live phone video 2026-12-14 05:32.
/// Chat OPEN in TurkBot WhatsApp: he sends
/// «چقدر زمان میبره؟» -> notification with his OWN text;
/// incoming «معلوم نیست طاها...» -> NO notification; he
/// sends «اوکی مرسی خبر یادت نره» -> own notification
/// again. Mechanisms: (1) unread-row preview = latest
/// message, flips to own reply while badge stays 1 in
/// the background view; preview inside the signature
/// fired signature-change with own body, own evidence
/// empty in that view. (2) badges counted without a
/// chat row (nav/divider). Fix: signature without
/// preview, row-validated badges, ownTexts registry,
/// own-explained baseline advance, bubble data-id.
void main() {
  group('1.1.73 video scenario x10', () {
    for (var i = 0; i < 10; i++) {
      test('run $i: incoming then fast own reply, no own notify', () {
        // Background view, chat list: badge 1, preview is
        // the incoming text.
        const prev = UnreadProbe(
          badgeCount: 1,
          unreadSignature: 'ai Meta Face Or Insta||1|123@c.us',
          unreadName: 'ai Meta Face Or Insta',
          unreadText: 'معلوم نیست طاها، دست پشتیبانی',
          ownTexts: ['چقدر زمان میبره؟'],
        );
        // Aref replies before next probe: preview flips to
        // his own text, badge still 1, signature identity
        // unchanged (no preview inside).
        const cur = UnreadProbe(
          badgeCount: 1,
          unreadSignature: 'ai Meta Face Or Insta||1|123@c.us',
          unreadName: 'ai Meta Face Or Insta',
          unreadText: 'اوکی مرسی خبر یادت نره',
          ownTexts: ['چقدر زمان میبره؟', 'اوکی مرسی خبر یادت نره'],
          ownPreviewText: 'اوکی مرسی خبر یادت نره',
        );
        expect(evaluateUnread(prev, cur).notify, isFalse,
            reason: 'own reply must never fire');
        expect(cleanMessageNotification(cur), isNull,
            reason: 'own preview is never a body');
        expect(isOwnExplained(cur), isTrue);
      });
    }

    test('legacy signature with preview: own flip does not fire', () {
      const prev = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'ai Meta|معلوم نیست طاها|1|123@c.us',
        unreadText: 'معلوم نیست طاها',
      );
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'ai Meta|اوکی مرسی خبر یادت نره|1|123@c.us',
        unreadText: 'اوکی مرسی خبر یادت نره',
        ownTexts: ['اوکی مرسی خبر یادت نره'],
      );
      expect(signatureKey(prev.unreadSignature),
          signatureKey(cur.unreadSignature));
      expect(evaluateUnread(prev, cur).notify, isFalse);
    });

    test('count rise, preview already own -> no own body', () {
      const prev = UnreadProbe();
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'ai Meta||1|123@c.us',
        unreadName: 'ai Meta',
        unreadText: 'چقدر زمان میبره؟',
        ownTexts: ['چقدر زمان میبره؟'],
      );
      expect(evaluateUnread(prev, cur).notify, isTrue);
      expect(cleanMessageNotification(cur), isNull);
      expect(isOwnExplained(cur), isTrue);
    });

    test('incoming in OPEN chat notifies sender+text', () {
      const prev = UnreadProbe(
        chatHeader: 'ai Meta Face Or Insta',
        lastIncoming: 'false_123@c.us_AAA|[5:22] ai Meta: |آره طاها',
        incomingProven: true,
        incomingSender: 'ai Meta',
        incomingText: 'آره طاها',
        incomingId: '123@c.us',
        ownTexts: ['منتظر خبرت هستم پس'],
      );
      const cur = UnreadProbe(
        chatHeader: 'ai Meta Face Or Insta',
        lastIncoming:
            'false_123@c.us_BBB|[5:23] ai Meta: |معلوم نیست طاها، دست پشتیبانی',
        incomingProven: true,
        incomingSender: 'ai Meta',
        incomingText: 'معلوم نیست طاها، دست پشتیبانی',
        incomingId: '123@c.us',
        ownId: '123@c.us',
        ownTexts: ['منتظر خبرت هستم پس', 'چقدر زمان میبره؟'],
      );
      final d = evaluateUnread(prev, cur);
      expect(d.notify, isTrue);
      expect(d.reason, 'incoming-bubble-change');
      final clean = cleanMessageNotification(cur);
      expect(clean!.body, 'معلوم نیست طاها، دست پشتیبانی');
    });

    test('own send in open chat: bubble unchanged, no notify', () {
      const prev = UnreadProbe(
        chatHeader: 'ai Meta',
        lastIncoming: 'false_123@c.us_AAA|[5:22] ai Meta: |آره طاها',
        incomingProven: true,
        incomingText: 'آره طاها',
        ownTexts: ['منتظر خبرت هستم پس'],
      );
      const cur = UnreadProbe(
        chatHeader: 'ai Meta',
        lastIncoming: 'false_123@c.us_AAA|[5:22] ai Meta: |آره طاها',
        incomingProven: true,
        incomingText: 'آره طاها',
        ownTexts: ['منتظر خبرت هستم پس', 'چقدر زمان میبره؟'],
        lastOwnText: 'چقدر زمان میبره؟',
      );
      expect(evaluateUnread(prev, cur).notify, isFalse);
    });

    test('badge rise + incoming preview notifies incoming', () {
      const prev = UnreadProbe(ownTexts: ['چقدر زمان میبره؟']);
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'ai Meta||1|123@c.us',
        unreadName: 'ai Meta',
        unreadText: 'معلوم نیست طاها',
        ownTexts: ['چقدر زمان میبره؟'],
      );
      expect(evaluateUnread(prev, cur).notify, isTrue);
      expect(cleanMessageNotification(cur)!.body, 'معلوم نیست طاها');
    });

    test('different chat unread, same count -> signature fire', () {
      const prev = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'ChatA||1|1@c.us',
        unreadName: 'ChatA',
        unreadText: 'سلام',
      );
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'ChatB||1|2@c.us',
        unreadName: 'ChatB',
        unreadText: 'علیک',
      );
      final d = evaluateUnread(prev, cur);
      expect(d.notify, isTrue);
      expect(d.reason, 'unread-signature-change');
      expect(cleanMessageNotification(cur)!.body, 'علیک');
    });

    test('bridge registry: probe own texts suppress echo', () {
      WebNotificationBridge.noteOwnSent('acc73', 'اوکی مرسی خبر یادت نره');
      expect(
          WebNotificationBridge.isOwnSent(
              'acc73', 'اوکی مرسی خبر یادت نره'),
          isTrue);
      expect(
          WebNotificationBridge.isOwnSent('acc73', 'معلوم نیست طاها'),
          isFalse);
    });

    test('probe JS: row-validated badges + ownTexts + no preview sig',
        () {
      expect(unreadProbeJs, contains('ownTexts'));
      expect(unreadProbeJs, contains("np.name + '||'"));
      expect(unreadProbeJs, contains('noteBadgeRow(badgeRowOf(els[i]), n)'));
      expect(unreadProbeJs, contains('خوانده‌نشده'));
    });
  });
}
