import '../services/license_service.dart';
import 'council_code_service.dart';
import 'council_plans.dart';
import 'council_usage_service.dart';

/// Council access entitlement — the single place that answers
/// "may this device use the council right now, and how many
/// sessions are left today?". The council home screen and the
/// session room both ask here; neither re-implements the rules.
///
/// Entitlement order (first match wins):
/// 1. A valid, unexpired council code (CB-…) — daily limit = the
///    code's plan (1 / 3 / 5 / 10 sessions per day).
/// 2. An active TurkBot licence (TB-…) — 1 council session/day,
///    no council code needed. A licence buyer keeps this even
///    after a council code expires.
/// 3. Otherwise — no council access (the free plan cannot use the
///    council at all).
///
/// The daily limit is enforced against [CouncilUsageService]: the
/// count only grows when a backend session was actually created
/// (HTTP 201), and it resets at local midnight.
class CouncilAccess {
  /// 'councilCode' | 'licence' | 'none'.
  final String kind;

  /// Sessions allowed per day under this entitlement (0 = none).
  final int dailyLimit;

  /// Sessions already started today.
  final int sessionsUsedToday;

  /// Sessions left today (dailyLimit - used, never below 0).
  final int sessionsLeftToday;

  /// Expiry of the entitlement (council code or licence), or null.
  final DateTime? expiry;

  /// Council plan code ('1' | '3' | '5' | '10') for a council
  /// code, or 'licence' for the licence entitlement, else null.
  final String? planCode;

  const CouncilAccess({
    required this.kind,
    required this.dailyLimit,
    required this.sessionsUsedToday,
    required this.sessionsLeftToday,
    this.expiry,
    this.planCode,
  });

  /// True when the device holds any council entitlement.
  bool get hasAccess => kind != 'none';

  /// True when a new session may be started right now:
  /// entitled AND today's quota not yet used up.
  bool get canStartSession => hasAccess && sessionsLeftToday > 0;

  /// Persian label for the entitlement, e.g. 'پلن شورا: ۳ جلسه
  /// در روز' or 'لایسنس TurkBot: ۱ جلسه در روز'.
  String get planLabel {
    switch (kind) {
      case 'councilCode':
        return 'پلن شورا: ${CouncilPlans.planDisplayName(planCode ?? '')}';
      case 'licence':
        return 'لایسنس TurkBot: ۱ جلسه در روز';
      default:
        return 'بدون دسترسی به شورا';
    }
  }

  /// Persian message explaining why a session cannot start right
  /// now (empty string when [canStartSession] is true).
  String get blockMessage {
    if (!hasAccess) {
      return 'برای استفاده از شورا باید کد فعال‌سازی شورا را وارد کنید یا لایسنس فعال TurkBot داشته باشید. پلن رایگان به شورا دسترسی ندارد.';
    }
    if (sessionsLeftToday <= 0) {
      return 'سهمیه امروز شورا تمام شد — ${CouncilPlans.sessionsLabel(dailyLimit)} در روز. فردا ساعت ۱۲ شب سهمیه تازه می‌گیرید.';
    }
    return '';
  }

  /// Resolves the current entitlement. Never throws: a storage
  /// failure reads as "no access" (the UI then shows the
  /// activation screen instead of crashing).
  static Future<CouncilAccess> resolve() async {
    final usage = CouncilUsageService();
    try {
      final code = await CouncilCodeService().storedCode();
      if (code != null && code.valid && !code.expired) {
        final used = await usage.usedToday();
        final limit = code.sessionsPerDay;
        final left = limit - used;
        return CouncilAccess(
          kind: 'councilCode',
          dailyLimit: limit,
          sessionsUsedToday: used,
          sessionsLeftToday: left < 0 ? 0 : left,
          expiry: code.expiry,
          planCode: code.plan,
        );
      }
      final licence = await LicenseService().storedLicense();
      if (licence != null && licence.valid && !licence.expired) {
        final used = await usage.usedToday();
        const limit = 1;
        final left = limit - used;
        return CouncilAccess(
          kind: 'licence',
          dailyLimit: limit,
          sessionsUsedToday: used,
          sessionsLeftToday: left < 0 ? 0 : left,
          expiry: licence.expiry,
          planCode: 'licence',
        );
      }
    } catch (_) {
      // Fall through to "none" — never crash the council menu.
    }
    return const CouncilAccess(
      kind: 'none',
      dailyLimit: 0,
      sessionsUsedToday: 0,
      sessionsLeftToday: 0,
    );
  }
}
