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

  // فعالیت‌ها rows: ListTile inside a decorated Container
  // (glass card) with a transparent Material between them.
  testWidgets('activity ListTile in decorated container renders',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(children: [
            for (var i = 0; i < 10; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                    leading: const Icon(Icons.history),
                    title: Text('فعالیت $i'),
                    subtitle: const Text('همین حالا'),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
    expect(find.text('فعالیت 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
