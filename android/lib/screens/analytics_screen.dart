import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/api_client.dart';
import '../services/data_usage_service.dart';
import '../services/provider_urls.dart';
import 'purple_style.dart';

/// Analytics screen — real numbers only, computed from the local
/// accounts and conferences. No hardcoded values: every figure is
/// a count or a percentage of the data on this device.
class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  final _api = ApiClient();
  List<AgentAccount> _accounts = [];
  List<ConferenceRoom> _conferences = [];
  Map<String, (int, int)> _usage = {};

  // ALL services (1.1.65, Aref order: «تمام سرویس ها توش
  // باشند»): the full provider catalog — WhatsApp, Telegram,
  // Rubika, Instagram, Slack and every other section — plus
  // any account slug not in the catalog. The old hardcoded
  // 7-label map hid most services from this page.
  static List<MapEntry<String, String>> _allProviderLabels(
      Map<String, int> byProvider) {
    final out = <MapEntry<String, String>>[
      for (final p in providerCatalog) MapEntry(p.slug, p.label),
    ];
    final known = {for (final p in providerCatalog) p.slug};
    if (!known.contains('generic')) {
      out.add(const MapEntry('generic', 'وب‌سایت دلخواه'));
      known.add('generic');
    }
    for (final slug in byProvider.keys) {
      if (!known.contains(slug)) out.add(MapEntry(slug, slug));
    }
    return out;
  }

  static const _stageLabels = {
    'discussion': 'در حال گفت‌وگو',
    'voting': 'رای‌گیری نقش‌ها',
    'running': 'در حال اجرا',
    'done': 'انجام شد',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await DataUsageService.sample();
    _usage = await DataUsageService.monthly();
    List<AgentAccount> accounts = [];
    List<ConferenceRoom> conferences = [];
    try {
      accounts = await _api.listAccounts();
    } catch (e) {
      debugPrint('AnalyticsScreen: accounts load failed: $e');
    }
    try {
      conferences = await _api.listConferences();
    } catch (e) {
      debugPrint('AnalyticsScreen: conferences load failed: $e');
    }
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _conferences = conferences;
      });
    }
  }

  Widget _bigCard(String label, String value, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: PurpleStyle.glass(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: PurpleStyle.accent.withOpacity(0.25),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: PurpleStyle.lavender),
            ),
            const SizedBox(height: 12),
            Text(
              label,
              style: const TextStyle(
                  color: PurpleStyle.labelText, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(
                color: PurpleStyle.titleText,
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _barRow(String label, int count, int total) {
    final frac = total == 0 ? 0.0 : count / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(color: PurpleStyle.titleText),
                ),
              ),
              Text(
                '$count',
                style: const TextStyle(
                  color: PurpleStyle.titleText,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 6,
              backgroundColor: Colors.white.withOpacity(0.12),
              valueColor: const AlwaysStoppedAnimation<Color>(
                  PurpleStyle.lavender),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalAccounts = _accounts.length;
    final totalConfs = _conferences.length;
    final doneConfs =
        _conferences.where((r) => r.stage == 'done').length;
    final successRate =
        totalConfs == 0 ? 0 : (doneConfs * 100 / totalConfs).round();

    final byProvider = <String, int>{};
    for (final a in _accounts) {
      byProvider[a.providerSlug] = (byProvider[a.providerSlug] ?? 0) + 1;
    }
    final byStage = <String, int>{};
    for (final r in _conferences) {
      byStage[r.stage] = (byStage[r.stage] ?? 0) + 1;
    }

    return Container(
      decoration: const BoxDecoration(gradient: PurpleStyle.pageGradient),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text('آمار و تحلیل'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                _bigCard('حساب‌ها', '$totalAccounts', Icons.group),
                const SizedBox(width: 12),
                _bigCard('کنفرانس‌ها', '$totalConfs', Icons.groups),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _bigCard('انجام‌شده', '$doneConfs', Icons.check_circle),
                const SizedBox(width: 12),
                _bigCard('نرخ موفقیت', '$successRate٪', Icons.analytics),
              ],
            ),
            const SizedBox(height: 24),
            PurpleStyle.sectionHeader('مصرف اینترنت ماهانه'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: PurpleStyle.glass(),
              child: _usage.isEmpty
                  ? const Text(
                      'هنوز مصرفی ثبت نشده است؛ از همین حالا شمارش شروع می‌شود. (در ویندوز شمارنده جداگانه اپ در دسترس نیست.)',
                      style: TextStyle(color: PurpleStyle.labelText),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final e in _usage.entries)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              e.key == DataUsageService.monthKey(DateTime.now())
                                  ? 'این ماه (${e.key}): ${DataUsageService.formatBytes(e.value.$1 + e.value.$2)} — دریافت ${DataUsageService.formatBytes(e.value.$1)}، ارسال ${DataUsageService.formatBytes(e.value.$2)}'
                                  : '${e.key}: ${DataUsageService.formatBytes(e.value.$1 + e.value.$2)} — دریافت ${DataUsageService.formatBytes(e.value.$1)}، ارسال ${DataUsageService.formatBytes(e.value.$2)}',
                              style: TextStyle(
                                color: PurpleStyle.labelText,
                                fontWeight: e.key ==
                                        DataUsageService.monthKey(
                                            DateTime.now())
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 24),
            PurpleStyle.sectionHeader('حساب‌ها بر اساس سرویس'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: PurpleStyle.glass(),
              child: Column(
                children: [
                  for (final e in _allProviderLabels(byProvider))
                    _barRow(
                      e.value,
                      byProvider[e.key] ?? 0,
                      totalAccounts,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            PurpleStyle.sectionHeader('کنفرانس‌ها بر اساس مرحله'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: PurpleStyle.glass(),
              child: totalConfs == 0
                  ? const Text(
                      'کنفرانسی ساخته نشده است.',
                      style:
                          TextStyle(color: PurpleStyle.labelText),
                    )
                  : Column(
                      children: [
                        for (final e in _stageLabels.entries)
                          _barRow(
                            e.value,
                            byStage[e.key] ?? 0,
                            totalConfs,
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 16),
            const Text(
              'همه اعداد از داده‌های همین دستگاه محاسبه می‌شوند.',
              style: TextStyle(
                  color: PurpleStyle.faintText, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
