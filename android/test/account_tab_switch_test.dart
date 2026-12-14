import 'package:aref_ai_hub/screens/account_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  testWidgets('register tab switches to signup (confirm field + ساخت حساب)',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AccountScreen(gateMode: true)),
    );
    await tester.pumpAndSettle();

    // Login mode first: no confirm-password field.
    expect(find.text('تکرار رمز'), findsNothing);

    await tester.tap(find.text('ثبت‌نام'));
    await tester.pumpAndSettle();

    expect(find.text('تکرار رمز'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'ساخت حساب'), findsOneWidget);

    // And back to login.
    await tester.tap(find.text('ورود').first);
    await tester.pumpAndSettle();
    expect(find.text('تکرار رمز'), findsNothing);
  });
}
