import 'package:flutter/material.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/bg_sync_diagnostics.dart';
import '../widgets/background_sync_host.dart';
import 'analytics_screen.dart';
import 'apps_screen.dart';
import 'automations_screen.dart';
import 'backup_screen.dart';
import 'geo_settings_screen.dart';
import 'guide_screen.dart';
import 'license_screen.dart';
import 'notes_screen.dart';
import 'notifications_screen.dart';
import 'permissions_screen.dart';
import 'profile_browser_screen.dart';
import 'settings_screen.dart';
import 'support_screen.dart';

/// Home button (1.1.65, Aref order 2026-12-13 17:04): a home
/// icon at the top of every section. Tapping it opens this
/// home page ON TOP of the current section — the section
/// underneath stays alive with its state (WebView, chat,
/// scroll) untouched; back returns to exactly where the user
/// was. From home the user can switch to another app/section.
/// Home also lists currently active apps: sections open in
/// the foreground + background-syncing accounts with their
/// live status (watching / logged-out / unread count).
class HomeButton extends StatelessWidget {
  const HomeButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.home),
      tooltip: 'خانه (بدون بستن این بخش)',
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const HomeOverlayScreen()),
      ),
    );
  }
}

class HomeOverlayScreen extends StatefulWidget {
  const HomeOverlayScreen({super.key});

  @override
  State<HomeOverlayScreen> createState() => _HomeOverlayScreenState();
}

class _HomeOverlayScreenState extends State<HomeOverlayScreen> {
  List<AgentAccount> _accounts = const [];

  @override
  void initState() {
    super.initState();
    ApiClient().listAccounts().then((a) {
      if (mounted) setState(() => _accounts = a);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'برگشت به بخش قبلی (زنده مانده)',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: const Text('خانه TurkBot'),
        ),
        body: ValueListenableBuilder<List<BgAccountStatus>>(
          valueListenable: BgSyncDiagnostics.statuses,
          builder: (context, statuses, _) {
            final byId = {for (final s in statuses) s.accountId: s};
            final active = _accounts.where((a) {
              final s = byId[a.id];
              return BackgroundSyncHost.foregroundAccounts.contains(a.id) ||
                  (s != null &&
                      (s.state == 'watching' ||
                          s.state == 'suspended-foreground'));
            }).toList();
            final rest =
                _accounts.where((a) => !active.contains(a)).toList();
            Widget tile(AgentAccount a) {
              final s = byId[a.id];
              final open =
                  BackgroundSyncHost.foregroundAccounts.contains(a.id);
              return ListTile(
                leading: Icon(
                  open ? Icons.open_in_browser : Icons.apps,
                  color: open ? Colors.greenAccent : null,
                ),
                title: Text(a.displayName.trim().isEmpty
                    ? a.providerSlug
                    : a.displayName),
                subtitle: Text(open
                    ? 'همین حالا باز است (زنده)'
                    : (s?.summaryFa ?? a.status)),
                trailing: (s != null && s.unreadCount > 0)
                    ? Badge(label: Text('${s.unreadCount}'))
                    : null,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProfileBrowserScreen(account: a),
                  ),
                ),
              );
            }

            // Simple home menu (Aref 2026-12-13): every section
            // one tap from home, no complexity.
            final sections = <(IconData, String, Widget)>[
              (Icons.apps, 'اپ‌ها و وب‌ها', const AppsScreen()),
              (Icons.notifications, 'اعلان‌ها',
                  const NotificationsScreen()),
              (Icons.card_membership, 'لایسنس و پلن',
                  LicenseScreen(onActivated: () {})),
              (Icons.settings, 'تنظیمات', const SettingsScreen()),
              (Icons.public, 'فیلترشکن و لوکیشن',
                  const GeoSettingsScreen()),
              (Icons.bar_chart, 'آمار', const AnalyticsScreen()),
              (Icons.note_alt, 'یادداشت‌ها', const NotesScreen()),
              (Icons.smart_toy, 'اتوماسیون',
                  const AutomationsScreen()),
              (Icons.backup, 'پشتیبان‌گیری', const BackupScreen()),
              (Icons.lock, 'دسترسی‌ها', const PermissionsScreen()),
              (Icons.help, 'راهنما', const GuideScreen()),
              (Icons.support_agent, 'پشتیبانی',
                  const SupportScreen()),
            ];
            return ListView(
              children: [
                const ListTile(
                  title: Text('منوی خانه — همه بخش‌ها',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('هر بخش با یک ضربه باز می‌شود.'),
                ),
                GridView.count(
                  crossAxisCount: 4,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    for (final (icon, label, page) in sections)
                      InkWell(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => page),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(icon, size: 30),
                            const SizedBox(height: 4),
                            Text(label,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 11)),
                          ],
                        ),
                      ),
                  ],
                ),
                const Divider(),
                const ListTile(
                  title: Text('اپ‌های فعال',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                      'بخش قبلی‌ات زیر این صفحه زنده مانده؛ با دکمه برگشت همان‌جا برمی‌گردی.'),
                ),
                if (active.isEmpty)
                  const ListTile(title: Text('اپ فعالی نیست.')),
                ...active.map(tile),
                const Divider(),
                const ListTile(
                  title: Text('همه اپ‌ها و ایجنت‌ها',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                ...rest.map(tile),
              ],
            );
          },
        ),
      ),
    );
  }
}
