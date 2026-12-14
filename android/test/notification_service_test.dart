import 'package:aref_ai_hub/services/notification_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression (1.1.61): NotificationService.add crashed with
/// "Unsupported operation: Cannot add to an unmodifiable list"
/// when storage was empty — _readAll returned `const []` and
/// add() inserted into it. On Windows CI this killed the real
/// new-message path before the toast; on Android the same crash
/// would kill the shade notification. Empty storage is the
/// normal first-message case, so add() must work from empty.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final store = <String, String>{};

  setUp(() {
    store.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = (call.arguments as Map?) ?? {};
      switch (call.method) {
        case 'read':
          return store[args['key']];
        case 'write':
          store[args['key'] as String] = args['value'] as String;
          return null;
        case 'delete':
          store.remove(args['key']);
          return null;
        case 'deleteAll':
          store.clear();
          return null;
        case 'readAll':
          return Map<String, String>.of(store);
        case 'containsKey':
          return store.containsKey(args['key']);
        default:
          return null;
      }
    });
  });

  tearDown(() {
    NotificationService.osNotifier = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  AppNotification msg(String id, String body) => AppNotification(
        id: id,
        accountId: 'wa-1',
        accountName: 'واتساپ وب',
        body: body,
        createdAt: DateTime.now(),
      );

  test('add from empty storage does not crash and notifies OS', () async {
    final notified = <String>[];
    NotificationService.osNotifier = (n) async => notified.add(n.id);

    await NotificationService().add(msg('n1', 'پیام جدید'));
    expect(notified, ['n1']);
    final items = await NotificationService().list();
    expect(items.map((e) => e.id), ['n1']);

    // Second message on top of the first also works.
    await NotificationService().add(msg('n2', 'پیام دوم'));
    expect(notified, ['n1', 'n2']);
    expect((await NotificationService().list()).map((e) => e.id),
        ['n2', 'n1']);
  });

  test('add survives corrupt stored blob', () async {
    store['turkbot_notifications'] = 'not-json{{{';
    await NotificationService().add(msg('n3', 'بعد از خرابی'));
    expect((await NotificationService().list()).map((e) => e.id), ['n3']);
  });

  test('mark-read tombstone: same message never re-notifies',
      () async {
    final notified = <String>[];
    final cancelled = <String>[];
    NotificationService.osNotifier = (n) async => notified.add(n.id);
    NotificationService.osCanceller = (id) async => cancelled.add(id);
    addTearDown(() => NotificationService.osCanceller = null);

    await NotificationService().add(msg('n1', 'سلام عارفم'));
    expect(notified, ['n1']);
    // «خوانده شد» action: delete + OS dismiss.
    await NotificationService().delete('n1');
    expect(cancelled, ['n1']);
    expect(await NotificationService().list(), isEmpty);
    expect(await NotificationService().unreadCount(), 0);

    // Background sync re-detects the same unread web message:
    // it must NOT come back (15:04 video — button looked dead).
    await NotificationService().add(msg('n2', 'سلام عارفم'));
    expect(notified, ['n1']);
    expect(await NotificationService().list(), isEmpty);

    // A genuinely new message still notifies.
    await NotificationService().add(msg('n3', 'پیام تازه'));
    expect(notified, ['n1', 'n3']);
  });
}
