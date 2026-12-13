import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:aref_ai_hub/services/workspace_capture_service.dart';

void main() {
  group('browser error page guard (1.1.64)', () {
    test('Rubika error text from Aref PC is an error page', () {
      expect(
        isBrowserErrorText(
            'Try: Checking the connection Checking the proxy and the firewall'),
        isTrue,
      );
    });
    test('ERR_ codes and offline copy match', () {
      expect(isBrowserErrorText('ERR_TIMED_OUT'), isTrue);
      expect(isBrowserErrorText("This site can't be reached"), isTrue);
      expect(isBrowserErrorText('No internet'), isTrue);
    });
    test('normal message text does not match', () {
      expect(isBrowserErrorText('سلام، فردا ساعت ۹ جلسه داریم'), isFalse);
      expect(isBrowserErrorText(''), isFalse);
    });
    test('evaluateUnread never notifies on error page', () {
      const prev = UnreadProbe(titleCount: 0);
      const cur = UnreadProbe(
          titleCount: 3, unreadSignature: 'x', errorPage: true);
      expect(evaluateUnread(prev, cur).notify, isFalse);
      expect(evaluateCatchUp(null, cur).notify, isFalse);
    });
    test('probe JSON errorPage flag parsed', () {
      final p = UnreadProbe.fromJson(
          {'title': 'ERR_TIMED_OUT', 'badges': 0, 'sig': ''});
      expect(p.errorPage, isTrue);
    });
  });

  group('messenger-only background capture (1.1.64)', () {
    test('messengers allowed, AI/tool sections blocked', () {
      for (final slug in ['whatsapp','telegram','rubika','instagram','gmail','outlook','slack']) {
        expect(WorkspaceCaptureService.isMessengerProvider(slug), isTrue, reason: slug);
      }
      for (final slug in ['flow','grok','chatgpt','claude','gemini','generic',null]) {
        expect(WorkspaceCaptureService.isMessengerProvider(slug), isFalse, reason: '$slug');
      }
    });
  });
}
