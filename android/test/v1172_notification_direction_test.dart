import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:aref_ai_hub/services/web_notification_bridge.dart';
import 'package:aref_ai_hub/widgets/responsive_grid.dart';
import 'package:flutter/material.dart';
import 'package:aref_ai_hub/screens/home_overlay_screen.dart';
import 'package:aref_ai_hub/widgets/main_menu_nav.dart';
import 'package:aref_ai_hub/services/secretary_service.dart';

/// 1.1.72: notification direction (Aref device video
/// 2026-12-14 04:45 — own «چیزی برام نیومده» notified,
/// incoming silent). Probe JS now scopes badge rows to the
/// chat-list pane (nav/filter badges + row-climbing grabbed
/// the top row's own preview), signature carries verified
/// non-own unread rows only, and lastOwn/ownPreview texts
/// suppress any own-sent candidate body.
void main() {
  group('1.1.72 notification direction', () {
    test('own-send preview change, no badge rise -> no notify', () {
      // Before own send: 1 unread elsewhere, signature is
      // that verified unread row. After own send: top-row
      // preview changed to own text, but signature/count
      // are unchanged (own row never enters signature).
      const prev = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'نگهبان VPN5G|تست قبلی|1',
        unreadName: 'نگهبان VPN5G',
        unreadText: 'تست قبلی',
      );
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'نگهبان VPN5G|تست قبلی|1',
        unreadName: 'نگهبان VPN5G',
        unreadText: 'تست قبلی',
        lastOwnText: 'چیزی برام نیومده',
        ownPreviewText: 'چیزی برام نیومده',
      );
      expect(evaluateUnread(prev, cur).notify, isFalse);
    });

    test('own send with zero unread -> no notify, no clean body', () {
      const prev = UnreadProbe();
      const cur = UnreadProbe(
        lastOwnText: 'چیزی برام نیومده',
        ownPreviewText: 'چیزی برام نیومده',
      );
      expect(evaluateUnread(prev, cur).notify, isFalse);
      expect(cleanMessageNotification(cur), isNull);
    });

    test('badge rise + new incoming preview -> notify sender+text', () {
      const prev = UnreadProbe(
        lastOwnText: 'چیزی برام نیومده',
        ownPreviewText: 'چیزی برام نیومده',
      );
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'نگهبان VPN5G|تست پیام ورودی|1',
        unreadName: 'نگهبان VPN5G',
        unreadText: 'تست پیام ورودی',
        lastOwnText: 'چیزی برام نیومده',
        ownPreviewText: 'چیزی برام نیومده',
      );
      final d = evaluateUnread(prev, cur);
      expect(d.notify, isTrue);
      expect(d.reason, 'count-increase');
      final clean = cleanMessageNotification(cur);
      expect(clean!.title, 'نگهبان VPN5G');
      expect(clean.body, 'تست پیام ورودی');
    });

    test('badge rise + own-marked preview -> no notification body', () {
      // Preview extraction landed on own text (no شما:
      // prefix in Persian 1:1 list): suppressed by
      // lastOwn/ownPreview equality, never notified.
      const cur = UnreadProbe(
        badgeCount: 1,
        unreadName: 'ai Meta Face Or Insta',
        unreadText: 'چیزی برام نیومده',
        lastOwnText: 'چیزی برام نیومده',
        ownPreviewText: 'چیزی برام نیومده',
      );
      expect(cleanMessageNotification(cur), isNull);
      const prefixed = UnreadProbe(
        badgeCount: 1,
        unreadName: 'ai Meta Face Or Insta',
        unreadText: 'شما: چیزی برام نیومده',
      );
      expect(cleanMessageNotification(prefixed), isNull);
    });

    test('incoming while chat open (instant-read) -> notify', () {
      const prev = UnreadProbe(
        chatHeader: 'نگهبان VPN5G',
        incomingProven: true,
        lastIncoming: '[04:40, 14/12/2026] نگهبان VPN5G: |سلام',
        incomingSender: 'نگهبان VPN5G',
        incomingText: 'سلام',
        lastOwnText: 'چیزی برام نیومده',
      );
      const cur = UnreadProbe(
        chatHeader: 'نگهبان VPN5G',
        incomingProven: true,
        lastIncoming: '[04:46, 14/12/2026] نگهبان VPN5G: |پیام جدید تست',
        incomingSender: 'نگهبان VPN5G',
        incomingText: 'پیام جدید تست',
        lastOwnText: 'چیزی برام نیومده',
      );
      final d = evaluateUnread(prev, cur);
      expect(d.notify, isTrue);
      expect(d.reason, 'incoming-bubble-change');
      final clean = cleanMessageNotification(cur);
      expect(clean!.title, 'نگهبان VPN5G');
      expect(clean.body, 'پیام جدید تست');
    });

    test('own bubble misread as incoming text -> suppressed', () {
      const cur = UnreadProbe(
        chatHeader: 'ai Meta Face Or Insta',
        incomingProven: true,
        lastIncoming: '[04:44, 14/12/2026] عارف: |چیزی برام نیومده',
        incomingSender: 'عارف',
        incomingText: 'چیزی برام نیومده',
        lastOwnText: 'چیزی برام نیومده',
      );
      expect(cleanMessageNotification(cur), isNull);
    });

    test('probe JS: pane-scoped badges, no row climbing', () {
      expect(unreadProbeJs, contains('badgeScope'));
      expect(unreadProbeJs, contains('pane.contains(row)'));
      expect(unreadProbeJs, contains('dblcheck'));
      expect(unreadProbeJs, contains('ownPreview'));
      expect(unreadProbeJs, isNot(contains('up < 8')));
    });

    test('chat jid equal both directions -> still incoming (1.1.73)', () {
      // WhatsApp data-id jid is the CHAT id for true_ and
      // false_ alike; equality suppressed every 1:1
      // incoming notification in 1.1.72 (05:32 video).
      const cur = UnreadProbe(
        chatHeader: 'عارف',
        incomingProven: true,
        lastIncoming: '[04:44] عارف: |یادداشت خودم',
        incomingSender: 'عارف',
        incomingText: 'یادداشت خودم',
        incomingId: '989120000000@c.us',
        ownId: '989120000000@c.us',
      );
      expect(cleanMessageNotification(cur)!.body, 'یادداشت خودم');
      const other = UnreadProbe(
        chatHeader: 'نگهبان VPN5G',
        incomingProven: true,
        lastIncoming: '[04:46] نگهبان: |تست',
        incomingSender: 'نگهبان VPN5G',
        incomingText: 'تست',
        incomingId: '989130000000@c.us',
        ownId: '989120000000@c.us',
      );
      expect(cleanMessageNotification(other)!.body, 'تست');
    });

    test('bridge own-sent registry + dedupe claim', () {
      WebNotificationBridge.noteOwnSent('wa-1', 'پاسخ منشی');
      expect(WebNotificationBridge.isOwnSent('wa-1', 'پاسخ منشی'), isTrue);
      expect(WebNotificationBridge.isOwnSent('wa-1', 'پیام طرف مقابل'),
          isFalse);
      expect(WebNotificationBridge.claimOnce('wa-1|t|متن'), isTrue);
      expect(WebNotificationBridge.claimOnce('wa-1|t|متن'), isFalse);
    });

    test('responsive grid: phone 4, desktop many compact columns', () {
      expect(gridColumnsForWidth(360), 4);
      expect(gridColumnsForWidth(480), 4);
      expect(gridColumnsForWidth(700), 6);
      expect(gridColumnsForWidth(1000), 8);
      expect(gridColumnsForWidth(1400), 10);
      expect(gridColumnsForWidth(1920), 12);
    });

    testWidgets('Home icon lands directly on main menu', (tester) async {
      var reset = false;
      MainMenuNav.resetToMainMenu = () => reset = true;
      addTearDown(() => MainMenuNav.resetToMainMenu = null);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const Scaffold(
                      body: Center(child: HomeButton()),
                    ),
                  ),
                ),
                child: const Text('منوی اصلی'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('منوی اصلی'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.home), findsOneWidget);
      await tester.tap(find.byIcon(Icons.home));
      await tester.pumpAndSettle();
      // Back on root main menu, reset called, no overlay.
      expect(find.text('منوی اصلی'), findsOneWidget);
      expect(find.byIcon(Icons.home), findsNothing);
      expect(reset, isTrue);
    });

    test('secretary triggers on real incoming, never on own', () {
      // Real incoming: badge rise, sender != own, clean set.
      const incoming = UnreadProbe(
        badgeCount: 1,
        unreadName: 'نگهبان VPN5G',
        unreadText: 'سلام، تست منشی',
        lastOwnText: 'چیزی برام نیومده',
        ownPreviewText: 'چیزی برام نیومده',
      );
      final cleanIn = cleanMessageNotification(incoming);
      for (final slug in ['whatsapp', 'telegram', 'rubika', 'instagram']) {
        expect(
            SecretaryService.shouldTrigger(
                slug: slug, enabled: true, clean: cleanIn),
            isTrue,
            reason: slug);
      }
      // Own outgoing: clean is null -> never triggers.
      const own = UnreadProbe(
        badgeCount: 1,
        unreadName: 'ai Meta Face Or Insta',
        unreadText: 'چیزی برام نیومده',
        lastOwnText: 'چیزی برام نیومده',
        ownPreviewText: 'چیزی برام نیومده',
      );
      expect(cleanMessageNotification(own), isNull);
      expect(
          SecretaryService.shouldTrigger(
              slug: 'whatsapp',
              enabled: true,
              clean: cleanMessageNotification(own)),
          isFalse);
      // Held / off / unsupported never trigger.
      const held = CleanNotification('طاها', 'شماره کارت را بفرست');
      expect(
          SecretaryService.triggerReason(
              slug: 'whatsapp', enabled: true, clean: held),
          'held-sensitive');
      expect(
          SecretaryService.triggerReason(
              slug: 'whatsapp', enabled: false, clean: cleanIn),
          'secretary-off');
      expect(
          SecretaryService.triggerReason(
              slug: 'gmail', enabled: true, clean: cleanIn),
          'unsupported-web');
    });

    test('signature fallback parses name|preview|badge', () {
      const cur = UnreadProbe(
        badgeCount: 2,
        unreadSignature: 'طاها|سلام خوبی|2',
        lastOwnText: 'چیزی برام نیومده',
      );
      final clean = cleanMessageNotification(cur);
      expect(clean!.title, 'طاها');
      expect(clean.body, 'سلام خوبی');
    });
  });
}
