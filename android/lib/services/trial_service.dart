import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_id_service.dart';
import 'license_service.dart';
import 'notification_service.dart';

/// Daily free plan: 30 minutes of free use every day, with a
/// countdown.
///
/// Without a license, the user gets 30 minutes (1800 seconds)
/// of free use per calendar day (local date), on the phone and
/// on the computer. The 30 minutes are a WALL-CLOCK window: the
/// countdown starts the first time the app is opened without a
/// license today and keeps running even if the app is closed or
/// the user leaves — exiting does NOT pause it, and coming back
/// finds the time already spent. At midnight local time the
/// counter resets and a fresh 30 minutes begin. When today's
/// 30 minutes are used up, the app locks until tomorrow — or
/// until a license (from the Telegram bot VPN5G_IRBOT) is bought
/// for unlimited use — and the user is notified (in-app
/// notification + a message on the license screen) when the
/// free plan comes back (midnight).
///
/// The window start is stored per day (`turkbot_trial_window_
/// date` + `turkbot_trial_window_start`): at midnight local time
/// a new window begins. A purely local record CAN be erased by
/// clearing app data; that only resets the free plan on this
/// device, it never creates a license. Licenses remain
/// device-bound and are issued by the bot, which records the
/// device ID (deep link `https://t.me/VPN5G_IRBOT?start=<id>`)
/// — the bot is the authority for licenses, not for the daily
/// free plan.
///
/// Device ID: Android uses the Android ID
/// (`AndroidDeviceInfo.id`); Windows uses the machine device ID
/// (`WindowsDeviceInfo.deviceId`). Both are stable per device and
/// survive clearing app data (they are system/hardware IDs, not
/// app data). If the platform ID is unavailable, DeviceIdService
/// falls back to a UUID generated once and stored in secure
/// storage — weaker (lost on full app-data clear), but never ''.
/// See DeviceIdService (SHARED D).
class TrialService {
  static const _trialStartKey = 'turkbot_trial_start';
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

  /// Stable per-device identifier — the same id LicenseService
  /// uses. Delegates to DeviceIdService (SHARED D): hardware id
  /// first (Android ID / Windows deviceId, survives clearing app
  /// data), then a once-generated UUID persisted in secure storage.
  /// Never returns ''.
  static Future<String> getDeviceId({bool forceRefresh = false}) =>
      DeviceIdService.getDeviceId(forceRefresh: forceRefresh);

  /// Record the free-plan start time, only the first time. Does
  /// nothing when a start time is already recorded (so the plan
  /// never restarts on app relaunch). The device id is always
  /// available now (DeviceIdService never returns ''), so the
  /// trial always starts on first use without a license.
  /// Also starts TODAY's 30-minute wall-clock window (see
  /// [_startWindowIfNeeded]): the countdown runs from the first
  /// open of the day, even if the app is closed afterwards.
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
    await _startWindowIfNeeded();
  }

  /// Today's wall-clock window: the 30 minutes run from the
  /// first open of the day. Stored as an ISO UTC timestamp
  /// plus the local date it belongs to, so a new day starts a
  /// fresh window (and a stale window from yesterday is ignored).
  static const _windowStartKey = 'turkbot_trial_window_start';
  static const _windowDateKey = 'turkbot_trial_window_date';

  /// Start today's window if there is none yet. Never throws.
  static Future<void> _startWindowIfNeeded() async {
    try {
      final date = await _storage.read(key: _windowDateKey);
      if (date == _todayString()) return;
      final now = DateTime.now();
      await _storage.write(
          key: _windowStartKey, value: now.toUtc().toIso8601String());
      await _storage.write(key: _windowDateKey, value: _todayString());
    } catch (_) {}
  }

  /// When today's wall-clock window started (null = not started
  /// yet today). Never throws.
  static Future<DateTime?> _windowStart() async {
    try {
      final date = await _storage.read(key: _windowDateKey);
      if (date != _todayString()) return null;
      final raw = await _storage.read(key: _windowStartKey);
      if (raw == null || raw.isEmpty) return null;
      return DateTime.tryParse(raw);
    } catch (_) {
      return null;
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
  /// today's window has not started yet; 0 when today's 30
  /// minutes are used up. WALL-CLOCK: the countdown runs from
  /// the first open of the day and keeps running while the app
  /// is closed — exiting does NOT pause it. The foreground
  /// accumulator ([usedSeconds]) is kept as a floor, so a user
  /// who already used time under the old counting never gains
  /// extra minutes from the switch: consumed is the larger of
  /// the wall-clock elapsed and the foreground seconds used.
  static Future<int> trialRemainingSeconds() async {
    final used = await usedSeconds();
    final start = await _windowStart();
    var consumed = used;
    if (start != null) {
      final elapsed =
          DateTime.now().difference(start.toLocal()).inSeconds;
      if (elapsed > consumed) consumed = elapsed;
    }
    if (consumed < 0) consumed = 0;
    final remaining = trialDuration.inSeconds - consumed;
    return remaining > 0 ? remaining : 0;
  }

  /// When the free plan comes back: next local midnight. The
  /// user is told this when the plan ends (notification +
  /// license screen), so they know exactly when the next
  /// 30 minutes arrive.
  static DateTime nextMidnight() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + 1);
  }

  /// Persian label for the wait until the free plan returns,
  /// e.g. "۷ ساعت و ۱۲ دقیقه دیگه" or "فردا ساعت ۱۲ شب".
  /// Never throws.
  static String timeUntilMidnightLabel() {
    try {
      final diff = nextMidnight().difference(DateTime.now());
      final hours = diff.inHours;
      final minutes = diff.inMinutes % 60;
      if (hours <= 0) return 'چند دقیقه دیگه';
      if (minutes <= 0) return '$hours ساعت دیگه';
      return '$hours ساعت و $minutes دقیقه دیگه';
    } catch (_) {
      return 'فردا ساعت ۱۲ شب';
    }
  }

  /// Notify the user (once per day) that today's free plan
  /// ended and when it comes back. Writes one in-app
  /// notification (account 'system', shown under TurkBot in
  /// the notification center; tapping it opens the license
  /// screen) and remembers today's date so the same day never
  /// notifies twice. Never throws.
  static const _endedNotifiedKey = 'turkbot_trial_ended_notified';
  /// Account id/name for the "free plan ended" notification,
  /// public so the notifications screen can route a tap on it
  /// to the license screen instead of an account chat.
  static const endedNotificationAccountId = 'system';
  static const endedNotificationAccountName = 'TurkBot';

  static Future<void> recordTrialEndedNotification() async {
    try {
      final today = _todayString();
      final done = await _storage.read(key: _endedNotifiedKey);
      if (done == today) return;
      final label = timeUntilMidnightLabel();
      await NotificationService().add(AppNotification(
        id: 'trial-ended-$today',
        accountId: endedNotificationAccountId,
        accountName: endedNotificationAccountName,
        body:
            'پلن رایگان امروز تموم شد — $label (فردا ساعت ۱۲ شب) ۳۰ دقیقه تازه می‌گیری. برای استفاده نامحدود لایسنس بگیر.',
        createdAt: DateTime.now(),
      ));
      await _storage.write(key: _endedNotifiedKey, value: today);
    } catch (_) {}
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
