import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'license_service.dart';

/// 5-minute free trial, one per device.
///
/// A new user gets 5 minutes (300 seconds) of free use, on the
/// phone and on the computer, from the FIRST launch without a
/// license. After the 5 minutes the app locks and a license (from
/// the Telegram bot VPN5G_IRBOT) is required to continue.
///
/// How "one per device" works — two layers:
/// 1. APP (local timer): the trial start time is recorded in
///    secure storage the first time the app runs without a
///    license (`turkbot_trial_start`). The timer runs from that
///    moment and does not reset on app restart. It is 5 minutes
///    from first launch, not 5 minutes per session.
/// 2. BOT (authority): the app passes its stable device ID to
///    the bot (deep link `https://t.me/VPN5G_IRBOT?start=<id>`).
///    The bot records the device ID (and IP) and refuses a second
///    free trial / free license for the same device. The bot is
///    the real enforcement: a purely local record CAN be erased
///    by clearing app data, so the bot must record the device ID
///    when a trial/license is requested and refuse duplicates.
///
/// Device ID: Android uses the Android ID
/// (`AndroidDeviceInfo.id`); Windows uses the machine device ID
/// (`WindowsDeviceInfo.deviceId`). Both are stable per device and
/// survive clearing app data (they are system/hardware IDs, not
/// app data). If the platform ID is unavailable, the app falls
/// back to a random UUID stored in secure storage — that fallback
/// does NOT survive clearing app data, so it is only a last
/// resort (see the comment in [getDeviceId]).
class TrialService {
  static const _trialStartKey = 'turkbot_trial_start';
  static const _deviceIdKey = 'turkbot_device_id';
  static const _storage = FlutterSecureStorage();

  /// Free trial length: 5 minutes.
  static const Duration trialDuration = Duration(minutes: 5);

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

  /// Record the trial start time, only the first time. Does
  /// nothing when a start time is already recorded (so the trial
  /// never restarts on app relaunch).
  static Future<void> startTrialIfNeeded() async {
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

  /// Seconds of trial remaining. Full 300 when the trial has never
  /// been started (it is still available); 0 when it expired.
  static Future<int> trialRemainingSeconds() async {
    final start = await _trialStart();
    if (start == null) return trialDuration.inSeconds;
    final elapsed = DateTime.now().toUtc().difference(start).inSeconds;
    final remaining = trialDuration.inSeconds - elapsed;
    return remaining > 0 ? remaining : 0;
  }

  /// True when a trial start was ever recorded (the free trial
  /// has been used, even if it has since expired).
  static Future<bool> hasUsedTrial() async {
    final start = await _trialStart();
    return start != null;
  }

  /// True when the user has NO valid license AND the 5-minute
  /// trial still has time left. The trial is started on first
  /// launch (see [startTrialIfNeeded]); this only reads the timer.
  static Future<bool> isTrialActive() async {
    final licensed = await LicenseService().hasValidLicense();
    if (licensed) return false;
    return await trialRemainingSeconds() > 0;
  }
}
