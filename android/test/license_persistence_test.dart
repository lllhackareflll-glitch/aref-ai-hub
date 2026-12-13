import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/license_service.dart';

void main() {
  group('paid activation survives update/reinstall same device', () {
    test('binding variants cover as-typed braced lowercase GUID', () {
      // Bot hashed email|{guid-lowercase} as buyer typed it;
      // app device id is bare uppercase. Lookup must still hit.
      final botBinding = sha256
          .convert(utf8.encode(
              'gesmat@gmail.com|{3234b8b9-9f54-459c-b67b-c860fca28740}'))
          .toString();
      final bindings = LicenseService.activationBindings(
          'Gesmat@gmail.com', '3234B8B9-9F54-459C-B67B-C860FCA28740');
      expect(bindings, contains(botBinding));
    });
    test('entitlement valid until expiry, never drops early', () {
      final data = {
        'active': true,
        'plan': 1,
        'expires_at': '2027-01-12T00:00:00Z',
      };
      expect(
          LicenseService.entitlementValid(
              data, DateTime.utc(2026, 12, 13)),
          isTrue);
      expect(
          LicenseService.entitlementValid(
              data, DateTime.utc(2027, 2, 1)),
          isFalse);
      expect(
          LicenseService.entitlementValid(
              {'active': true, 'plan': 9}, DateTime.utc(2030)),
          isTrue);
      expect(
          LicenseService.entitlementValid(
              {'active': false, 'plan': 9}, DateTime.utc(2026)),
          isFalse);
    });
    test('banner label shows فعاله with days and minutes', () {
      final lic = LicenseResult(
          valid: true,
          plan: '1',
          expiry: DateTime.utc(2026, 12, 15, 12, 30));
      expect(
          LicenseService.remainingLabel(lic, DateTime.utc(2026, 12, 13, 12)),
          'فعاله — 2 روز و 30 دقیقه مانده');
      expect(
          LicenseService.remainingLabel(
              const LicenseResult(valid: true, plan: '9'),
              DateTime.utc(2026)),
          'فعاله — دائمی');
    });
  });
}
