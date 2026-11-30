import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Offline license system for TurkBot.
///
/// A user buys a license key from the Telegram bot VPN5G_IRBOT
/// (https://t.me/VPN5G_IRBOT). The bot is the ONLY issuer; validation
/// is fully offline — no server, no network, no new dependency.
///
/// Key format: `TB-XXXX-XXXX-XXXX` — 12 characters after the `TB-`
/// prefix, in 3 groups of 4. The first 8 characters are the payload
/// (base32, RFC 4648 alphabet `A-Z2-7`), the last 4 are the checksum
/// (uppercase hex). The payload encodes (plan, expiryDays) as one
/// integer `plan * 100000 + expiryDays`, base32-encoded and left-
/// padded with `A` (value 0) to 8 characters. `expiryDays` is the
/// number of days from 2026-01-01 to the expiry date.
///
/// Checksum: FNV-1a 32-bit over the UTF-8 bytes of
/// `secret + payload`, where secret is [_secret] (the bot must use
/// the SAME secret). The low 16 bits are rendered as 4 uppercase
/// hex characters. A single mistyped character breaks the checksum,
/// so typos are caught without any server round-trip.
///
/// Plans: 1 = 30 days, 2 = 90 days, 6 = 180 days (6 months, the
/// standard/real license), 3 = 365 days, 9 = lifetime
/// (expiry 2099-12-31, never expires).
///
/// The app stores only the user's own activated key, in encrypted
/// secure storage (key `turkbot_license_key`). Keys are never
/// written to GitHub or sent anywhere.
class LicenseService {
  static const _storageKey = 'turkbot_license_key';
  static const _storage = FlutterSecureStorage();

  /// Shared secret for the checksum, stored obfuscated (base64) so
  /// it is not a plain readable string in the source. ONLY the
  /// Telegram bot (VPN5G_IRBOT) generates keys; the app only
  /// validates them. The bot holds the plain secret privately.
  /// Note: offline validation cannot hide the secret completely —
  /// a determined decompiler can recover it. For bot-only
  /// enforcement the app must check each key online (future step).
  static String get _secret =>
      utf8.decode(base64Decode('VHVya0JvdC1MaWNlbnNlLVZQTjVHLTIwMjY='));

  /// Base32 alphabet (RFC 4648): A-Z plus 2-7.
  static const _base32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// Day 0 of the expiry counter (UTC, so DST can never shift a day).
  static final DateTime _epoch = DateTime.utc(2026, 1, 1);

  /// Expiry date used for the lifetime plan (never expires).
  static final DateTime _lifetimeExpiry = DateTime.utc(2099, 12, 31);

  /// Plan code -> duration in days. `null` means lifetime.
  static const Map<String, int?> planDurations = {
    '1': 30,
    '2': 90,
    '6': 180,
    '3': 365,
    '9': null,
  };

  /// Prices, set by the Telegram bot (VPN5G_IRBOT) and kept in
  /// sync with prices.json in the repo root (online prices).
  /// This map is the OFFLINE FALLBACK: it is shown while the
  /// online prices load and whenever the fetch fails, so it must
  /// always hold the same approved prices as prices.json.
  /// Approved 2026-11-30 (Toman). Key = plan code.
  static const Map<String, String> licensePrices = {
    '1': '۱۵۰٬۰۰۰ تومان',
    '2': '۳۵۰٬۰۰۰ تومان',
    '6': '۶۰۰٬۰۰۰ تومان',
    '3': '۱٬۰۰۰٬۰۰۰ تومان',
    '9': '۲٬۵۰۰٬۰۰۰ تومان',
  };

  /// Plan codes in the order the pricing table shows them.
  /// Plan 6 (6 months) is the standard/real license.
  static const List<String> planOrder = ['1', '2', '6', '3', '9'];

  /// Persian display name for a plan code.
  static String planDisplayName(String code) {
    switch (code) {
      case '1':
        return '۳۰ روزه';
      case '2':
        return '۹۰ روزه';
      case '6':
        return '۶ ماهه';
      case '3':
        return '۱ ساله (۳۶۵ روز)';
      case '9':
        return 'دائمی';
      default:
        return 'نامشخص';
    }
  }

  /// FNV-1a 32-bit hash, pure Dart. Verified against the known
  /// vectors: fnv1a('') = 0x811c9dc5, fnv1a('a') = 0xe40c292c.
  static int _fnv1a32(String input) {
    var hash = 2166136261; // 0x811c9dc5
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      hash = (hash * 16777619) & 0xFFFFFFFF; // 0x01000193, mod 2^32
    }
    return hash;
  }

  /// Checksum for a payload: low 16 bits of FNV-1a(secret + payload),
  /// as 4 uppercase hex characters, zero-padded.
  static String _checksumHex(String payload) {
    final hash = _fnv1a32(_secret + payload);
    return (hash & 0xFFFF).toRadixString(16).padLeft(4, '0').toUpperCase();
  }

  /// Decode a base32 string (RFC 4648 alphabet) to an integer.
  /// Returns -1 when a character is not in the alphabet.
  static int _base32Decode(String s) {
    var value = 0;
    for (var i = 0; i < s.length; i++) {
      final index = _base32Alphabet.indexOf(s[i]);
      if (index < 0) return -1;
      value = value * 32 + index;
    }
    return value;
  }

  /// Normalise a user-typed key: uppercase, strip spaces and dashes.
  /// Accepts with or without the `TB-` prefix.
  static String normalise(String key) {
    var n = key.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    if (n.startsWith('TB')) n = n.substring(2);
    return n;
  }

  /// Pretty-print a normalised 12-character key as TB-XXXX-XXXX-XXXX.
  static String format(String normalised) {
    if (normalised.length != 12) return normalised;
    return 'TB-${normalised.substring(0, 4)}-'
        '${normalised.substring(4, 8)}-${normalised.substring(8, 12)}';
  }

  /// Validate a key string. Never throws.
  Future<LicenseResult> validate(String key) async {
    final norm = normalise(key);
    if (norm.length != 12) {
      return const LicenseResult(
        valid: false,
        error: 'فرمت لایسنس درست نیست. کلید باید به شکل TB-XXXX-XXXX-XXXX باشد.',
      );
    }
    final payload = norm.substring(0, 8);
    final checksum = norm.substring(8, 12);
    if (_base32Decode(payload) < 0) {
      return const LicenseResult(
        valid: false,
        error: 'فرمت لایسنس درست نیست. کلید باید به شکل TB-XXXX-XXXX-XXXX باشد.',
      );
    }
    if (!RegExp(r'^[0-9A-F]{4}$').hasMatch(checksum)) {
      return const LicenseResult(
        valid: false,
        error: 'فرمت لایسنس درست نیست. کلید باید به شکل TB-XXXX-XXXX-XXXX باشد.',
      );
    }
    if (_checksumHex(payload) != checksum) {
      return const LicenseResult(
        valid: false,
        error: 'لایسنس معتبر نیست — کد اشتباه است. کلید را دوباره بررسی کنید.',
      );
    }
    final value = _base32Decode(payload);
    final planCode = (value ~/ 100000).toString();
    final expiryDays = value % 100000;
    if (!planDurations.containsKey(planCode)) {
      return const LicenseResult(
        valid: false,
        error: 'پلن لایسنس ناشناخته است.',
      );
    }
    final expiry = _epoch.add(Duration(days: expiryDays));
    if (planCode == '9') {
      // Lifetime: never expires.
      return LicenseResult(
        valid: true,
        expiry: _lifetimeExpiry,
        plan: planCode,
      );
    }
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    if (expiry.isBefore(today)) {
      return LicenseResult(
        valid: false,
        expired: true,
        expiry: expiry,
        plan: planCode,
        error: 'لایسنس منقضی شده است.',
      );
    }
    return LicenseResult(
      valid: true,
      expiry: expiry,
      plan: planCode,
    );
  }

  /// The stored (activated) key, validated. Null when no key was
  /// ever activated. Returns the result even when expired, so the
  /// UI can show the old expiry date.
  Future<LicenseResult?> storedLicense() async {
    final stored = await _storage.read(key: _storageKey);
    if (stored == null || stored.isEmpty) return null;
    return validate(stored);
  }

  /// True when a stored key exists and is valid and not expired.
  Future<bool> hasValidLicense() async {
    final result = await storedLicense();
    return result != null && result.valid && !result.expired;
  }

  /// Validate and, when valid and not expired, store the key.
  /// Throws [LicenseException] with a Persian message on failure.
  Future<void> activate(String key) async {
    final result = await validate(key);
    if (!result.valid) {
      throw LicenseException(result.error ?? 'لایسنس معتبر نیست.');
    }
    await _storage.write(key: _storageKey, value: format(normalise(key)));
  }

  /// Expiry of the currently stored valid license, or null.
  Future<DateTime?> currentExpiry() async {
    final result = await storedLicense();
    if (result == null || !result.valid) return null;
    return result.expiry;
  }

  /// Remove the stored license (e.g. sign out / switch key).
  Future<void> clearLicense() async {
    await _storage.delete(key: _storageKey);
  }
}

/// Result of validating a license key.
class LicenseResult {
  final bool valid;
  final bool expired;
  final DateTime? expiry;
  final String? plan;
  final String? error;

  const LicenseResult({
    required this.valid,
    this.expired = false,
    this.expiry,
    this.plan,
    this.error,
  });
}

/// Thrown by [LicenseService.activate] when the key is not usable.
class LicenseException implements Exception {
  final String message;
  const LicenseException(this.message);

  @override
  String toString() => message;
}
