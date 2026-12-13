import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'device_id_service.dart';
import 'notification_service.dart';

/// Offline license system for TurkBot — DEVICE-BOUND keys, reusable
/// on the same device.
///
/// A user buys a license key from the Telegram bot VPN5G_IRBOT
/// (https://t.me/VPN5G_IRBOT). The bot is the ONLY issuer; validation
/// is fully offline — no server, no network, no new dependency.
///
/// A key bought for a phone stays usable on THAT phone: it is stored
/// on activation, re-validated on every start, and re-entering the
/// same key on the same phone always works — a restart, an app
/// update or a drifted platform id never burns a purchased key.
/// The device id the key was activated with is stored alongside the
/// key (`turkbot_license_device_id`) and accepted as an alternative
/// when the platform id later reads differently, so the key survives
/// exactly the case that used to lock paying users out.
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
  /// Device id the stored key was activated with (written by
  /// [activate], cleared by [clearLicense]). See the class doc:
  /// accepting it as an alternative keeps a purchased key usable
  /// on the same phone when the platform id drifts.
  static const _activationDeviceIdKey = 'turkbot_license_device_id';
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

  /// Stable per-device identifier — the same id TrialService uses.
  /// Delegates to DeviceIdService (SHARED D): hardware id first
  /// (Android ID / Windows deviceId, survives clearing app data),
  /// then a once-generated UUID persisted in secure storage under
  /// `turkbot_device_id`. Never returns ''.
  static Future<String> _deviceId({bool forceRefresh = false}) =>
      DeviceIdService.getDeviceId(forceRefresh: forceRefresh);

  /// This device's stable id, for the UI (LicenseScreen shows it so
  /// the user can copy it to the bot) and for callers that need it.
  static Future<String> deviceId({bool forceRefresh = false}) =>
      _deviceId(forceRefresh: forceRefresh);

  /// Device id the stored key was activated with, or null when no
  /// key was ever activated (or the stored id was cleared). Never
  /// throws: a storage failure reads as "no stored id".
  Future<String?> _storedActivationDeviceId() async {
    try {
      final v = await _storage.read(key: _activationDeviceIdKey);
      return (v == null || v.isEmpty) ? null : v;
    } catch (_) {
      return null;
    }
  }

  /// The device id a key's checksum matches: the current device id
  /// first, then the id the key was activated with (if any). Null
  /// when neither matches. Both ids are this phone — a key is
  /// never accepted for another device.
  Future<String?> _matchingDeviceId(String payload, String checksum) async {
    final current = await _deviceId();
    // Try canonical + legacy raw variants (braced/lowercase Windows
    // GUID) so keys issued before normalisation still validate.
    final variants = <String>{
      current,
      DeviceIdService.normalize(current),
      current.toLowerCase(),
      '{${current.toLowerCase()}}',
      '{${DeviceIdService.normalize(current)}}',
    };
    for (final v in variants) {
      if (v.isNotEmpty && _checksumHex(payload, v) == checksum) return v;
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
    // A key is accepted when its checksum matches the current device
    // id OR the id it was activated with: both are this phone, so a
    // purchased key stays reusable here even if the platform id
    // drifts later (OS update, transient platform-channel failure).
    final matchedDeviceId = await _matchingDeviceId(payload, checksum);
    if (matchedDeviceId == null) {
      final currentDeviceId = await _deviceId();
      if (currentDeviceId.isEmpty) {
        // DeviceIdService never returns '' in practice; this is the
        // safety net so a validation can never fail with the generic
        // "wrong code" message when the real problem is the device
        // id could not be read at all.
        return const LicenseResult(
          valid: false,
          error: 'شناسه دستگاه خوانده نشد — دوباره تلاش کنید',
        );
      }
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

  /// Current paid plan for UI (1.1.66): stored TB key OR
  /// auto-activated entitlement, whichever is valid. The home
  /// banner read only the stored key, so after auto-activation
  /// pickup (toast arrived) it still showed «پلن رایگان روزانه».
  static const _lastServerTimeKey = 'turkbot_last_server_time';

  /// Pure anchor: subscription time never goes backwards.
  /// Server time wins; last seen server time is the floor, so
  /// rolling the device clock back cannot extend a plan.
  static DateTime anchoredTime({
    required DateTime localNow,
    DateTime? serverNow,
    DateTime? lastSeenServer,
  }) {
    var best = serverNow ?? localNow;
    if (lastSeenServer != null && lastSeenServer.isAfter(best)) {
      best = lastSeenServer;
    }
    return best;
  }

  /// Server-anchored now (bot/Supabase time, not device clock).
  Future<DateTime> anchoredNow() async {
    DateTime? lastSeen;
    try {
      final raw = await _storage.read(key: _lastServerTimeKey);
      final ms = int.tryParse(raw ?? '');
      if (ms != null) {
        lastSeen = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
      }
    } catch (_) {}
    DateTime? serverNow;
    try {
      final r = await http
          .head(Uri.parse(
              'https://atvcpfnnmwguhjvhbbfj.supabase.co/storage/v1/object/public/vpn5g-config/turkbot/prices.json'))
          .timeout(const Duration(seconds: 6));
      final date = r.headers['date'];
      if (date != null) serverNow = HttpDate.parse(date);
    } catch (_) {}
    final anchored = anchoredTime(
      localNow: DateTime.now().toUtc(),
      serverNow: serverNow,
      lastSeenServer: lastSeen,
    );
    try {
      await _storage.write(
          key: _lastServerTimeKey,
          value: anchored.millisecondsSinceEpoch.toString());
    } catch (_) {}
    return anchored;
  }

  Future<LicenseResult?> currentPlan() async {
    final now = await anchoredNow();
    final stored = await storedLicense();
    if (stored != null &&
        stored.valid &&
        !stored.expired &&
        (stored.expiry == null || !stored.expiry!.isBefore(now))) {
      return stored;
    }
    try {
      final raw = await _storage.read(key: _autoKey);
      if (raw == null || raw.isEmpty) return stored;
      final data = jsonDecode(raw);
      if (!entitlementValid(data, now)) return stored;
      final plan = '${(data as Map)['plan'] ?? ''}';
      final expiry = DateTime.tryParse('${data['expires_at'] ?? ''}') ??
          _lifetimeExpiry;
      return LicenseResult(valid: true, expiry: expiry, plan: plan);
    } catch (_) {
      return stored;
    }
  }

  /// Free plan (Aref 2026-12-13): Telegram, WhatsApp, Rubika
  /// and Muse are active with ONE account each. More than one
  /// account per service - or any other service - needs a paid
  /// license.
  static const freePlanServices = {
    'telegram',
    'whatsapp',
    'rubika',
    'muse',
  };

  static bool freePlanAllows({
    required String providerSlug,
    required int existingCountForProvider,
    required bool hasPaidPlan,
  }) {
    if (hasPaidPlan) return true;
    if (!freePlanServices.contains(providerSlug)) return false;
    return existingCountForProvider < 1;
  }

  static const freePlanLimitMessage =
      'در پلن رایگان فقط یک حساب از هر سرویس (تلگرام، واتساپ، روبیکا و Muse) فعال است؛ برای حساب بیشتر یا سرویس دیگر لایسنس بخرید.';

  /// Remaining label: «فعاله — X روز و Y دقیقه مانده» /
  /// lifetime «فعاله — دائمی». Pure, testable.
  static String remainingLabel(LicenseResult lic, DateTime now) {
    if (lic.plan == '9') return 'فعاله — دائمی';
    final expiry = lic.expiry;
    if (expiry == null) return 'فعاله';
    final diff = expiry.difference(now);
    if (diff.isNegative) return 'منقضی شده';
    final days = diff.inDays;
    final minutes = diff.inMinutes - days * 24 * 60;
    if (days > 0) return 'فعاله — $days روز و $minutes دقیقه مانده';
    return 'فعاله — ${diff.inMinutes} دقیقه مانده';
  }

  /// True when a stored key exists and is valid and not expired,
  /// or an auto-activated entitlement (below) is still valid.
  Future<bool> hasValidLicense() async {
    final result = await storedLicense();
    if (result != null && result.valid && !result.expired) return true;
    return _autoEntitlementValid();
  }

  static const _autoKey = 'turkbot_auto_license';

  Future<bool> _autoEntitlementValid() async {
    try {
      final raw = await _storage.read(key: _autoKey);
      if (raw == null || raw.isEmpty) return false;
      return entitlementValid(jsonDecode(raw), DateTime.now());
    } catch (_) {
      return false;
    }
  }

  /// Binding ids to try for an activation record (1.1.66).
  /// The bot hashes the device id AS TYPED by the buyer
  /// (Windows GUIDs arrive braced/lowercase), while the app
  /// normalises to bare uppercase — the single-form lookup
  /// missed the record after an update/reinstall wiped secure
  /// storage and a paid plan reverted to free (Gesmat@gmail.com,
  /// 2026-12-13). Try every equivalent form; all are this device.
  static List<String> activationBindings(String email, String device) {
    final e = email.trim().toLowerCase();
    final norm = DeviceIdService.normalize(device);
    final variants = <String>{
      device.trim(),
      norm,
      norm.toLowerCase(),
      '{$norm}',
      '{${norm.toLowerCase()}}',
    };
    return [
      for (final v in variants)
        sha256.convert(utf8.encode('$e|$v')).toString(),
    ];
  }

  /// Pure entitlement check (testable): active + not expired.
  static bool entitlementValid(Object? data, DateTime now) {
    if (data is! Map || data['active'] != true) return false;
    final expiry = DateTime.tryParse('${data['expires_at'] ?? ''}');
    if (expiry == null) return '${data['plan']}' == '9';
    return expiry.isAfter(now);
  }

  static const _lastEmailKey = 'turkbot_license_email';

  /// Auto-activation (1.1.55, hardened 1.1.66): the bot publishes
  /// a hashed activation record at
  /// turkbot/activations/<sha256(email|device)>.json when a
  /// license is issued. On EVERY launch the app re-validates it
  /// (main gate) and restores the paid plan automatically, so an
  /// update/reinstall on the same device never drops a buyer to
  /// free. The email is remembered so re-validation still works
  /// when the account session was lost in the update. Manual TB
  /// entry remains as fallback. Returns true when newly applied.
  Future<bool> tryAutoActivate(String? email) async {
    final wasValid = await _autoEntitlementValid();
    try {
      var e = (email ?? '').trim().toLowerCase();
      if (e.isNotEmpty) {
        try {
          await _storage.write(key: _lastEmailKey, value: e);
        } catch (_) {}
      } else {
        try {
          e = (await _storage.read(key: _lastEmailKey) ?? '')
              .trim()
              .toLowerCase();
        } catch (_) {}
      }
      if (e.isEmpty) return false;
      final device = await _deviceId();
      final storedDevice = await _storedActivationDeviceId();
      final devices = <String>{
        device,
        if (storedDevice != null && storedDevice.isNotEmpty) storedDevice,
      };
      for (final dev in devices) {
        for (final binding in activationBindings(e, dev)) {
          final url =
              'https://atvcpfnnmwguhjvhbbfj.supabase.co/storage/v1/object/public/vpn5g-config/turkbot/activations/$binding.json'
              '?t=${DateTime.now().millisecondsSinceEpoch}';
          final res = await http
              .get(Uri.parse(url))
              .timeout(const Duration(seconds: 8));
          if (res.statusCode != 200) continue;
          final data = jsonDecode(res.body);
          if (data is! Map || data['active'] != true) continue;
          if ('${data['binding']}' != binding) continue;
          if ('${data['email_sha256']}' !=
              sha256.convert(utf8.encode(e)).toString()) {
            continue;
          }
          // device_sha256 was hashed from the as-typed form;
          // accept any equivalent form of THIS device.
          final norm = DeviceIdService.normalize(dev);
          final deviceHashes = <String>{
            for (final v in <String>{
              dev.trim(),
              norm,
              norm.toLowerCase(),
              '{$norm}',
              '{${norm.toLowerCase()}}',
            })
              sha256.convert(utf8.encode(v)).toString(),
          };
          if (!deviceHashes.contains('${data['device_sha256']}')) {
            continue;
          }
          await _storage.write(key: _autoKey, value: jsonEncode(data));
          final applied = await _autoEntitlementValid();
          if (applied && !wasValid) {
            await NotificationService().add(
              AppNotification(
                id: 'license-auto-activated',
                accountId: 'license',
                accountName: 'TurkBot',
                body: 'لایسنس شما خودکار فعال شد. برای اعمال کامل، برنامه را راه‌اندازی مجدد کنید.',
                createdAt: DateTime.now(),
              ),
              targetType: 'license',
            );
            return true;
          }
          return false;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Item 5: warn once when the stored license is about to
  /// expire (3 days or less left). Fires an in-app notification
  /// (accountId 'license', so — unlike 'system' entries — it
  /// stays until read instead of vanishing after 1 minute) and,
  /// through NotificationService, its Android OS mirror. Once
  /// per expiry date: the stored marker is the expiry day, so a
  /// new key / new expiry warns again, but the same expiring key
  /// never spams. Lifetime keys and expired / missing keys never
  /// warn. Never throws; called once per app start from main().
  static const _expiryNotifiedKey = 'turkbot_license_expiry_notified';

  Future<void> checkExpiringAndNotify() async {
    try {
      final result = await storedLicense();
      if (result == null || !result.valid || result.expired) return;
      final expiry = result.expiry;
      if (expiry == null || expiry == _lifetimeExpiry) return;
      final daysLeft = expiry.difference(DateTime.now()).inDays;
      if (daysLeft > 3) return;
      final marker = expiry.toIso8601String().substring(0, 10);
      final done = await _storage.read(key: _expiryNotifiedKey);
      if (done == marker) return;
      await _storage.write(key: _expiryNotifiedKey, value: marker);
      await NotificationService().add(
        AppNotification(
          id: 'license-expiring-$marker',
          accountId: 'license',
          accountName: 'TurkBot',
          body: daysLeft <= 0
              ? 'لایسنس شما کمتر از یک روز دیگر تمام می‌شود — برای تمدید به صفحه لایسنس بروید.'
              : 'لایسنس شما $daysLeft روز دیگر تمام می‌شود — برای تمدید به صفحه لایسنس بروید.',
          createdAt: DateTime.now(),
        ),
        targetType: 'license',
      );
    } catch (_) {}
  }

  /// Validate and, when valid and not expired, store the key.
  /// Throws [LicenseException] with a Persian message on failure.
  /// Re-entering the same purchased key on the same phone always
  /// works: [validate] accepts the activation device id, and the
  /// stored id is refreshed here to the id that matched.
  Future<void> activate(String key) async {
    final result = await validate(key);
    if (!result.valid) {
      throw LicenseException(result.error ?? 'لایسنس معتبر نیست.');
    }
    final norm = normalise(key);
    await _storage.write(key: _storageKey, value: format(norm));
    final matched = await _matchingDeviceId(
        norm.substring(0, 8), norm.substring(8, 12));
    if (matched != null && matched.isNotEmpty) {
      await _storage.write(key: _activationDeviceIdKey, value: matched);
    }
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
    await _storage.delete(key: _activationDeviceIdKey);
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
