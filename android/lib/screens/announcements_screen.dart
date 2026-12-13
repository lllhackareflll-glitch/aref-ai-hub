import 'package:flutter/material.dart';
import '../widgets/loading_page.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/remote_config_service.dart';
import 'purple_style.dart';

/// Announcements: the one active message from the team (the bot),
/// fetched from announcements.json. When there is no active
/// announcement — or the fetch fails — the screen says so
/// honestly; it never invents a message.
class AnnouncementsScreen extends StatefulWidget {
  const AnnouncementsScreen({super.key});

  @override
  State<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AnnouncementsScreenState extends State<AnnouncementsScreen> {
  static const _storage = FlutterSecureStorage();
  static const _dismissedKey = 'turkbot_announcement_dismissed';

  Announcement? _announcement;
  bool _loading = true;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch({bool force = false}) async {
    if (mounted) {
      setState(() {
        _loading = true;
        _dismissed = false;
      });
    }
    Announcement? announcement;
    try {
      // Finding 53: the manual refresh forces a live fetch
      // (RemoteConfigService.refresh), bypassing the 1h cache.
      announcement = force
          ? await RemoteConfigService.refresh(force: true)
          : await RemoteConfigService.fetchAnnouncement();
    } catch (_) {
      announcement = null;
    }
    var dismissedId = '';
    try {
      dismissedId =
          await _storage.read(key: _dismissedKey) ?? '';
    } catch (_) {}
    if (mounted) {
      setState(() {
        _announcement = announcement;
        _dismissed = announcement != null &&
            dismissedId.isNotEmpty &&
            dismissedId == announcement.id;
        _loading = false;
      });
    }
  }

  Future<void> _dismiss() async {
    final a = _announcement;
    if (a == null) return;
    try {
      await _storage.write(key: _dismissedKey, value: a.id);
    } catch (_) {}
    if (mounted) {
      setState(() => _dismissed = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اعلان رد شد.')),
      );
    }
  }

  Future<void> _openLink(String link) async {
    final uri = Uri.tryParse(link);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  String _formatDate(String date) {
    if (date.isEmpty) return '';
    final t = DateTime.tryParse(date);
    if (t == null) return date;
    final m = t.month.toString().padLeft(2, '0');
    final d = t.day.toString().padLeft(2, '0');
    return '${t.year}/$m/$d';
  }

  /// Finding 53: "آخرین به‌روزرسانی" timestamp (local time).
  String _formatUpdated(DateTime t) {
    final m = t.month.toString().padLeft(2, '0');
    final d = t.day.toString().padLeft(2, '0');
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '${t.year}/$m/$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final a = _announcement;
    final showCard = a != null && !_dismissed;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: PurpleStyle.bgTop,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('اعلان‌ها'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'بررسی دوباره',
              onPressed:
                  _loading ? null : () => _fetch(force: true),
            ),
          ],
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: _loading
              ? const Center(child: TurkLoading())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    // Finding 53: when the announcement was last
                    // refreshed (live or cached).
                    if (RemoteConfigService.lastAnnouncementUpdated !=
                        null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'آخرین به‌روزرسانی: ${_formatUpdated(RemoteConfigService.lastAnnouncementUpdated!)}',
                          style: const TextStyle(
                              color: PurpleStyle.labelText, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    if (showCard) ...[
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topRight,
                            end: Alignment.bottomLeft,
                            colors: [
                              Color(0xFF8B5CF6),
                              Color(0xFF6D28D9),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(
                              PurpleStyle.cardRadius),
                          border: Border.all(
                            color: PurpleStyle.warnAmber.withOpacity(0.5),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.campaign,
                                  color: PurpleStyle.warnAmber,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    a.title,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (a.date.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                _formatDate(a.date),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                            if (a.body.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Text(
                                a.body,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ] else
                      Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 32, horizontal: 20),
                        decoration: PurpleStyle.glass(),
                        child: const Center(
                          child: Text(
                            'اعلان فعالی نیست.',
                            style:
                                TextStyle(color: PurpleStyle.labelText),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    const Text(
                      'اعلان‌ها را ربات تلگرام منتشر می‌کند و از فایل announcements.json خوانده می‌شوند.',
                      style: TextStyle(
                        color: PurpleStyle.labelText,
                        fontSize: 13,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    PurpleStyle.developerCredit(),
                  ],
                ),
        ),
        bottomNavigationBar: showCard
            ? SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  color: PurpleStyle.bgBottom,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (a.link.trim().isNotEmpty)
                        FilledButton(
                          onPressed: () => _openLink(a.link),
                          style: FilledButton.styleFrom(
                            backgroundColor: PurpleStyle.warnAmber,
                            foregroundColor: PurpleStyle.bgMid,
                            padding: const EdgeInsets.symmetric(
                                vertical: 14),
                          ),
                          child: const Text('باز کردن لینک'),
                        ),
                      if (a.link.trim().isNotEmpty)
                        const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: _dismiss,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: PurpleStyle.lavender,
                          side: BorderSide(
                            color: PurpleStyle.lavender.withOpacity(0.6),
                          ),
                          padding: const EdgeInsets.symmetric(
                              vertical: 14),
                        ),
                        child: const Text('رد کردن'),
                      ),
                    ],
                  ),
                ),
              )
            : null,
      ),
    );
  }
}
