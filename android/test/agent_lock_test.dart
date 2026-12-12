import 'package:aref_ai_hub/services/agent_lock_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('agent PIN lock', () {
    test('only exactly 4 digits are valid', () {
      expect(AgentLockService.isValidPin('1234'), isTrue);
      expect(AgentLockService.isValidPin('123'), isFalse);
      expect(AgentLockService.isValidPin('12345'), isFalse);
      expect(AgentLockService.isValidPin('12a4'), isFalse);
      expect(AgentLockService.isValidPin(''), isFalse);
    });
    test('hash is deterministic per salt and differs by PIN/salt', () {
      expect(AgentLockService.hashPin('1234', 's1'),
          AgentLockService.hashPin('1234', 's1'));
      expect(AgentLockService.hashPin('1234', 's1'),
          isNot(AgentLockService.hashPin('9999', 's1')));
      expect(AgentLockService.hashPin('1234', 's1'),
          isNot(AgentLockService.hashPin('1234', 's2')));
    });
    test('recovery answer normalization is forgiving', () {
      expect(AgentLockService.normalizeAnswer('  Tehran  City '),
          'tehran city');
      // Arabic yeh/kaf fold to Persian forms.
      expect(AgentLockService.normalizeAnswer('\u064a\u0643'),
          '\u06cc\u06a9');
      expect(AgentLockService.normalizeAnswer('a\u200cb'), 'ab');
    });
    test('answer hash matches only the same normalized answer',
        () {
      final h = AgentLockService.hashSecret(
          AgentLockService.normalizeAnswer('Tehran'), 'salt1');
      expect(
          AgentLockService.hashSecret(
              AgentLockService.normalizeAnswer(' tehran '),
              'salt1'),
          h);
      expect(
          AgentLockService.hashSecret(
              AgentLockService.normalizeAnswer('Shiraz'),
              'salt1'),
          isNot(h));
    });
    test('lock ids: app and sections are distinct', () {
      expect(AgentLockService.appLockId, '__app__');
      expect(AgentLockService.sectionId('notes'),
          'section:notes');
      expect(AgentLockService.sectionId('notes'),
          isNot(AgentLockService.sectionId('apps')));
    });
  });
}
