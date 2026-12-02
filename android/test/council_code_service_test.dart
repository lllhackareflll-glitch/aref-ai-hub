import 'package:aref_ai_hub/council/council_code_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('council code format (CB-XXXX-XXXX-XXXX, pure helpers)', () {
    test('normalise/format round-trip the CB shape', () {
      expect(CouncilCodeService.normalise('cb-aaaa-jfu2-735d'),
          'AAAAJFU2735D');
      expect(CouncilCodeService.normalise('cb aaaa jfu2 735d'),
          'AAAAJFU2735D');
      expect(CouncilCodeService.normalise('AAAAJFU2735D'),
          'AAAAJFU2735D');
      expect(CouncilCodeService.format('AAAAJFU2735D'),
          'CB-AAAA-JFU2-735D');
      expect(CouncilCodeService.format('short'), 'short');
    });

    test('a licence key is not a council code (different prefix)', () {
      // normalise strips only the CB prefix; a TB- key keeps its
      // 'TB' and fails the length check in validate().
      expect(CouncilCodeService.normalise('TB-AAAA-JFU2-735D'),
          'TBAAAAJFU2735D');
    });
  });

  group('council code plans (monthly, code = daily limit)', () {
    test('every plan lasts 30 days', () {
      expect(CouncilCodeService.planDurations,
          {'1': 30, '3': 30, '5': 30, '10': 30});
      expect(CouncilCodeService.planOrder, ['1', '3', '5', '10']);
    });

    test('sessionsPerDay follows the plan digit', () {
      expect(CouncilCodeService.sessionsPerDay('1'), 1);
      expect(CouncilCodeService.sessionsPerDay('3'), 3);
      expect(CouncilCodeService.sessionsPerDay('5'), 5);
      expect(CouncilCodeService.sessionsPerDay('10'), 10);
      expect(CouncilCodeService.sessionsPerDay('2'), 0);
    });

    test('plan display names come from the plans table', () {
      expect(CouncilCodeService.planDisplayName('1'), '۱ جلسه در روز');
      expect(CouncilCodeService.planDisplayName('10'), '۱۰ جلسه در روز');
      expect(CouncilCodeService.planDisplayName('9'), 'نامشخص');
    });
  });

  group('council code validation rejects malformed codes', () {
    // NOTE: these cases all fail on format BEFORE the device id is
    // read, so no platform channel is touched. A positive check
    // (a real CB- code activating) needs a bot-issued code for the
    // device's real id — that path is verified by the Python
    // cross-check (bot_license_generator self-test) and by the
    // on-device acceptance test, not here; the plain secret must
    // never appear in a test file.
    test('wrong length is rejected', () async {
      final service = CouncilCodeService();
      final r1 = await service.validate('CB-AAAA');
      expect(r1.valid, isFalse);
      expect(r1.error, contains('CB-XXXX-XXXX-XXXX'));
      final r2 = await service.validate('');
      expect(r2.valid, isFalse);
    });

    test('a non-base32 payload character is rejected', () async {
      final service = CouncilCodeService();
      // '!' is not in the base32 alphabet.
      final r = await service.validate('CB-AAAA-AAAA-AAA!');
      expect(r.valid, isFalse);
      expect(r.error, contains('CB-XXXX-XXXX-XXXX'));
    });

    test('a non-hex checksum character is rejected', () async {
      final service = CouncilCodeService();
      // 'Z' is not a hex digit.
      final r = await service.validate('CB-AAAA-AAAA-AAAZ');
      expect(r.valid, isFalse);
      expect(r.error, contains('CB-XXXX-XXXX-XXXX'));
    });
  });
}
