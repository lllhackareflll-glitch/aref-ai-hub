import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Offline license system for TurkBot — DEVICE-BOUND, single-use keys.
///
/// A user buys a license key from the Telegram bot VPN5G_IRBOT
/// (https://t.me/VPN5G_IRBOT). The bot is the ONLY issuer; validation
/// is fully offline — no server, no network, no new dependency.
///
/// A key works on ONE device only. The bot generates the key for a
/// specific device id (the app sends its device id to the bot via the
/// deep link `t.me/VPN5G_IRBOT?start=<deviceId>`), and the checksum
/// binds the key to that device: FNV-1a over
/// `secret + payload + deviceId`. The app recomputes the checksum
/// with its OWN device id; a key made for another device does not
/// match and is rejected. Sharing a key therefore does not work —
/// each device needs its own key from the bot.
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
/// `secret + payload + deviceId`, where secret is [_secret] (the bot
/// must use the SAME secret and the SAME device id). The low 16 bits
/// are rendered as 4 uppercase hex characters. A single mistyped
/// character breaks the checksum, so typos are caught without any
/// server round-trip.
///
/// Legacy keys (generated before device binding, e.g. the test keys
/// TB-AAAA-JFU2-735D and TB-AAAA-SKOB-3595) no longer activate: their
/// checksum was computed WITHOUT a device id, so they fail the
/// device-bound check and are rejected with the "not issued for your
/// device" message. New device-bound test keys must be issued by the
/// bot for the user's own device id.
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

  /// Storage key for the fallback device id (shared with
  /// TrialService.getDeviceId, so both return the same id when the
  /// platform id is unavailable).
  static const _deviceIdKey = 'turkbot_device_id';

  static String? _cachedDeviceId;

  /// Stable per-device identifier — the same id TrialService uses.
  /// Duplicated here (instead of importing TrialService) because
  /// TrialService imports LicenseService; a circular import would
  /// break the build.
  ///
  /// Android: the Android ID (Settings.Secure.ANDROID_ID); Windows:
  /// the machine device ID. Both are stable per device and survive
  /// clearing app data. Fallback (only when the platform id is
  /// unavailable): a random UUID stored in secure storage, which
  /// does NOT survive clearing app data.
  static Future<String> _deviceId() async {
    final cached = _cachedDeviceId;
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final android = await info.androidInfo;
        if (android.id.isNotEmpty) {
          _cachedDeviceId = android.id;
          return android.id;
        }
      } else if (Platform.isWindows) {
        final windows = await info.windowsInfo;
        if (windows.deviceId.isNotEmpty) {
          _cachedDeviceId = windows.deviceId;
          return windows.deviceId;
        }
      }
    } catch (_) {
      // Platform ID unavailable: fall through to the stored UUID.
    }
    var stored = await _storage.read(key: _deviceIdKey);
    if (stored == null || stored.isEmpty) {
      stored = _randomId();
      await _storage.write(key: _deviceIdKey, value: stored);
    }
    _cachedDeviceId = stored;
    return stored;
  }

  static String _randomId() {
    final r = Random.secure();
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// This device's stable id, for the UI (LicenseScreen shows it so
  /// the user can copy it to the bot) and for callers that need it.
  static Future<String> deviceId() => _deviceId();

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

  /// Device-bound checksum for a payload: low 16 bits of
  /// FNV-1a(secret + payload + deviceId), as 4 uppercase hex
  /// characters, zero-padded. The device id binds the key to one
  /// device: the bot must generate the key with the SAME device id
  /// (it receives it from the deep link), and the app recomputes
  /// the checksum with its own device id. Same formula as the
  /// bot's bot_license_generator.checksum_hex (Python).
  static String _checksumHex(String payload, String deviceId) {
    final hash = _fnv1a32(_secret + payload + deviceId);
    return (hash & 0xFFFF).toRadixString(16).padLeft(4, '0').toUpperCase();
  }

  /// Legacy checksum (before device binding): FNV-1a(secret +
  /// payload) only. Used ONLY to recognise a real-but-legacy key
  /// (or a key bound to another device) so validate() can give the
  /// specific "not issued for your device" message instead of the
  /// generic "wrong code" error. A legacy match is still REJECTED.
  static String _legacyChecksumHex(String payload) {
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
  ///
  /// Device-bound: the checksum must match FNV-1a(secret + payload
  /// + this device's id). When the device-bound check fails, the
  /// legacy checksum (secret + payload, no device) is also tried:
  /// if THAT matches, the key is real but was issued for another
  /// device (or is a pre-device-binding legacy key) — it is still
  /// REJECTED, only the message tells the user to get a key made
  /// for their own device from the bot.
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
    final deviceId = await _deviceId();
    if (_checksumHex(payload, deviceId) != checksum) {
      if (_legacyChecksumHex(payload) == checksum) {
        return const LicenseResult(
          valid: false,
          error:
              'این لایسنس برای دستگاه شما صادر نشده است. از ربات یک لایسنس مخصوص دستگاه خود بگیرید.',
        );
      }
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
