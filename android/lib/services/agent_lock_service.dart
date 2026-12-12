import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Locks (user orders 2026-12-13, TurkBot 1.1.54):
/// - App password: created on first run before entering the
///   app, required on every later launch (Android+Windows),
///   with a security question for recovery.
/// - Per-agent / per-app / per-section 4-digit PIN: each can
///   have its own PIN + its own security question; opening it
///   asks once per app session.
/// PINs/passwords/answers are never stored in plaintext —
/// only salted, iterated hashes in secure storage. The
/// security QUESTION text itself is stored (it is shown on
/// the recovery screen, so it is not a secret).
/// Fingerprint/biometric needs a FragmentActivity +
/// USE_BIOMETRIC manifest entries in the CI-scaffolded
/// Android runner, which cannot be changed from app code
/// alone; the PIN is the lock that ships in 1.1.54.
class AgentLockService {
  static const _storage = FlutterSecureStorage();
  static final Set<String> _unlockedThisSession = <String>{};

  static String _key(String accountId) => 'turkbot_agent_pin_$accountId';

  /// The whole-app password lock id.
  static const appLockId = '__app__';

  /// Section lock id for a home-menu section.
  static String sectionId(String section) => 'section:$section';

  static String _recoveryKey(String id) =>
      'turkbot_lock_recovery_$id';

  static bool isUnlocked(String accountId) =>
      _unlockedThisSession.contains(accountId);

  static void markUnlocked(String accountId) =>
      _unlockedThisSession.add(accountId);

  static void lockAll() => _unlockedThisSession.clear();

  /// Salted iterated FNV-1a verifier. Pure + testable.
  static String hashPin(String pin, String salt) {
    var h = 0x811c9dc5;
    final input = '$salt:$pin';
    for (var round = 0; round < 20000; round++) {
      for (final unit in input.codeUnits) {
        h ^= unit + round;
        h = (h * 0x01000193) & 0xffffffff;
      }
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static bool isValidPin(String pin) =>
      RegExp(r'^\d{4}$').hasMatch(pin);

  /// Recovery answers compare forgivingly: trimmed, inner
  /// whitespace collapsed, Latin case folded, Arabic/Persian
  /// yeh+kaf unified, ZWNJ dropped.
  static String normalizeAnswer(String answer) => answer
      .trim()
      .toLowerCase()
      .replaceAll('\u064a', '\u06cc')
      .replaceAll('\u0643', '\u06a9')
      .replaceAll('\u200c', '')
      .replaceAll(RegExp(r'\s+'), ' ');

  static String hashSecret(String secret, String salt) =>
      hashPin(secret, salt);

  Future<bool> hasPin(String accountId) async {
    try {
      final v = await _storage.read(key: _key(accountId));
      return v != null && v.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> setPin(String accountId, String pin) async {
    if (!isValidPin(pin)) {
      throw ArgumentError('PIN must be exactly 4 digits');
    }
    final rnd = Random.secure();
    final salt = base64UrlEncode(
        List<int>.generate(12, (_) => rnd.nextInt(256)));
    await _storage.write(
      key: _key(accountId),
      value: '$salt:${hashPin(pin, salt)}',
    );
    if (accountId == appLockId) {
      try {
        await _storage.delete(key: _appPasswordSkippedKey);
      } catch (_) {}
    }
    markUnlocked(accountId);
  }

  Future<void> removePin(String accountId) async {
    await _storage.delete(key: _key(accountId));
    await _storage.delete(key: _recoveryKey(accountId));
    if (accountId == appLockId) {
      // Removing the app password in Settings must not force
      // the first-run create screen on the next launch.
      try {
        await _storage.write(
            key: _appPasswordSkippedKey, value: 'true');
      } catch (_) {}
    }
    markUnlocked(accountId);
  }

  Future<bool> verify(String accountId, String pin) async {
    try {
      final v = await _storage.read(key: _key(accountId));
      if (v == null || v.isEmpty) return true; // no lock set
      final parts = v.split(':');
      if (parts.length != 2) return false;
      final ok = hashPin(pin, parts[0]) == parts[1];
      if (ok) markUnlocked(accountId);
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// Set PIN + security question/answer together (app lock
  /// creation and per-section/agent locks). Answer is stored
  /// only as a salted iterated hash of its normalized form.
  Future<void> setPinWithRecovery(
    String id,
    String pin, {
    required String question,
    required String answer,
  }) async {
    if (!isValidPin(pin)) {
      throw ArgumentError('PIN must be exactly 4 digits');
    }
    if (question.trim().isEmpty || normalizeAnswer(answer).isEmpty) {
      throw ArgumentError('security question and answer required');
    }
    await setPin(id, pin);
    final rnd = Random.secure();
    final salt = base64UrlEncode(
        List<int>.generate(12, (_) => rnd.nextInt(256)));
    await _storage.write(
      key: _recoveryKey(id),
      value: jsonEncode({
        'q': question.trim(),
        'salt': salt,
        'hash': hashSecret(normalizeAnswer(answer), salt),
      }),
    );
  }

  Future<String?> recoveryQuestion(String id) async {
    try {
      final v = await _storage.read(key: _recoveryKey(id));
      if (v == null || v.isEmpty) return null;
      final q = (jsonDecode(v) as Map)['q'];
      return q is String && q.isNotEmpty ? q : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> verifyRecoveryAnswer(String id, String answer) async {
    try {
      final v = await _storage.read(key: _recoveryKey(id));
      if (v == null || v.isEmpty) return false;
      final m = jsonDecode(v) as Map;
      final salt = m['salt'] as String?;
      final hash = m['hash'] as String?;
      if (salt == null || hash == null) return false;
      return hashSecret(normalizeAnswer(answer), salt) == hash;
    } catch (_) {
      return false;
    }
  }

  /// Forgotten-password recovery: correct security answer ->
  /// immediately set a new PIN (question/answer kept).
  Future<bool> recoverWithAnswer(
      String id, String answer, String newPin) async {
    if (!isValidPin(newPin)) return false;
    if (!await verifyRecoveryAnswer(id, answer)) return false;
    await setPin(id, newPin);
    return true;
  }

  Future<bool> hasAppPassword() => hasPin(appLockId);

  static const _appPasswordSkippedKey =
      'turkbot_app_password_skipped';

  /// 1.1.55: first-run «رد شدن» — no app password gate; the
  /// user can set one later in Settings > قفل و رمزها.
  Future<bool> appPasswordSkipped() async {
    try {
      return await _storage.read(key: _appPasswordSkippedKey) ==
          'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> skipAppPassword() async {
    try {
      await _storage.write(
          key: _appPasswordSkippedKey, value: 'true');
    } catch (_) {}
    markUnlocked(appLockId);
  }

  Future<void> createAppPassword(
    String pin, {
    required String question,
    required String answer,
  }) =>
      setPinWithRecovery(appLockId, pin,
          question: question, answer: answer);
}
