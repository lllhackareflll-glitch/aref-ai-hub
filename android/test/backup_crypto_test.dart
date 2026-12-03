import 'dart:convert';

import 'package:aref_ai_hub/services/backup_crypto.dart';
import 'package:aref_ai_hub/services/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Needs `cryptography_plus: ^2.7.0` in pubspec.yaml (see
/// lib/services/backup_crypto.dart). Run with `flutter test`.
void main() {
  group('BackupCrypto', () {
    test('encrypt then decrypt round-trips the exact bytes', () async {
      final plain = utf8.encode('{"keys":{"turkbot_notes":"hello"}}');
      final blob = await BackupCrypto.encryptToBase64('correct horse battery staple', plain);
      final clear = await BackupCrypto.decryptFromBase64(
          'correct horse battery staple', blob);
      expect(utf8.decode(clear), utf8.decode(plain));
    });

    test('wrong password fails decryption, never returns garbage',
        () async {
      final blob = await BackupCrypto.encryptToBase64(
          'correct horse battery staple', utf8.encode('secret-data'));
      expect(
        () => BackupCrypto.decryptFromBase64('wrong password!!', blob),
        throwsA(isA<BackupCryptoException>()),
      );
    });

    test('envelope carries salt + parameters, never the plaintext',
        () async {
      final blob = await BackupCrypto.encryptToBase64(
          'correct horse battery staple', utf8.encode('my-secret-note'));
      final envelope = jsonDecode(utf8.decode(base64Decode(blob)))
          as Map<String, dynamic>;
      expect(envelope['format'], BackupCrypto.envelopeFormat);
      expect(envelope['kdf'], 'PBKDF2-HMAC-SHA256');
      expect(envelope['iterations'], BackupCrypto.kdfIterations);
      expect((envelope['salt_b64'] as String).isNotEmpty, isTrue);
      expect(blob.contains('my-secret-note'), isFalse);
    });

    test('two backups of the same data differ (fresh salt)', () async {
      final plain = utf8.encode('same-data');
      final a = await BackupCrypto.encryptToBase64('password123', plain);
      final b = await BackupCrypto.encryptToBase64('password123', plain);
      expect(a, isNot(b));
    });

    test('tampered blob fails decryption', () async {
      final blob = await BackupCrypto.encryptToBase64(
          'password123', utf8.encode('data'));
      final envelope = jsonDecode(utf8.decode(base64Decode(blob)))
          as Map<String, dynamic>;
      final box = base64Decode(envelope['box_b64'] as String);
      box[box.length - 1] ^= 0x01; // flip one ciphertext bit
      envelope['box_b64'] = base64Encode(box);
      final tampered = base64Encode(utf8.encode(jsonEncode(envelope)));
      expect(
        () => BackupCrypto.decryptFromBase64('password123', tampered),
        throwsA(isA<BackupCryptoException>()),
      );
    });
  });

  group('BackupService.selectFiles', () {
    test('fits files in budget, skips the rest in order', () {
      const mb = 1024 * 1024;
      final candidates = [
        const BackupFileCandidate(name: 'a.jpg', sizeBytes: 1 * mb),
        const BackupFileCandidate(name: 'b.jpg', sizeBytes: 9 * mb),
        const BackupFileCandidate(name: 'c.jpg', sizeBytes: 1 * mb),
      ];
      final sel = BackupService.selectFiles(candidates, 2 * mb);
      expect(sel.included.map((c) => c.name), ['a.jpg', 'c.jpg']);
      expect(sel.skipped.map((c) => c.name), ['b.jpg']);
    });

    test('a file over the 2 MB single-file cap is skipped', () {
      const mb = 1024 * 1024;
      final sel = BackupService.selectFiles(
        [const BackupFileCandidate(name: 'big.jpg', sizeBytes: 3 * mb)],
        10 * mb,
      );
      expect(sel.included, isEmpty);
      expect(sel.skipped.map((c) => c.name), ['big.jpg']);
    });
  });

  group('BackupService.countListEntries', () {
    test('counts list and map entries, 0 for corrupt input', () {
      expect(BackupService.countListEntries('[{"id":1},{"id":2}]'), 2);
      expect(BackupService.countListEntries('{"a":[],"b":[]}'), 2);
      expect(BackupService.countListEntries(null), 0);
      expect(BackupService.countListEntries('not json'), 0);
    });

    test('backup key list covers the core stores', () {
      for (final key in [
        'aref_ai_hub_accounts',
        'turkbot_notes',
        'turkbot_conferences',
        'turkbot_departments',
        'turkbot_settings_blob',
        'turkbot_license_key',
        'turkbot_council_code',
        'turkbot_council_sessions',
        'turkbot_council_agents',
        'turkbot_vault',
        'turkbot_threads',
      ]) {
        expect(BackupService.backupKeys, contains(key));
      }
      // No derived recovery copies and no session token in the list.
      expect(
        BackupService.backupKeys.any((k) => k.endsWith('.bak') || k.endsWith('.tmp')),
        isFalse,
      );
      expect(BackupService.backupKeys,
          isNot(contains('turkbot_backup_account_token')));
      expect(BackupService.backupKeys,
          isNot(contains('turkbot_trial_start')));
    });
  });
}
