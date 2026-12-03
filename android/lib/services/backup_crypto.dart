import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';

/// Client-side encryption for the cloud backup (Item 2, C2).
///
/// The server NEVER sees plaintext: the whole backup JSON is
/// encrypted here, on the device, before upload, and decrypted
/// here after download. The server stores only the opaque envelope.
///
/// Scheme (documented, fixed — changing any parameter breaks
/// restores of backups made with older versions; bump
/// [envelopeFormat] instead):
///
/// - Key derivation: PBKDF2-HMAC-SHA256, 210,000 iterations,
///   256-bit key, fresh random 16-byte salt per backup. The key
///   is derived from the user's ACCOUNT password — the same
///   password they sign in with — so there is only one password
///   to remember. The password and the derived key are never
///   stored, never sent to the server, and never written to a log.
/// - Cipher: AES-256-GCM, fresh random 12-byte nonce per backup.
///   GCM authentication means a wrong password (or a tampered
///   blob) fails decryption instead of producing garbage.
/// - Envelope (JSON, then base64): `{format, kdf, iterations,
///   salt_b64, box_b64}` where `box_b64` is the SecretBox
///   concatenation (nonce + ciphertext + MAC). The salt is stored
///   WITH the blob — it is not a secret — so the same password
///   can re-derive the key on any device.
///
/// Needs `cryptography_plus: ^3.0.0` in pubspec.yaml (the
/// maintained fork of `cryptography`, same API). The plain
/// `cryptography: ^2.9.0` package is a drop-in alternative with
/// the import `package:cryptography/cryptography.dart`.
class BackupCryptoException implements Exception {
  final String persianMessage;
  const BackupCryptoException(this.persianMessage);
  @override
  String toString() => persianMessage;
}

class BackupCrypto {
  /// Envelope version. Bump only when the scheme above changes.
  static const int envelopeFormat = 1;

  /// PBKDF2 iteration count (OWASP 2023 guidance for SHA-256).
  static const int kdfIterations = 210000;

  static const int _saltBytes = 16;

  static final _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: kdfIterations,
    bits: 256,
  );
  static final _cipher = AesGcm.with256bits();

  static List<int> _randomBytes(int length) {
    final r = Random.secure();
    return List<int>.generate(length, (_) => r.nextInt(256));
  }

  static Future<SecretKey> _deriveKey(
      String password, List<int> salt) async {
    return _pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
  }

  /// Encrypts [plaintext] with a key derived from [password] and
  /// returns the base64 envelope — the exact string uploaded as
  /// `blob_b64` to `POST /backup`.
  static Future<String> encryptToBase64(
      String password, List<int> plaintext) async {
    final salt = _randomBytes(_saltBytes);
    final key = await _deriveKey(password, salt);
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: key,
    );
    final envelope = <String, dynamic>{
      'format': envelopeFormat,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': kdfIterations,
      'salt_b64': base64Encode(salt),
      'box_b64': base64Encode(box.concatenation()),
    };
    return base64Encode(utf8.encode(jsonEncode(envelope)));
  }

  /// Decrypts a base64 envelope produced by [encryptToBase64].
  /// Throws [BackupCryptoException] when the password is wrong,
  /// the blob is tampered with, or the envelope is unreadable —
  /// never returns garbage plaintext.
  static Future<Uint8List> decryptFromBase64(
      String password, String blobB64) async {
    Map<String, dynamic> envelope;
    try {
      final raw = utf8.decode(base64Decode(blobB64));
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('envelope is not an object');
      }
      envelope = decoded;
    } catch (_) {
      throw const BackupCryptoException(
          'پشتیبان خوانا نیست — فایل/داده خراب است.');
    }
    if (envelope['format'] != envelopeFormat) {
      throw const BackupCryptoException(
          'نسخه پشتیبان پشتیبانی نمی‌شود — برنامه را به‌روز کنید.');
    }
    try {
      final salt = base64Decode(envelope['salt_b64'] as String);
      final boxBytes = base64Decode(envelope['box_b64'] as String);
      final key = await _deriveKey(password, salt);
      final box = SecretBox.fromConcatenation(
        boxBytes,
        nonceLength: 12,
        macLength: 16,
      );
      final clear = await _cipher.decrypt(box, secretKey: key);
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const BackupCryptoException(
          'رمز اشتباه است یا پشتیبان دست‌کاری شده است.');
    } catch (_) {
      throw const BackupCryptoException(
          'رمزگشایی پشتیبان ممکن نشد — رمز را بررسی کنید.');
    }
  }
}
