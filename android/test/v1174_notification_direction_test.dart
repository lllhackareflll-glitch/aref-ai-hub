import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/own_sent_registry.dart';
import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:aref_ai_hub/services/bg_sync_diagnostics.dart';
import 'package:aref_ai_hub/services/nav_routing.dart';
import 'package:aref_ai_hub/services/web_context_menu.dart';
import 'package:aref_ai_hub/services/secretary_service.dart';
import 'package:aref_ai_hub/services/web_notification_bridge.dart';

/// 1.1.74: Aref live video 2026-12-14 06:17-06:18.
/// WhatsApp chat OPEN: incoming 06:16 (divider visible,
/// no notification), Aref sent own «باز مشکل پیام و
/// نوتیفیکیشن حل نشد پیام خودم میاد» 06:17, ~5s later
/// notification title «نگهبان ربات» body = HIS text;
/// leave + re-enter -> same own notification again;
/// dashboard new count 6-7 stale.
///
/// Root causes: own evidence in disconnected places
/// (per-view probe ownTexts, bridge in-memory map, none
/// in NotificationService.add); background view fired
/// before foreground registered the send; own-explained
/// branch never persisted the signature so re-entry
/// catch-up re-fired; 8s foreground probe missed the
/// incoming he answered inside the interval; stored
/// notifications never expired.
/// Fix: persisted shared OwnSentRegistry + central gate
/// in add(), compose-time own capture, bridge grace
/// recheck, lastBubbleOwn answered-chat guard with
/// proven-incoming body preference, signature persisted
/// on own-explained, 15-min dedupe, 24h entry expiry,
/// 4s foreground probe.
void main() {
  const ownText = 'باز مشکل پیام و نوتیفیکیشن حل نشد پیام خودم میاد';
  const inText = 'سلام، پیام تست ورودی';

  group('1.1.74 exact video sequence x10', () {
    for (var i = 0; i < 10; i++) {
      test('run $i: incoming open chat -> own reply -> '
          'leave -> re-enter: one incoming, zero own', () {
        // Probe before incoming: chat open, old incoming.
        const prev = UnreadProbe(
          chatHeader: 'نگهبان ربات',
          lastIncoming: 'false_123@c.us_X|[06:10, 14/12/2026] نگهبان ربات: |قبلی',
          incomingProven: true,
          incomingSender: 'نگهبان ربات',
          incomingText: 'قبلی',
        );
        // Incoming 06:16 + Aref replied 06:17 before the
        // probe ran: last bubble own, unread row preview
        // flipped to his text, badge still 1.
        const cur = UnreadProbe(
          badgeCount: 1,
          unreadSignature: 'نگهبان ربات||1|123@c.us',
          unreadName: 'نگهبان ربات',
          unreadText: ownText,
          chatHeader: 'نگهبان ربات',
          lastIncoming:
              'false_123@c.us_Y|[06:16, 14/12/2026] نگهبان ربات: |$inText',
          incomingProven: true,
          incomingSender: 'نگهبان ربات',
          incomingText: inText,
          lastOwnText: ownText,
          ownTexts: [ownText],
          lastBubbleOwn: true,
        );
        final decision = evaluateUnread(prev, cur);
        expect(decision.notify, isTrue,
            reason: 'the real incoming must notify');
        final clean = cleanMessageNotification(cur,
            preferIncoming:
                decision.reason == 'incoming-bubble-change');
        expect(clean, isNotNull);
        expect(clean!.body, inText,
            reason: 'body is the incoming, NEVER own text');
        expect(clean.title, 'نگهبان ربات');
        expect(isOwnExplained(cur), isFalse,
            reason: 'proven incoming exists, notify it once');

        // Re-entry: catch-up with persisted signature from
        // the notify above must stay silent.
        final reentry = evaluateCatchUp(cur.combinedSignature, cur);
        expect(reentry.notify, isFalse,
            reason: 'no duplicate on re-entry/reload');

        // Own-only state (incoming already notified,
        // preview own, no proven incoming text): silent
        // and own-explained so signature persists.
        const ownOnly = UnreadProbe(
          badgeCount: 1,
          unreadSignature: 'نگهبان ربات||1|123@c.us',
          unreadName: 'نگهبان ربات',
          unreadText: ownText,
          chatHeader: 'نگهبان ربات',
          lastOwnText: ownText,
          ownTexts: [ownText],
          lastBubbleOwn: true,
        );
        expect(cleanMessageNotification(ownOnly), isNull);
        expect(isOwnExplained(ownOnly), isTrue);
        // Even if own text extraction variants differ:
        const ownVariant = UnreadProbe(
          badgeCount: 1,
          unreadName: 'نگهبان ربات',
          unreadText: 'شما: $ownText',
          chatHeader: 'نگهبان ربات',
          lastBubbleOwn: true,
        );
        expect(cleanMessageNotification(ownVariant), isNull,
            reason: 'answered open chat preview never notifies');
        expect(isOwnExplained(ownVariant), isTrue);
      });
    }
  });

  group('own-sent registry (central gate evidence)', () {
    setUp(OwnSentRegistry.resetForTest);
    test('compose-captured own text is own in every view', () {
      OwnSentRegistry.note('wa1', ownText);
      expect(OwnSentRegistry.isOwn('wa1', ownText), isTrue);
      expect(OwnSentRegistry.isOwn('wa1', 'شما: $ownText'), isTrue);
      expect(WebNotificationBridge.isOwnSent('wa1', ownText), isTrue);
      expect(OwnSentRegistry.isOwn('wa2', ownText), isFalse,
          reason: 'per-account isolation');
      expect(OwnSentRegistry.isOwn('wa1', inText), isFalse);
    });
    test('fa normalization: ي/ك/ZWNJ variants match', () {
      OwnSentRegistry.note('wa1', 'مي‌خوام برم');
      expect(OwnSentRegistry.isOwn('wa1', 'می خوام برم'), isTrue);
    });
  });

  group('probe + bridge JS guards', () {
    test('probe reports last bubble direction', () {
      expect(unreadProbeJs.contains('lastOwnBubble'), isTrue);
      expect(unreadProbeJs.contains('lastOwnBubble = true'), isTrue);
      expect(unreadProbeJs.contains('lastOwnBubble = false'), isTrue);
    });
    test('bridge captures own send at compose time', () {
      expect(WebNotificationBridge.js.contains("type: 'own'"), isTrue);
      expect(WebNotificationBridge.js.contains('composeText'), isTrue);
      expect(WebNotificationBridge.js.contains("e.key === 'Enter'"),
          isTrue);
    });
  });

  group('background list variants', () {
    test('count rise, preview own, no open chat: silent', () {
      const prev = UnreadProbe(badgeCount: 0);
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'نگهبان ربات||1|123@c.us',
        unreadName: 'نگهبان ربات',
        unreadText: ownText,
        ownTexts: [ownText],
        ownPreviewText: ownText,
      );
      expect(evaluateUnread(prev, cur).notify, isTrue);
      expect(cleanMessageNotification(cur), isNull);
      expect(isOwnExplained(cur), isTrue,
          reason: 'baseline+signature advance, no retry loop');
    });
    test('genuine incoming in list still notifies', () {
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadName: 'نگهبان ربات',
        unreadText: inText,
        ownTexts: [ownText],
      );
      final clean = cleanMessageNotification(cur);
      expect(clean!.body, inText);
    });
  });

  group("Aref 3 rules 06:21 + transitions", () {
    bool sup(bool resumed, bool open, String header, String title) =>
        suppressForOpenChat(
            appResumed: resumed,
            sectionOpen: open,
            openChatHeader: header,
            notificationTitle: title);
    test('rule1 inside chat: silent (incoming and own)', () {
      expect(sup(true, true, 'نگهبان ربات', 'نگهبان ربات'), isTrue);
    });
    test('rule2 outside chat page: notify', () {
      // Dashboard / other section: section closed.
      expect(sup(true, false, 'نگهبان ربات', 'نگهبان ربات'), isFalse);
      // Inside WhatsApp but a DIFFERENT chat open.
      expect(sup(true, true, 'چت دیگر', 'نگهبان ربات'), isFalse);
      // Chat list (no chat open).
      expect(sup(true, true, '', 'نگهبان ربات'), isFalse);
    });
    test('rule3 background: notify', () {
      expect(sup(false, true, 'نگهبان ربات', 'نگهبان ربات'), isFalse);
      expect(sup(false, false, 'نگهبان ربات', 'نگهبان ربات'), isFalse);
    });
    test('transition open -> background -> incoming notifies', () {
      var resumed = true;
      expect(sup(resumed, true, 'نگهبان ربات', 'نگهبان ربات'), isTrue);
      resumed = false; // app backgrounded, chat still open in web
      expect(sup(resumed, true, 'نگهبان ربات', 'نگهبان ربات'), isFalse);
    });
    test('transition background -> open same chat -> silent', () {
      var resumed = false;
      expect(sup(resumed, true, 'نگهبان ربات', 'نگهبان ربات'), isFalse);
      resumed = true; // back inside the same chat
      expect(sup(resumed, true, 'نگهبان ربات', 'نگهبان ربات'), isTrue);
    });
    test('bridge open-chat registry follows the same rules', () {
      WebNotificationBridge.setOpenChat('wa1', 'نگهبان ربات');
      expect(WebNotificationBridge.isOpenChat('wa1', 'نگهبان ربات'),
          isTrue);
      expect(WebNotificationBridge.isOpenChat('wa1', 'دیگری'), isFalse);
      WebNotificationBridge.clearOpenChat('wa1'); // background/dispose
      expect(WebNotificationBridge.isOpenChat('wa1', 'نگهبان ربات'),
          isFalse);
    });
  });

  group('secretary 06:23 x10', () {
    for (var i = 0; i < 10; i++) {
      test('run $i trigger only proven incoming, claim once', () {
        const clean = CleanNotification('نگهبان ربات', 'سلام خوبی؟');
        for (final slug in ['whatsapp','telegram','rubika','instagram']) {
          expect(SecretaryService.triggerReason(
              slug: slug, enabled: true, clean: clean), 'incoming');
        }
        expect(SecretaryService.triggerReason(
            slug: 'whatsapp', enabled: false, clean: clean),
            'secretary-off');
        expect(SecretaryService.triggerReason(
            slug: 'whatsapp', enabled: true, clean: null),
            'not-proven-incoming',
            reason: 'own sent never triggers');
        expect(SecretaryService.triggerReason(
            slug: 'gmail', enabled: true, clean: clean),
            'unsupported-web');
        expect(SecretaryService.triggerReason(
            slug: 'whatsapp', enabled: true,
            clean: const CleanNotification('x', 'شماره کارت رو بفرست')),
            'held-sensitive');
        final body = 'پیام $i';
        expect(SecretaryService.claimIncoming('wa1', 'نگهبان ربات', body),
            isTrue);
        expect(SecretaryService.claimIncoming('wa1', 'نگهبان ربات', body),
            isFalse, reason: 'fg+bg double reply prevented');
      });
    }
    test('3 free providers present, no fake entries', () {
      expect(SecretaryService.freeProviders.length, 3);
    });
    test('send JS robust click + composer focus', () {
      final js = SecretaryService.sendJs('نگهبان ربات', 'سلام',
          slug: 'whatsapp');
      expect(js.contains('mousedown'), isTrue);
      final ts = SecretaryService.typeAndSendJs('سلام', slug: 'whatsapp');
      expect(ts.contains('box.click()'), isTrue);
    });
  });

  group('monitoring dedupe 06:24', () {
    BgAccountStatus st(String id, String name, String slug,
            [String state = 'watching']) =>
        BgAccountStatus(
            accountId: id, accountName: name,
            providerSlug: slug, state: state);
    test('روبیکا/rubika x3 + همه‌کاره x2 collapse', () {
      final out = BgSyncDiagnostics.dedupeStatuses([
        st('1', 'روبیکا', 'rubika'),
        st('2', 'rubika', 'rubika'),
        st('3', 'روبیکا', 'rubika', 'logged-out'),
        st('4', 'همه‌کاره', 'chatgpt'),
        st('5', 'همه‌کاره', 'chatgpt'),
        st('6', 'واتساپ', 'whatsapp'),
      ]);
      expect(out.length, 3);
      expect(out.where((e) => e.providerSlug == 'rubika').length, 1);
    });
    test('same id duplicates collapse, watching preferred', () {
      final out = BgSyncDiagnostics.dedupeStatuses([
        st('1', 'روبیکا', 'rubika', 'logged-out'),
        st('1', 'روبیکا', 'rubika'),
      ]);
      expect(out.length, 1);
      expect(out.single.state, 'watching');
    });
  });

  group('back history 06:27 x10', () {
    for (var i = 0; i < 10; i++) {
      test('run $i walks back, never loops, ends home/exit', () {
        final h = NavHistory();
        expect(h.current, NarrowView.dashboard);
        expect(h.back(), isNull, reason: 'home back = exit, not chats');
        h.visit(NarrowView.chats);
        expect(h.back(), NarrowView.dashboard);
        expect(h.back(), isNull, reason: 'no dashboard<->chats loop');
        h.visit(NarrowView.chats);
        h.visit(NarrowView.dashboard);
        h.visit(NarrowView.chats);
        // bounce entries collapse: depth stays small
        expect(h.depth, lessThanOrEqualTo(3));
        var steps = 0;
        while (h.back() != null) { steps++; }
        expect(steps, lessThanOrEqualTo(2));
        expect(h.current, NarrowView.dashboard);
      });
    }
    test('context menu never blocks paste in compose', () {
      expect(WebContextMenu.js.contains('contenteditable'), isTrue);
      expect(WebContextMenu.js.contains('if (editable) return'), isTrue);
    });
  });
}
