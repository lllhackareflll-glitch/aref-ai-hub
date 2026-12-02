import 'package:aref_ai_hub/council/council_plans.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('council plans (paid tiers, approved 2026-12-02)', () {
    test('plan order is 1, 3, 5, 10 sessions/day', () {
      expect(CouncilPlans.planOrder, ['1', '3', '5', '10']);
    });

    test('fallback prices are the approved monthly prices', () {
      expect(CouncilPlans.fallback['1']!.priceText, '۵۰۰٬۰۰۰ تومان');
      expect(CouncilPlans.fallback['3']!.priceText, '۱٬۰۰۰٬۰۰۰ تومان');
      expect(CouncilPlans.fallback['5']!.priceText, '۱٬۵۰۰٬۰۰۰ تومان');
      expect(CouncilPlans.fallback['10']!.priceText, '۲٬۵۰۰٬۰۰۰ تومان');
    });

    test('every plan is monthly (30 days) and its code is its daily limit',
        () {
      for (final code in CouncilPlans.planOrder) {
        final plan = CouncilPlans.fallback[code]!;
        expect(plan.durationDays, 30);
        expect(plan.sessionsPerDay, int.parse(code));
        expect(plan.code, code);
      }
    });

    test('display names use Persian digits', () {
      expect(CouncilPlans.planDisplayName('1'), '۱ جلسه در روز');
      expect(CouncilPlans.planDisplayName('3'), '۳ جلسه در روز');
      expect(CouncilPlans.planDisplayName('5'), '۵ جلسه در روز');
      expect(CouncilPlans.planDisplayName('10'), '۱۰ جلسه در روز');
      expect(CouncilPlans.planDisplayName('99'), 'نامشخص');
      expect(CouncilPlans.sessionsPerDay('99'), 0);
      expect(CouncilPlans.isKnownPlan('5'), isTrue);
      expect(CouncilPlans.isKnownPlan('2'), isFalse);
      expect(CouncilPlans.sessionsLabel(3), '۳ جلسه');
    });

    test('fromJson parses the council_plans.json entry shape', () {
      final plan = CouncilPlan.fromJson('3', {
        'sessions_per_day': 3,
        'price': '۱٬۰۰۰٬۰۰۰ تومان',
        'duration_days': 30,
      });
      expect(plan, isNotNull);
      expect(plan!.code, '3');
      expect(plan.sessionsPerDay, 3);
      expect(plan.priceText, '۱٬۰۰۰٬۰۰۰ تومان');
      expect(plan.durationDays, 30);
    });

    test('fromJson rejects unusable entries (caller falls back)', () {
      expect(CouncilPlan.fromJson('3', null), isNull);
      expect(CouncilPlan.fromJson('3', 'nope'), isNull);
      expect(
          CouncilPlan.fromJson('3', {
            'sessions_per_day': 0,
            'price': '۱٬۰۰۰٬۰۰۰ تومان',
            'duration_days': 30,
          }),
          isNull);
      expect(
          CouncilPlan.fromJson('3', {
            'sessions_per_day': 3,
            'price': '',
            'duration_days': 30,
          }),
          isNull);
      expect(
          CouncilPlan.fromJson('3', {
            'sessions_per_day': 3,
            'price': '۱٬۰۰۰٬۰۰۰ تومان',
            'duration_days': 0,
          }),
          isNull);
    });
  });
}
