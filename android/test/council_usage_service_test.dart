import 'package:aref_ai_hub/council/council_usage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory stand-in for flutter_secure_storage, so the daily
/// counter can be exercised without a device. The plugin channel
/// is 'plugins.it_nomads.com/flutter_secure_storage' with methods
/// read / write / delete taking {'key': ...} (+ 'value' on write).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final store = <String, String>{};

  setUp(() {
    store.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      final key = (args['key'] ?? '').toString();
      switch (call.method) {
        case 'read':
          return store[key];
        case 'write':
          store[key] = (args['value'] ?? '').toString();
          return null;
        case 'delete':
          store.remove(key);
          return null;
        case 'deleteAll':
          store.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(store);
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('council daily usage counting', () {
    test('fresh install: 0 used, full quota left', () async {
      final usage = CouncilUsageService();
      expect(await usage.usedToday(), 0);
      expect(await usage.remainingToday(3), 3);
      expect(await usage.canCreateToday(3), isTrue);
      expect(await usage.canCreateToday(0), isFalse);
    });

    test('recordSessionCreated increments only today', () async {
      final usage = CouncilUsageService();
      await usage.recordSessionCreated();
      expect(await usage.usedToday(), 1);
      expect(await usage.remainingToday(3), 2);
      await usage.recordSessionCreated();
      expect(await usage.usedToday(), 2);
      expect(await usage.remainingToday(3), 1);
      expect(await usage.canCreateToday(3), isTrue);
    });

    test('the limit blocks at exactly the daily quota', () async {
      final usage = CouncilUsageService();
      await usage.recordSessionCreated();
      expect(await usage.canCreateToday(1), isFalse);
      expect(await usage.remainingToday(1), 0);
      // One more record does not make "remaining" negative.
      await usage.recordSessionCreated();
      expect(await usage.remainingToday(1), 0);
    });

    test('a new local day resets the count', () async {
      final usage = CouncilUsageService();
      await usage.recordSessionCreated();
      await usage.recordSessionCreated();
      expect(await usage.usedToday(), 2);
      // Simulate yesterday's stored day: the count must read as 0
      // and the next record must start a fresh day at 1.
      final yesterday =
          DateTime.now().subtract(const Duration(days: 1));
      final key = CouncilUsageService.todayKey(yesterday);
      store['turkbot_council_usage_date'] = key;
      expect(await usage.usedToday(), 0);
      expect(await usage.remainingToday(1), 1);
      await usage.recordSessionCreated();
      expect(await usage.usedToday(), 1);
      expect(store['turkbot_council_usage_date'],
          CouncilUsageService.todayKey());
    });

    test('clear() wipes the stored usage', () async {
      final usage = CouncilUsageService();
      await usage.recordSessionCreated();
      expect(await usage.usedToday(), 1);
      await usage.clear();
      expect(await usage.usedToday(), 0);
    });

    test('todayKey renders a local yyyy-MM-dd date', () {
      expect(CouncilUsageService.todayKey(DateTime(2026, 12, 2, 23, 59)),
          '2026-12-02');
      expect(CouncilUsageService.todayKey(DateTime(2026, 1, 5, 0, 1)),
          '2026-01-05');
    });
  });
}
