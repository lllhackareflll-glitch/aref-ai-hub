import 'package:aref_ai_hub/services/os_notification_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:permission_handler/permission_handler.dart';

/// REAL-EVIDENCE gate for Android shade notifications.
/// Run on an emulator/device only (see
/// docs/android-notification-evidence.md): the CI step grants
/// POST_NOTIFICATIONS via adb first, this test posts the real
/// test notification through the app path, and the CI step then
/// verifies from the OS side with
/// `adb shell dumpsys notification --noredact` that a TurkBot
/// notification is in the shade on the turkbot_events channel
/// with a sound. No emulator run = Android shade/sound is
/// UNPROVEN, never claim otherwise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('android shade notification evidence', (tester) async {
    final status = await Permission.notification.status;
    // ignore: avoid_print
    print('POST_NOTIFICATIONS status: $status');
    expect(status.isGranted, isTrue,
        reason: 'grant POST_NOTIFICATIONS via adb before this test');

    await OsNotificationService.init(onAction: (_) {});
    final sent = await OsNotificationService.showTestNotification();
    expect(sent, isTrue);
    // Give the OS time to post it to the shade; the workflow
    // dumpsys step right after this test is the actual proof.
    await Future<void>.delayed(const Duration(seconds: 3));
    // ignore: avoid_print
    print('TB_ANDROID_NOTIF_POSTED');
  });
}
