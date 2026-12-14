import 'dart:convert';

import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real-path detection decisions (1.1.57): the same
/// evaluateUnread() the background host and the WhatsApp
/// foreground watcher call on every poll, driven with probe
/// sequences shaped like real WhatsApp Web states.
void main() {
  UnreadProbe probe({
    String title = 'WhatsApp',
    int badges = 0,
    String sig = '',
    bool conflict = false,
    bool loggedOut = false,
    String lastIn = '',
    String header = '',
    bool proven = true,
    String inSender = '',
    String inText = '',
    String unreadName = '',
    String unreadText = '',
  }) =>
      UnreadProbe.fromJson({
        'title': title,
        'badges': badges,
        'sig': sig,
        'conflict': conflict,
        'loggedOut': loggedOut,
        'lastIn': lastIn,
        'header': header,
        'inProven': proven && lastIn.isNotEmpty,
        'inSender': inSender,
        'inText': inText,
        'unreadName': unreadName,
        'unreadText': unreadText,
      });

  test('first probe is baseline only, never notifies', () {
    final d = evaluateUnread(null, probe(title: '(3) WhatsApp', badges: 3));
    expect(d.notify, isFalse);
  });

  test('new message: title count 0 -> 1 notifies', () {
    final d = evaluateUnread(
      probe(),
      probe(title: '(1) WhatsApp', badges: 1, sig: 'Aref تست 07:19'),
    );
    expect(d.notify, isTrue);
    expect(d.delta, 1);
  });

  test('new message: DOM badge only (title unchanged) notifies', () {
    final d = evaluateUnread(
      probe(),
      probe(badges: 1, sig: 'Aref تست 07:19'),
    );
    expect(d.notify, isTrue);
  });

  test('second message while first still unread notifies again', () {
    final d = evaluateUnread(
      probe(title: '(1) WhatsApp', badges: 1, sig: 'Aref یک 07:19'),
      probe(title: '(2) WhatsApp', badges: 2, sig: 'Aref دو 07:20'),
    );
    expect(d.notify, isTrue);
    expect(d.delta, 1);
  });

  test('same count, different unread row (read one, got another)', () {
    final d = evaluateUnread(
      probe(title: '(1) WhatsApp', badges: 1, sig: 'Ali سلام 07:10'),
      probe(title: '(1) WhatsApp', badges: 1, sig: 'Aref تست 07:19'),
    );
    expect(d.notify, isTrue);
    expect(d.reason, 'unread-signature-change');
  });

  test('no change does not notify', () {
    final p = probe(title: '(1) WhatsApp', badges: 1, sig: 'Aref تست 07:19');
    expect(evaluateUnread(p, p).notify, isFalse);
    expect(evaluateUnread(probe(), probe()).notify, isFalse);
  });

  test('conflict / logged-out screens never notify as message', () {
    expect(
        evaluateUnread(probe(), probe(conflict: true)).notify, isFalse);
    expect(
        evaluateUnread(probe(), probe(loggedOut: true)).notify, isFalse);
  });

  test('probe JS parses platform-quoted JSON', () {
    final raw = jsonEncode(jsonEncode({
      'title': '(2) WhatsApp',
      'badges': 2,
      'sig': 'x',
      'conflict': false,
      'loggedOut': false,
    }));
    final p = UnreadProbe.tryParseRaw(raw);
    expect(p, isNotNull);
    expect(p!.count, 2);
  });

  // 1.1.63 catch-up: message arrived while TurkBot was closed
  // / before first baseline probe must notify exactly once.
  test('catch-up notifies for unread never notified before', () {
    final d = evaluateCatchUp(
        null, probe(title: '(1) WhatsApp', badges: 1, sig: 'Aref تست 13:40'));
    expect(d.notify, isTrue);
    expect(d.reason, 'catch-up-unread');
  });

  test('catch-up silent when signature already notified', () {
    final d = evaluateCatchUp('Aref تست 13:40',
        probe(title: '(1) WhatsApp', badges: 1, sig: 'Aref تست 13:40'));
    expect(d.notify, isFalse);
  });

  test('catch-up notifies again for a newer unread signature', () {
    final d = evaluateCatchUp('Aref تست 13:40',
        probe(title: '(1) WhatsApp', badges: 1, sig: 'Aref تست دوم 13:45'));
    expect(d.notify, isTrue);
  });

  test('catch-up never notifies logged-out / conflict / zero', () {
    expect(evaluateCatchUp(null, probe(loggedOut: true)).notify, isFalse);
    expect(evaluateCatchUp(null, probe(conflict: true)).notify, isFalse);
    expect(evaluateCatchUp(null, probe()).notify, isFalse);
  });

  test('probe carries href/visibility diagnostics', () {
    final p = UnreadProbe.fromJson({
      'title': 'WhatsApp',
      'badges': 0,
      'sig': '',
      'conflict': false,
      'loggedOut': true,
      'href': 'https://web.whatsapp.com/',
      'vis': 'hidden',
    });
    expect(p.loggedOut, isTrue);
    expect(p.href, contains('web.whatsapp.com'));
    expect(p.visibility, 'hidden');
  });

  // 1.1.65 open-chat instant-read: unread stays 0, new bubble
  // in the SAME open chat must notify with the real content.
  test('new incoming bubble in open chat notifies despite 0 unread', () {
    final d = evaluateUnread(
      probe(lastIn: '[16:40, 13/12/2026] نگهبان: سلام', header: 'نگهبان'),
      probe(
          lastIn: '[16:51, 13/12/2026] نگهبان: تست اعلان ساعت ۱۶:۵۱',
          header: 'نگهبان'),
    );
    expect(d.notify, isTrue);
    expect(d.reason, 'incoming-bubble-change');
  });

  test('switching chats does not notify', () {
    final d = evaluateUnread(
      probe(lastIn: '[16:40] نگهبان: سلام', header: 'نگهبان'),
      probe(lastIn: '[15:00] علی: چطوری', header: 'علی'),
    );
    expect(d.notify, isFalse);
  });

  // 1.1.66: prev probe already saw this chat open (header known)
  // with no incoming bubble; the first bubble appearing IS a
  // new message. Baseline is prev==null / fresh-install
  // catch-up, tested above.
  test('first bubble in already-open chat notifies', () {
    final d = evaluateUnread(
      probe(header: 'نگهبان'),
      probe(lastIn: '[16:51] نگهبان: تست', header: 'نگهبان'),
    );
    expect(d.notify, isTrue);
  });

  test('catch-up: already-read (unread 0) never re-notifies (1.1.75)', () {
    final before = probe(lastIn: '[16:40] نگهبان: سلام', header: 'نگهبان');
    final after =
        probe(lastIn: '[16:51] نگهبان: تست', header: 'نگهبان');
    expect(evaluateCatchUp(before.combinedSignature, after).notify, isFalse);
    expect(evaluateCatchUp(after.combinedSignature, after).notify, isFalse);
    // Fresh install (no persisted baseline): never notify old bubble.
    expect(evaluateCatchUp(null, after).notify, isFalse);
    expect(evaluateCatchUp('', after).notify, isFalse);
  });

  test('probe JS extracts incoming bubble + header', () {
    expect(unreadProbeJs, contains('message-in'));
    expect(unreadProbeJs, contains('data-pre-plain-text'));
    expect(unreadProbeJs, contains('icon-unread-count'));
  });

  test('probe JS has broad logged-out detection', () {
    expect(unreadProbeJs, contains('log in to whatsapp web'));
    expect(unreadProbeJs, contains('link with phone number'));
    expect(unreadProbeJs, contains('visibilityState'));
  });

  // 1.1.66 realistic WhatsApp Web fixture (18:14 live failure):
  // header selector missed, previous bubble empty, badge-icon
  // count with no row signature.
  group('1.1.66 realistic DOM states', () {
    test('bubble change notifies when header selector missed', () {
      final d = evaluateUnread(
        probe(lastIn: '[18:04, 13/12/2026] نگهبان VPN5G: |سلام'),
        probe(lastIn: '[18:14, 13/12/2026] نگهبان VPN5G: |تست اعلان'),
      );
      expect(d.notify, isTrue);
      expect(d.reason, 'incoming-bubble-change');
    });
    test('first incoming bubble in same open chat notifies', () {
      final d = evaluateUnread(
        probe(header: 'نگهبان VPN5G'),
        probe(
            header: 'نگهبان VPN5G',
            lastIn: '[18:14, 13/12/2026] نگهبان VPN5G: |تست'),
      );
      expect(d.notify, isTrue);
    });
    test('chat switch (header+sender change) does not notify', () {
      final d = evaluateUnread(
        probe(
            header: 'Ali',
            lastIn: '[18:04, 13/12/2026] Ali: |سلام'),
        probe(
            header: 'Sara',
            lastIn: '[18:14, 13/12/2026] Sara: |سلام'),
      );
      expect(d.notify, isFalse);
    });
    test('count increase with empty sig/bubble still notifies', () {
      final d = evaluateUnread(
        probe(),
        probe(title: '(1) WhatsApp', badges: 1),
      );
      expect(d.notify, isTrue);
    });
  });

  test('audit: gmail title count parsed, random parens ignored', () {
    final gmail = UnreadProbe.fromJson(
        {'title': 'Inbox (3) - user@gmail.com'});
    expect(gmail.titleCount, 3);
    final wa = UnreadProbe.fromJson({'title': '(2) WhatsApp'});
    expect(wa.titleCount, 2);
    final rnd = UnreadProbe.fromJson({'title': 'Chat (2026) notes'});
    expect(rnd.titleCount, 0);
  });

  // 1.1.69 sent-echo hard fix (Aref 23:45-23:47 live:
  // own sent «منتظرم» notified). Outgoing-only fixture =
  // zero notifications on every path.
  group('1.1.69 incoming-only hard', () {
    test('outgoing-only bubble (unproven) never notifies', () {
      final d = evaluateUnread(
        probe(header: 'طاها'),
        probe(header: 'طاها', lastIn: '|منتظرم', proven: false),
      );
      expect(d.notify, isFalse);
    });
    test('outgoing-only catch-up never notifies', () {
      final before = probe(header: 'طاها');
      final after =
          probe(header: 'طاها', lastIn: '|منتظرم', proven: false);
      expect(
          evaluateCatchUp(before.combinedSignature, after).notify, isFalse);
    });
    test('proven incoming bubble notifies exactly once', () {
      final before = probe(
          header: 'طاها',
          lastIn: '[23:40] طاها: |سلام',
          inSender: 'طاها',
          inText: 'سلام');
      final after = probe(
          header: 'طاها',
          lastIn: '[23:46] طاها: |منتظرم',
          inSender: 'طاها',
          inText: 'منتظرم');
      expect(evaluateUnread(before, after).notify, isTrue);
      expect(evaluateUnread(after, after).notify, isFalse);
    });
    test('probe JS: proven markers, no copyable fallback', () {
      expect(unreadProbeJs, contains("indexOf('true_')"));
      expect(unreadProbeJs, contains("indexOf('false_')"));
      expect(unreadProbeJs, contains('tail-out'));
      expect(unreadProbeJs, contains('tail-in'));
      expect(unreadProbeJs, isNot(contains('data-pre-plain-text]\');\n        var keep')));
    });
    test('clean notification: sender title, text body only', () {
      final c = cleanMessageNotification(probe(
          header: 'طاها',
          lastIn: '[23:46] طاها: |منتظرم',
          inSender: 'طاها',
          inText: 'منتظرم'));
      expect(c, isNotNull);
      expect(c!.title, 'طاها');
      expect(c.body, 'منتظرم');
      expect(c.body, isNot(contains('خوانده‌نشده')));
      expect(c.title, isNot(contains('ربات روبیکا')));
    });
    test('clean notification: unread row name + preview', () {
      final c = cleanMessageNotification(probe(
          badges: 1,
          sig: 'طاها منتظرم 23:46 1',
          unreadName: 'طاها',
          unreadText: 'منتظرم'));
      expect(c!.title, 'طاها');
      expect(c.body, 'منتظرم');
    });
    test('clean notification: unproven/no text = null (send nothing)', () {
      expect(
          cleanMessageNotification(
              probe(header: 'طاها', lastIn: '|منتظرم', proven: false)),
          isNull);
      expect(cleanMessageNotification(probe(badges: 1)), isNull);
      expect(cleanMessageNotification(probe()), isNull);
    });
  });
}
