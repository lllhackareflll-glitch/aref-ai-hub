import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Daily council usage counting — how many council sessions this
/// device has started today.
///
/// The count lives in encrypted secure storage as a (local date,
/// count) pair: `turkbot_council_usage_date` (yyyy-MM-dd, device
/// local date) and `turkbot_council_usage_count`. The date is local
/// so the day resets at the device's local midnight — the same
/// convention the free-plan trial uses.
///
/// Rules (enforced by the callers, counted here):
/// - The count is incremented ONLY when a backend session was
///   actually created (HTTP 201 from POST /council/sessions).
///   Creating a local session, or a failed start, never consumes
///   quota.
/// - A new local day starts at 0 automatically: any read whose
///   stored date is not today behaves as 0, and the next write
///   starts a fresh day.
/// - All methods never throw: a storage failure reads as "0 used"
///   and a failed write is swallowed (the count is best-effort
///   offline state, like the trial window). Note the trade-off: if
///   secure storage is unreadable, the limit cannot be enforced
///   for that read — the app never hard-locks the user over a
///   storage error.
class CouncilUsageService {
  static const _dateKey = 'turkbot_council_usage_date';
  static const _countKey = 'turkbot_council_usage_count';
  static const _storage = FlutterSecureStorage();

  /// Today's local date as yyyy-MM-dd.
  static String todayKey([DateTime? now]) {
    final d = now ?? DateTime.now();
    String p(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${p(d.month)}-${p(d.day)}';
  }

  /// Sessions started today (0 when the stored day is not today
  /// or when nothing was ever recorded). Never throws.
  Future<int> usedToday() async {
    try {
      final date = await _storage.read(key: _dateKey);
      if (date != todayKey()) return 0;
      final raw = await _storage.read(key: _countKey);
      return int.tryParse(raw ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Sessions left today for a plan with [dailyLimit] sessions/day.
  /// Never below 0. Never throws.
  Future<int> remainingToday(int dailyLimit) async {
    if (dailyLimit <= 0) return 0;
    final used = await usedToday();
    final left = dailyLimit - used;
    return left < 0 ? 0 : left;
  }

  /// True when at least one more session may be started today
  /// under a plan with [dailyLimit] sessions/day. Never throws.
  Future<bool> canCreateToday(int dailyLimit) async {
    if (dailyLimit <= 0) return false;
    return await remainingToday(dailyLimit) > 0;
  }

  /// Records one started session. Call ONLY after the backend
  /// answered 201 for POST /council/sessions. A new local day
  /// starts at 1. Never throws.
  Future<void> recordSessionCreated() async {
    try {
      final today = todayKey();
      final date = await _storage.read(key: _dateKey);
      if (date != today) {
        await _storage.write(key: _dateKey, value: today);
        await _storage.write(key: _countKey, value: '1');
        return;
      }
      final raw = await _storage.read(key: _countKey);
      final count = int.tryParse(raw ?? '') ?? 0;
      await _storage.write(key: _countKey, value: '${count + 1}');
    } catch (_) {
      // Usage counting is best-effort; a storage failure must
      // never crash session creation.
    }
  }

  /// Clears the stored usage (used when the user signs out of the
  /// council or switches code; a fresh day starts at 0 anyway).
  Future<void> clear() async {
    try {
      await _storage.delete(key: _dateKey);
      await _storage.delete(key: _countKey);
    } catch (_) {
      // Best-effort.
    }
  }
}
