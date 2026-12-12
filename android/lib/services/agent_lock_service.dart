import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Per-agent 4-digit PIN lock (user order 2026-12-13, TurkBot
/// 1.1.54): each app/agent can have its own PIN; opening that
/// agent's chat or workspace asks for the PIN once per app
/// session. The PIN itself is never stored — only a salted,
/// iterated hash in secure storage. Fingerprint/biometric needs
/// a FragmentActivity + USE_BIOMETRIC manifest entries in the
/// CI-scaffolded Android runner, which cannot be changed from
/// the app code alone; the PIN is the lock that ships in
/// 1.1.54 (Windows uses the same PIN gate).
class AgentLockService {
  static const _storage = FlutterSecureStorage();
  static final Set<String> _unlockedThisSession = <String>{};

  static String _key(String accountId) => 'turkbot_agent_pin_$accountId';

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
    markUnlocked(accountId);
  }

  Future<void> removePin(String accountId) async {
    await _storage.delete(key: _key(accountId));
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
}
