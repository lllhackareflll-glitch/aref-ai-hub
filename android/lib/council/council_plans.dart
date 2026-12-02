import '../services/safe_decode.dart';

/// Monthly council plans — the PAID council tiers.
///
/// A council plan is a 30-day subscription that allows a fixed
/// number of council sessions per day (reset at local midnight).
/// The plan code IS the daily session limit: '1' = 1 session/day,
/// '3' = 3/day, '5' = 5/day, '10' = 10/day. The same code is the
/// plan digit inside a council activation code (CB-XXXX-XXXX-XXXX),
/// so the bot and the app agree on the tier from one digit.
///
/// Prices are approved by the user (2026-12-02, Toman, monthly):
/// 1/day = ۵۰۰٬۰۰۰ · 3/day = ۱٬۰۰۰٬۰۰۰ · 5/day = ۱٬۵۰۰٬۰۰۰ ·
/// 10/day = ۲٬۵۰۰٬۰۰۰. They are readable online from
/// council_plans.json in the public turkbot-config repo (see
/// [RemoteConfigService.fetchCouncilPlans]) so the user can change
/// them from the bot without an app rebuild; [fallback] below is
/// the hardcoded copy used whenever the online fetch fails.
class CouncilPlan {
  /// Plan code — also the daily session limit ('1' | '3' | '5' | '10').
  final String code;

  /// Council sessions allowed per day on this plan.
  final int sessionsPerDay;

  /// Price text as shown in the app (e.g. '۵۰۰٬۰۰۰ تومان').
  final String priceText;

  /// Subscription length in days (30 = monthly, all plans).
  final int durationDays;

  const CouncilPlan({
    required this.code,
    required this.sessionsPerDay,
    required this.priceText,
    required this.durationDays,
  });

  /// Parses one plan entry of council_plans.json:
  /// `{code: {"sessions_per_day": 3, "price": "…", "duration_days": 30}}`.
  /// Returns null when the entry is unusable (caller falls back).
  static CouncilPlan? fromJson(String code, dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final sessions = safeInt(map['sessions_per_day'], 0);
    final price = safeStr(map['price']).trim();
    final days = safeInt(map['duration_days'], 30);
    if (sessions <= 0 || price.isEmpty || days <= 0) return null;
    return CouncilPlan(
      code: code,
      sessionsPerDay: sessions,
      priceText: price,
      durationDays: days,
    );
  }
}

/// Council plans: order, fallback prices and display names.
class CouncilPlans {
  /// Plan codes in the order the pricing table shows them.
  static const List<String> planOrder = ['1', '3', '5', '10'];

  /// Hardcoded fallback — exactly the approved prices. Used when
  /// the online fetch fails and shown while it is loading, so it
  /// must always hold the same approved prices as
  /// council_plans.json in turkbot-config.
  /// Approved 2026-12-02 (Toman, monthly, 30 days each).
  static const Map<String, CouncilPlan> fallback = {
    '1': CouncilPlan(
      code: '1',
      sessionsPerDay: 1,
      priceText: '۵۰۰٬۰۰۰ تومان',
      durationDays: 30,
    ),
    '3': CouncilPlan(
      code: '3',
      sessionsPerDay: 3,
      priceText: '۱٬۰۰۰٬۰۰۰ تومان',
      durationDays: 30,
    ),
    '5': CouncilPlan(
      code: '5',
      sessionsPerDay: 5,
      priceText: '۱٬۵۰۰٬۰۰۰ تومان',
      durationDays: 30,
    ),
    '10': CouncilPlan(
      code: '10',
      sessionsPerDay: 10,
      priceText: '۲٬۵۰۰٬۰۰۰ تومان',
      durationDays: 30,
    ),
  };

  /// Daily session limit for a plan code. 0 when unknown.
  static int sessionsPerDay(String code) =>
      fallback[code]?.sessionsPerDay ?? 0;

  /// True when [code] is a known council plan code.
  static bool isKnownPlan(String code) => fallback.containsKey(code);

  /// Renders an integer with Persian digits, like the rest of the
  /// app ('۳' not '3').
  static String faDigits(int n) {
    const latin = '0123456789';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final idx = latin.indexOf(s[i]);
      buf.write(idx < 0 ? s[i] : persian[idx]);
    }
    return buf.toString();
  }

  /// Persian display name for a plan code, e.g. '۳ جلسه در روز'.
  static String planDisplayName(String code) {
    final n = sessionsPerDay(code);
    if (n <= 0) return 'نامشخص';
    return '${faDigits(n)} جلسه در روز';
  }

  /// Persian label for a session count, e.g. '۳ جلسه'.
  static String sessionsLabel(int n) => '${faDigits(n)} جلسه';
}
