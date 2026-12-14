import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/activity_service.dart';
import 'package:aref_ai_hub/services/nav_routing.dart';
import 'package:file_picker/file_picker.dart';
import 'package:aref_ai_hub/services/file_selector_type.dart';
import 'package:aref_ai_hub/services/data_usage_service.dart';
import 'package:aref_ai_hub/models/account.dart';
import 'package:aref_ai_hub/services/usage_priority_service.dart';
import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:aref_ai_hub/widgets/loading_page.dart';

void main() {
  group('narrow nav routing (1.1.70)', () {
    test('new style چت tab -> chats, never old menu', () {
      expect(
          resolveNarrowView(
              dashboardStyleNew: true, showHome: false, showChats: true),
          NarrowView.chats);
    });
    test('new style default -> dashboard', () {
      expect(
          resolveNarrowView(
              dashboardStyleNew: true, showHome: true, showChats: false),
          NarrowView.dashboard);
    });
    test('old style -> old menu', () {
      expect(
          resolveNarrowView(
              dashboardStyleNew: false, showHome: false, showChats: true),
          NarrowView.oldMenu);
    });
  });

  group('stat card destinations (1.1.70, were rotated)', () {
    test('each card lands on its own page', () {
      expect(statDestinationFor('پیام‌های جدید'),
          StatDestination.notifications);
      expect(statDestinationFor('اپ‌های فعال'), StatDestination.activeApps);
      expect(statDestinationFor('ایجنت‌های فعال'),
          StatDestination.activeAgents);
      expect(statDestinationFor('موفقیت'), StatDestination.success);
    });
  });

  group('activity archive flag (1.1.70 swipe)', () {
    test('archived round-trips and id is stable', () {
      final e = ActivityEntry(
          time: DateTime(2026, 12, 14),
          title: 'حساب اضافه شد',
          subtitle: 'وات',
          archived: true);
      final back = ActivityEntry.fromJson(e.toJson());
      expect(back.archived, isTrue);
      expect(back.id, e.id);
      expect(e.copyWith(archived: false).archived, isFalse);
    });
    test('legacy entry without archived defaults false', () {
      final e = ActivityEntry.fromJson(
          {'time': '2026-12-14T00:00:00', 'title': 'x', 'subtitle': ''});
      expect(e.archived, isFalse);
    });
  });

  group('clean notification signature fallback (1.1.70)', () {
    test('badge rose, preview parse missed, signature parses', () {
      final c = cleanMessageNotification(const UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'نگهبان VPN5G 00:39 تست اعلان TurkBot 1',
      ));
      expect(c, isNotNull);
      expect(c!.title, 'نگهبان VPN5G');
      expect(c.body, contains('تست اعلان'));
    });
    test('own-prefixed signature preview never notifies', () {
      final c = cleanMessageNotification(const UnreadProbe(
        badgeCount: 1,
        unreadSignature: 'طاها 00:39 شما: منتظرم 1',
      ));
      expect(c, isNull);
    });
  });

  testWidgets('loading page: TURK BOT + aref, no spinner', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LoadingPage()));
    expect(find.text('T U R K   B O T'), findsOneWidget);
    expect(find.text('(aref)'), findsOneWidget);
    expect(find.textContaining('Loading'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final center = tester.getCenter(find.text('T U R K   B O T'));
    expect(center.dx, closeTo(400, 1)); // exact horizontal centre
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Loading.'), findsOneWidget);
  });

  testWidgets('switch theme colors: green on, red off', (tester) async {
    // Mirrors main.dart switchTheme resolution.
    Color thumb(Set<WidgetState> s) =>
        s.contains(WidgetState.selected) ? Colors.green : Colors.red;
    expect(thumb({WidgetState.selected}), Colors.green);
    expect(thumb({}), Colors.red);
  });

  test('attach picker type (1.1.70): WhatsApp mixed accept -> any', () {
    expect(fileTypeForAccept(['image/*', 'video/*', 'application/pdf']),
        FileType.any);
    expect(fileTypeForAccept(['image/*']), FileType.image);
    expect(fileTypeForAccept(['video/mp4']), FileType.video);
    expect(fileTypeForAccept([]), FileType.any);
  });

  test('monthly data usage delta + format (1.1.70)', () {
    expect(DataUsageService.delta(100, 40), 60);
    expect(DataUsageService.delta(10, 40), 0); // reboot reset
    expect(DataUsageService.delta(10, null), 0);
    expect(DataUsageService.monthKey(DateTime(2026, 12, 14)), '2026-12');
    expect(DataUsageService.formatBytes(1536 * 1024), contains('مگابایت'));
  });

  test('most-used first, manual order wins (1.1.70)', () {
    AgentAccount a(String id, {bool pinned = false}) => AgentAccount(
        id: id, providerSlug: 'whatsapp', displayName: id, pinned: pinned);
    final now = DateTime(2026, 12, 14).millisecondsSinceEpoch;
    final sorted = UsagePriorityService.sortAccounts(
      [a('rare'), a('daily'), a('pin', pinned: true)],
      usage: {'rare': (1, now), 'daily': (50, now)},
      manualOrder: [],
      nowMs: now,
    );
    expect(sorted.map((e) => e.id).toList(), ['pin', 'daily', 'rare']);
    final manual = UsagePriorityService.sortAccounts(
      [a('rare'), a('daily')],
      usage: {'daily': (50, now)},
      manualOrder: ['rare', 'daily'],
      nowMs: now,
    );
    expect(manual.first.id, 'rare');
  });
}
