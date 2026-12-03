import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/device_id_service.dart';
import 'council_plans.dart';

/// Offline council activation codes — DEVICE-BOUND keys, reusable
/// on the same device. Mirrors [LicenseService] (same scheme, its
/// own secret and its own code prefix) so the bot and the app agree
/// on one formula.
///
/// A user buys a council plan from the Telegram bot VPN5G_IRBOT
/// (https://t.me/VPN5G_IRBOT). The bot is the ONLY issuer;
/// validation is fully offline — no server, no network, no new
/// dependency. A council code unlocks the شورای مشاوره هوش مصنوعی for 30
/// days with a fixed number of council sessions per day:
///
///   plan '1'  = 1 session/day  — ۵۰۰٬۰۰۰ تومان / ماه
///   plan '3'  = 3 sessions/day — ۱٬۰۰۰٬۰۰۰ تومان / ماه
///   plan '5'  = 5 sessions/day — ۱٬۵۰۰٬۰۰۰ تومان / ماه
///   plan '10' = 10 sessions/day — ۲٬۵۰۰٬۰۰۰ تومان / ماه
///
/// (Prices live in council_plans.json in the public turkbot-config
/// repo; [CouncilPlans.fallback] is the offline copy. The code
/// itself carries only the plan digit and the expiry date — never
/// the price.)
///
/// A code bought for a phone stays usable on THAT phone: it is
/// stored on activation, re-validated on every start, and
/// re-entering the same code on the same phone always works — a
/// restart, an app update or a drifted platform id never burns a
/// purchased code. The device id the code was activated with is
/// stored alongside the code (`turkbot_council_code_device_id`)
/// and accepted as an alternative when the platform id later reads
/// differently, exactly like the TurkBot licence.
///
/// A code works on ONE device only. The bot generates the code for
/// a specific device id (the app sends its device id to the bot via
/// the deep link `t.me/VPN5G_IRBOT?start=<deviceId>`), and the
/// checksum binds the code to that device: FNV-1a over
/// `secret + payload + deviceId`. The app recomputes the checksum
/// with its OWN device id; a code made for another device does not
/// match and is rejected.
///
/// Code format: `CB-XXXX-XXXX-XXXX` — 12 characters after the `CB-`
/// prefix, in 3 groups of 4. The first 8 characters are the payload
/// (base32, RFC 4648 alphabet `A-Z2-7`), the last 4 are the checksum
/// (uppercase hex). The payload encodes (plan, expiryDays) as one
/// integer `plan * 100000 + expiryDays`, base32-encoded and left-
/// padded with `A` (value 0) to 8 characters. `expiryDays` is the
/// number of days from 2026-01-01 to the expiry date (30 days from
/// the issue date for every council plan).
///
/// Checksum: FNV-1a 32-bit over the UTF-8 bytes of
/// `secret + payload + deviceId`, where secret is [_secret] (the bot
/// must use the SAME secret and the SAME device id). The low 16 bits
/// are rendered as 4 uppercase hex characters. A single mistyped
/// character breaks the checksum, so typos are caught without any
/// server round-trip.
///
/// The app stores only the user's own activated code, in encrypted
/// secure storage (key `turkbot_council_code`). Codes are never
/// written to GitHub or sent anywhere.
class CouncilCodeService {
  static const _storageKey = 'turkbot_council_code';

  /// Device id the stored code was activated with (written by
  /// [activate], cleared by [clearCode]). See the class doc:
  /// accepting it as an alternative keeps a purchased code usable
  /// on the same phone when the platform id drifts.
  static const _activationDeviceIdKey =
      'turkbot_council_code_device_id';
  static const _storage = FlutterSecureStorage();

  /// Shared secret for the checksum, stored obfuscated (base64) so
  /// it is not a plain readable string in the source. ONLY the
  /// Telegram bot (VPN5G_IRBOT) generates codes; the app only
  /// validates them. The bot holds the plain secret privately.
  /// This is a DIFFERENT secret from the TurkBot licence secret —
  /// a licence key can never activate the council and a council
  /// code can never activate the licence. Note: offline validation
  /// cannot hide the secret completely — a determined decompiler
  /// can recover it. For bot-only enforcement the app must check
  /// each code online (future step).
  static String get _secret =>
      utf8.decode(base64Decode('VHVya0JvdC1Db3VuY2lsLUNCLTIwMjY='));

  /// Stable per-device identifier — the same id LicenseService and
  /// TrialService use. Delegates to DeviceIdService (hardware id
  /// first, then a once-generated UUID persisted in secure storage
  /// under `turkbot_device_id`). Never returns ''.
  static Future<String> _deviceId({bool forceRefresh = false}) =>
      DeviceIdService.getDeviceId(forceRefresh: forceRefresh);

  /// This device's stable id, for the UI (the council activation
  /// screen shows it so the user can copy it to the bot) and for
  /// callers that need it.
  static Future<String> deviceId({bool forceRefresh = false}) =>
      _deviceId(forceRefresh: forceRefresh);

  /// Device id the stored code was activated with, or null when no
  /// code was ever activated (or the stored id was cleared). Never
  /// throws: a storage failure reads as "no stored id".
  Future<String?> _storedActivationDeviceId() async {
    try {
      final v = await _storage.read(key: _activationDeviceIdKey);
      return (v == null || v.isEmpty) ? null : v;
    } catch (_) {
      return null;
    }
  }

  /// The device id a code's checksum matches: the current device id
  /// first, then the id the code was activated with (if any). Null
  /// when neither matches. Both ids are this phone — a code is
  /// never accepted for another device.
  Future<String?> _matchingDeviceId(String payload, String checksum) async {
    final current = await _deviceId();
    if (current.isNotEmpty && _checksumHex(payload, current) == checksum) {
      return current;
    }
    final stored = await _storedActivationDeviceId();
    if (stored != null &&
        stored.isNotEmpty &&
        _checksumHex(payload, stored) == checksum) {
      return stored;
    }
    return null;
  }

  /// Base32 alphabet (RFC 4648): A-Z plus 2-7.
  static const _base32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// Day 0 of the expiry counter (UTC, so DST can never shift a day).
  /// Same epoch as the licence scheme, so the bot shares one epoch.
  static final DateTime _epoch = DateTime.utc(2026, 1, 1);

  /// Plan code -> duration in days. Every council plan is monthly
  /// (30 days from the issue date).
  static const Map<String, int> planDurations = {
    '1': 30,
    '3': 30,
    '5': 30,
    '10': 30,
  };

  /// Plan codes in the order the pricing table shows them.
  /// Same order as [CouncilPlans.planOrder].
  static const List<String> planOrder = ['1', '3', '5', '10'];

  /// Daily session limit of a plan code. 0 when unknown.
  static int sessionsPerDay(String code) =>
      CouncilPlans.sessionsPerDay(code);

  /// Persian display name for a plan code (delegates to the plans
  /// table so the name and the price always come from one place).
  static String planDisplayName(String code) =>
      CouncilPlans.planDisplayName(code);

  /// FNV-1a 32-bit hash, pure Dart. Verified against the known
  /// vectors: fnv1a('') = 0x811c9dc5, fnv1a('a') = 0xe40c292c.
  /// Same function as LicenseService._fnv1a32.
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
  /// characters, zero-padded. Same formula as the bot's
  /// bot_license_generator.council_checksum_hex (Python) — the bot
  /// must use the COUNCIL secret, not the licence secret.
  static String _checksumHex(String payload, String deviceId) {
    final hash = _fnv1a32(_secret + payload + deviceId);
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

  /// Normalise a user-typed code: uppercase, strip spaces and dashes.
  /// Accepts with or without the `CB-` prefix.
  static String normalise(String key) {
    var n = key.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    if (n.startsWith('CB')) n = n.substring(2);
    return n;
  }

  /// Pretty-print a normalised 12-character code as CB-XXXX-XXXX-XXXX.
  static String format(String normalised) {
    if (normalised.length != 12) return normalised;
    return 'CB-${normalised.substring(0, 4)}-'
        '${normalised.substring(4, 8)}-${normalised.substring(8, 12)}';
  }

  /// Validate a code string. Never throws.
  ///
  /// Device-bound: the checksum must match FNV-1a(secret + payload
  /// + this device's id). A code made for another device is
  /// rejected with the "not issued for your device" message.
  Future<CouncilCodeResult> validate(String key) async {
    final norm = normalise(key);
    if (norm.length != 12) {
      return const CouncilCodeResult(
        valid: false,
        error: 'فرمت کد شورا درست نیست. کد باید به شکل CB-XXXX-XXXX-XXXX باشد.',
      );
    }
    final payload = norm.substring(0, 8);
    final checksum = norm.substring(8, 12);
    if (_base32Decode(payload) < 0) {
      return const CouncilCodeResult(
        valid: false,
        error: 'فرمت کد شورا درست نیست. کد باید به شکل CB-XXXX-XXXX-XXXX باشد.',
      );
    }
    if (!RegExp(r'^[0-9A-F]{4}$').hasMatch(checksum)) {
      return const CouncilCodeResult(
        valid: false,
        error: 'فرمت کد شورا درست نیست. کد باید به شکل CB-XXXX-XXXX-XXXX باشد.',
      );
    }
    // A code is accepted when its checksum matches the current device
    // id OR the id it was activated with: both are this phone, so a
    // purchased code stays reusable here even if the platform id
    // drifts later (OS update, transient platform-channel failure).
    final matchedDeviceId = await _matchingDeviceId(payload, checksum);
    if (matchedDeviceId == null) {
      final currentDeviceId = await _deviceId();
      if (currentDeviceId.isEmpty) {
        // DeviceIdService never returns '' in practice; this is the
        // safety net so a validation can never fail with the generic
        // "wrong code" message when the real problem is the device
        // id could not be read at all.
        return const CouncilCodeResult(
          valid: false,
          error: 'شناسه دستگاه خوانده نشد — دوباره تلاش کنید',
        );
      }
      return const CouncilCodeResult(
        valid: false,
        error:
            'این کد شورا برای دستگاه شما صادر نشده است. از ربات یک کد مخصوص دستگاه خود بگیرید.',
      );
    }
    final value = _base32Decode(payload);
    final planCode = (value ~/ 100000).toString();
    final expiryDays = value % 100000;
    if (!planDurations.containsKey(planCode)) {
      return const CouncilCodeResult(
        valid: false,
        error: 'پلن کد شورا ناشناخته است.',
      );
    }
    final expiry = _epoch.add(Duration(days: expiryDays));
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    if (expiry.isBefore(today)) {
      return CouncilCodeResult(
        valid: false,
        expired: true,
        expiry: expiry,
        plan: planCode,
        sessionsPerDay: sessionsPerDay(planCode),
        error: 'کد شورا منقضی شده است.',
      );
    }
    return CouncilCodeResult(
      valid: true,
      expiry: expiry,
      plan: planCode,
      sessionsPerDay: sessionsPerDay(planCode),
    );
  }

  /// The stored (activated) code, validated. Null when no code was
  /// ever activated. Returns the result even when expired, so the
  /// UI can show the old expiry date.
  Future<CouncilCodeResult?> storedCode() async {
    final stored = await _storage.read(key: _storageKey);
    if (stored == null || stored.isEmpty) return null;
    return validate(stored);
  }

  /// True when a stored code exists and is valid and not expired.
  Future<bool> hasValidCode() async {
    final result = await storedCode();
    return result != null && result.valid && !result.expired;
  }

  /// Validate and, when valid and not expired, store the code.
  /// Throws [CouncilCodeException] with a Persian message on failure.
  /// Re-entering the same purchased code on the same phone always
  /// works: [validate] accepts the activation device id, and the
  /// stored id is refreshed here to the id that matched.
  Future<void> activate(String key) async {
    final result = await validate(key);
    if (!result.valid) {
      throw CouncilCodeException(result.error ?? 'کد شورا معتبر نیست.');
    }
    final norm = normalise(key);
    await _storage.write(key: _storageKey, value: format(norm));
    final matched = await _matchingDeviceId(
        norm.substring(0, 8), norm.substring(8, 12));
    if (matched != null && matched.isNotEmpty) {
      await _storage.write(key: _activationDeviceIdKey, value: matched);
    }
  }

  /// Expiry of the currently stored valid code, or null.
  Future<DateTime?> currentExpiry() async {
    final result = await storedCode();
    if (result == null || !result.valid) return null;
    return result.expiry;
  }

  /// Daily session limit of the currently stored valid code, or 0.
  Future<int> currentSessionsPerDay() async {
    final result = await storedCode();
    if (result == null || !result.valid) return 0;
    return result.sessionsPerDay;
  }

  /// Remove the stored code (e.g. sign out / switch code).
  Future<void> clearCode() async {
    await _storage.delete(key: _storageKey);
    await _storage.delete(key: _activationDeviceIdKey);
  }
}

/// Result of validating a council activation code.
class CouncilCodeResult {
  final bool valid;
  final bool expired;
  final DateTime? expiry;

  /// Plan code ('1' | '3' | '5' | '10') — also the daily limit.
  final String? plan;

  /// Council sessions allowed per day on this plan (0 when unknown).
  final int sessionsPerDay;

  final String? error;

  const CouncilCodeResult({
    required this.valid,
    this.expired = false,
    this.expiry,
    this.plan,
    this.sessionsPerDay = 0,
    this.error,
  });
}

/// Thrown by [CouncilCodeService.activate] when the code is not usable.
class CouncilCodeException implements Exception {
  final String message;
  const CouncilCodeException(this.message);

  @override
  String toString() => message;
}
