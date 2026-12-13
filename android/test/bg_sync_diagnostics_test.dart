import 'package:aref_ai_hub/services/bg_sync_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1.1.63 self-reporting diagnostics: the status lines the
/// user sees in Settings and the alert throttle that keeps a
/// logged-out account from spamming while still telling the
/// user exactly why capture cannot work.
void main() {
  test('logged-out status tells the user what to do', () {
    const s = BgAccountStatus(
      accountId: 'a1',
      accountName: 'واتساپ',
      providerSlug: 'whatsapp',
      state: 'logged-out',
    );
    expect(s.summaryFa, contains('لاگین نیست'));
    expect(s.summaryFa, contains('واتساپ'));
  });

  test('watching status shows last probe time', () {
    final s = BgAccountStatus(
      accountId: 'a1',
      accountName: 'واتساپ',
      providerSlug: 'whatsapp',
      state: 'watching',
      lastProbeAt: DateTime(2026, 12, 13, 13, 40, 5),
    );
    expect(s.summaryFa, contains('در حال پایش'));
    expect(s.summaryFa, contains('13:40:05'));
  });

  test('alert throttle: first due, inside gap not, after gap due', () {
    final now = DateTime(2026, 12, 13, 13, 40);
    expect(
        BgSyncDiagnostics.alertDue(null, now, const Duration(hours: 6)),
        isTrue);
    expect(
        BgSyncDiagnostics.alertDue(now.subtract(const Duration(hours: 1)),
            now, const Duration(hours: 6)),
        isFalse);
    expect(
        BgSyncDiagnostics.alertDue(now.subtract(const Duration(hours: 7)),
            now, const Duration(hours: 6)),
        isTrue);
  });
}
