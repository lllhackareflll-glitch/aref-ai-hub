import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/web_notification_bridge.dart';

void main() {
  group('WebNotificationBridge.js (1.1.64)', () {
    final js = WebNotificationBridge.js;
    test('reports notification permission granted', () {
      expect(js, contains("TurkBotNotification.permission = 'granted'"));
      expect(js, contains("Promise.resolve('granted')"));
    });
    test('replaces window.Notification and forwards to channel', () {
      expect(js, contains("Object.defineProperty(window, 'Notification'"));
      expect(js, contains('window.TurkBotNotify.postMessage'));
    });
    test('permissions.query reports notifications granted', () {
      expect(js, contains("desc.name === 'notifications'"));
      expect(js, contains("state: 'granted'"));
    });
    test('idempotent guard present', () {
      expect(js, contains('__turkbotNotifyBridge'));
    });
  });
}
