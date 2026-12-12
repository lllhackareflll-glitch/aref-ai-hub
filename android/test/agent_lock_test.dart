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
  });
}
