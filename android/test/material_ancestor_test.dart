import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// 1.1.65 regression: InkWell on a gradient Container with no
// Scaffold/Material ancestor threw "Null check operator used
// on a null value" in InkState._build (Aref video 17:10).
// The app builder now wraps everything in a transparent
// Material; this test pins that shape.
void main() {
  testWidgets('InkWell without Scaffold works under transparent Material',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => Material(
          type: MaterialType.transparency,
          child: child ?? const SizedBox.shrink(),
        ),
        home: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(colors: [Colors.black, Colors.purple]),
          ),
          child: InkWell(onTap: () {}, child: const Text('بخش')),
        ),
      ),
    );
    expect(find.text('بخش'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
