import 'package:aref_ai_hub/widgets/terms_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // flutter_secure_storage channel: nothing stored yet, so the
    // terms screen must show; writes succeed.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async {
        if (call.method == 'read') return null;
        return null;
      },
    );
  });

  test('terms are versioned and mention acceptance', () {
    expect(TermsGate.termsVersion, '1.1.54');
    expect(TermsGate.storageKey, contains('1.1.54'));
    expect(TermsGate.termsText, contains('قوانین استفاده از TurkBot'));
  });

  testWidgets('continue stays disabled until قبول قوانین is ticked',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: TermsGate(child: Text('داخل برنامه')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('قبول قوانین'), findsOneWidget);
    expect(find.text('داخل برنامه'), findsNothing);

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'ادامه'),
    );
    expect(button.onPressed, isNull);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    final enabled = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'ادامه'),
    );
    expect(enabled.onPressed, isNotNull);

    await tester.tap(find.widgetWithText(FilledButton, 'ادامه'));
    await tester.pumpAndSettle();
    expect(find.text('داخل برنامه'), findsOneWidget);
  });
}
