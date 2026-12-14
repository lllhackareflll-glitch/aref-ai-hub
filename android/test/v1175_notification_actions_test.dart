import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:flutter_test/flutter_test.dart';

UnreadProbe probe({
  int count = 1,
  String unreadText = '',
  String unreadName = 'نگهبان ربات',
  String sig = 'نگهبان ربات|preview|1|chat1',
}) =>
    UnreadProbe(
      title: '',
      titleCount: count,
      badgeCount: count,
      unreadSignature: sig,
      unreadText: unreadText,
      unreadName: unreadName,
    );

void main() {
  test('rapid sequence: every alternate message notifies', () {
    var prev = probe(unreadText: 'پیام ۱');
    var notified = 0;
    for (var i = 2; i <= 11; i++) {
      // Badge count stays 1 (row already unread): preview
      // change must still notify each time, none skipped.
      final cur = probe(unreadText: 'پیام $i');
      if (evaluateUnread(prev, cur).notify) notified++;
      prev = cur;
    }
    expect(notified, 10);
  });

  test('re-entry catch-up: read/own silent, unread notifies', () {
    final read = probe(count: 0, unreadText: 'خوانده شده');
    expect(evaluateCatchUp('old', read).notify, isFalse);
    final unread = probe(count: 2, unreadText: 'جدید');
    expect(evaluateCatchUp('old', unread).notify, isTrue);
    expect(
        evaluateCatchUp(unread.combinedSignature, unread).notify,
        isFalse);
  });

  test('own preview flip does not notify', () {
    final prev = probe(unreadText: 'سلام');
    final cur = UnreadProbe(
      title: '',
      titleCount: 1,
      badgeCount: 1,
      unreadSignature: 'نگهبان ربات|preview|1|chat1',
      unreadText: 'جواب خودم',
      unreadName: 'نگهبان ربات',
      lastOwnText: 'جواب خودم',
    );
    expect(evaluateUnread(prev, cur).notify, isFalse);
  });
}
