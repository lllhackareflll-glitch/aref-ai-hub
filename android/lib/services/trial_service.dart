import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'license_service.dart';

/// Daily free plan: 30 minutes of free use every day, with a
/// countdown.
///
/// Without a license, the user gets 30 minutes (1800 seconds)
/// of free use per calendar day (local date), on the phone and
/// on the computer. The 30 minutes count only FOREGROUND use
/// (the app actually open), and the remaining time is shown as
/// a countdown in the app. When today's 30 minutes are used up,
/// the app locks until tomorrow — or until a license (from the
/// Telegram bot VPN5G_IRBOT) is bought for unlimited use.
///
/// The used-seconds counter is stored per day
/// (`turkbot_trial_used_date`): at midnight local time the
/// counter resets and a fresh 30 minutes begin. A purely local
/// record CAN be erased by clearing app data; that only resets
/// the free plan on this device, it never creates a license.
/// Licenses remain device-bound and are issued by the bot, which
/// records the device ID (deep link
/// `https://t.me/VPN5G_IRBOT?start=<id>`) — the bot is the
/// authority for licenses, not for the daily free plan.
///
/// Device ID: Android uses the Android ID
/// (`AndroidDeviceInfo.id`); Windows uses the machine device ID
/// (`WindowsDeviceInfo.deviceId`). Both are stable per device and
/// survive clearing app data (they are system/hardware IDs, not
/// app data). If the platform ID is unavailable, there is no
/// free plan and no device-bound key (fail-closed — see the
/// comment in [getDeviceId]).
class TrialService {
  static const _trialStartKey = 'turkbot_trial_start';
  static const _deviceIdKey = 'turkbot_device_id';
  static const _usedDateKey = 'turkbot_trial_used_date';
  static const _storage = FlutterSecureStorage();

  /// Today's local date (YYYY-MM-DD). The free-plan counter is
  /// per calendar day, so a new day starts a fresh 30 minutes.
  static String _todayString() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  /// Free plan length per day: 30 minutes.
  static const Duration trialDuration = Duration(minutes: 30);

  static String? _cachedDeviceId;

  /// Stable per-device identifier.
  ///
  /// Android: the Android ID (Settings.Secure.ANDROID_ID) — stable
  /// for this app on this device, survives clearing app data.
  /// Windows: the machine device ID — hardware-based, also survives
  /// clearing app data. Fallback (only when the platform ID is
  /// unavailable): a random UUID stored in secure storage, which
  /// does NOT survive clearing app data.
  static Future<String> getDeviceId() async {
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
      // Platform ID unavailable: fall through to fail-closed below.
    }
    // FAIL CLOSED (D32): the old fallback minted a random UUID in
    // secure storage, which clear-data erases — a new device id +
    // a new free trial on every wipe, and a phone-bound key that
    // stops validating. With no platform id there is no trial and
    // no device-bound key: callers treat '' as "unknown device".
    _cachedDeviceId = '';
    return '';
  }

  /// Record the free-plan start time, only the first time. Does
  /// nothing when a start time is already recorded (so the plan
  /// never restarts on app relaunch). FAIL CLOSED (D32): with no
  /// platform device id there is no free plan to start — the user
  /// is sent to the license screen with a "could not read device
  /// id" state instead of getting a resettable free plan.
  static Future<void> startTrialIfNeeded() async {
    final deviceId = await getDeviceId();
    if (deviceId.isEmpty) return;
    final existing = await _storage.read(key: _trialStartKey);
    if (existing == null || existing.isEmpty) {
      await _storage.write(
        key: _trialStartKey,
        value: DateTime.now().toUtc().toIso8601String(),
      );
    }
  }

  static Future<DateTime?> _trialStart() async {
    final raw = await _storage.read(key: _trialStartKey);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  /// Foreground-use accumulator (D33): seconds the app has
  /// actually been open in trial mode. The wall-clock start
  /// ([_trialStartKey]) is kept only for [hasUsedTrial].
  static const _usedKey = 'turkbot_trial_used_seconds';

  /// Seconds of free-plan time used TODAY (foreground only).
  /// 0 on a new day (the counter resets at midnight) or when
  /// the free plan has never been used.
  static Future<int> usedSeconds() async {
    try {
      final date = await _storage.read(key: _usedDateKey);
      if (date != _todayString()) return 0;
      final raw = await _storage.read(key: _usedKey);
      final n = int.tryParse(raw ?? '');
      return (n == null || n < 0) ? 0 : n;
    } catch (_) {
      return 0;
    }
  }

  /// Record [seconds] more foreground free-plan use today.
  /// Never throws. The date is stored with the counter so a
  /// new day resets it (see [usedSeconds]).
  static Future<void> addUsedSeconds(int seconds) async {
    if (seconds <= 0) return;
    try {
      final used = await usedSeconds();
      await _storage.write(
          key: _usedKey, value: (used + seconds).toString());
      await _storage.write(key: _usedDateKey, value: _todayString());
    } catch (_) {
      // Best-effort; the daily allowance is re-checked on the
      // next read, and the license check is the real gate.
    }
  }

  /// Seconds of free-plan time remaining TODAY. Full 1800 when
  /// nothing has been used today; 0 when today's 30 minutes are
  /// used up. Counts FOREGROUND USE only (D33): opening once and
  /// returning 10 minutes later no longer finds the plan expired.
  static Future<int> trialRemainingSeconds() async {
    final used = await usedSeconds();
    final remaining = trialDuration.inSeconds - used;
    return remaining > 0 ? remaining : 0;
  }

  /// True when the free plan was ever started (a start was
  /// recorded on first use without a license).
  static Future<bool> hasUsedTrial() async {
    final start = await _trialStart();
    return start != null;
  }

  /// True when the user has NO valid license AND today's
  /// 30-minute free plan still has time left. The plan is
  /// started on first launch (see [startTrialIfNeeded]); this
  /// only reads the timer.
  /// Pass [licensed] when the caller already evaluated the
  /// license (main.dart _check does), so the license + device id
  /// are not checked twice per start (L7).
  static Future<bool> isTrialActive({bool? licensed}) async {
    final isLicensed =
        licensed ?? await LicenseService().hasValidLicense();
    if (isLicensed) return false;
    return await trialRemainingSeconds() > 0;
  }
}
