import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import '../services/profile_browser_service.dart';
import '../services/provider_urls.dart';
import '../services/remote_config_service.dart';
import '../services/settings_service.dart';
import '../services/trial_service.dart';
import 'activity_screen.dart';
import 'agents_screen.dart';
import 'analytics_screen.dart';
import 'conference_screen.dart';
import 'extensions_screen.dart';
import 'geo_settings_screen.dart';
import 'guide_screen.dart';
import 'permissions_screen.dart';
import 'profile_browser_screen.dart';
import 'purple_style.dart';
import 'settings_screen.dart';

/// TurkBot home — dark purple glassmorphism (reference design).
///
/// Home tab: 'Welcome Back, طاها', a 2x2 grid of REAL stat cards,
/// Quick Actions, and the latest 5 activity entries. The accounts
/// live on the Agents tab; conferences and settings are reached
/// from the bottom nav. All numbers are computed from the local
/// accounts + conferences — never hardcoded.
///
/// Preserved from the old dashboard: ApiClient add/edit/delete
/// account dialogs, opening an account in ProfileBrowserScreen,
/// and navigation to ConferenceListScreen, SettingsScreen,
/// ExtensionsScreen, GeoSettingsScreen and PermissionsScreen.
class DashboardScreen extends StatefulWidget {
  /// True when the user is in the 5-minute free trial (no license).
  /// The banner counts the remaining trial time down and, when it
  /// hits zero, [onTrialExpired] locks the app back to the license
  /// screen. [onGoToLicense] opens the license screen on request
  /// (trial banner tap).
  final bool trialMode;
  final VoidCallback? onTrialExpired;
  final VoidCallback? onGoToLicense;
  const DashboardScreen({
    super.key,
    this.trialMode = false,
    this.onTrialExpired,
    this.onGoToLicense,
  });
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final api = ApiClient();
  final _activity = ActivityService();
  List<AgentAccount> accounts = [];
  List<ConferenceRoom> conferences = [];
  List<ActivityEntry> activities = [];
  bool showGuide = false;

  /// Trial countdown (seconds left). Only used in trial mode.
  int _trialRemaining = TrialService.trialDuration.inSeconds;
  Timer? _trialTimer;

  /// Promo announcement from the bot (announcements.json in the
  /// repo). Null when there is none, or when the user dismissed
  /// this one (its id is stored in secure storage).
  Announcement? _announcement;
  static const _storage = FlutterSecureStorage();
  static const _dismissedKey = 'turkbot_announcement_dismissed';

  /// 0 home, 1 agents, 2 conferences (pushed), 3 activity,
  /// 4 settings (pushed).
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _loadAnnouncement();
    if (widget.trialMode) _startTrialTimer();
  }

  @override
  void dispose() {
    _trialTimer?.cancel();
    super.dispose();
  }

  /// Counts the trial down once a second. At zero the timer stops
  /// and the app locks (via [widget.onTrialExpired]).
  Future<void> _startTrialTimer() async {
    final remaining = await TrialService.trialRemainingSeconds();
    if (!mounted) return;
    setState(() => _trialRemaining = remaining);
    if (remaining <= 0) {
      widget.onTrialExpired?.call();
      return;
    }
    _trialTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final left = await TrialService.trialRemainingSeconds();
      if (!mounted) return;
      if (left <= 0) {
        _trialTimer?.cancel();
        widget.onTrialExpired?.call();
        return;
      }
      setState(() => _trialRemaining = left);
    });
  }

  String get _trialClock {
    final m = _trialRemaining ~/ 60;
    final s = _trialRemaining % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _load() async {
    List<AgentAccount> acc = [];
    List<ConferenceRoom> conf = [];
    List<ActivityEntry> act = [];
    try {
      acc = await api.listAccounts();
    } catch (_) {}
    try {
      conf = await api.listConferences();
    } catch (_) {}
    try {
      act = await _activity.list();
    } catch (_) {}
    if (mounted) {
      setState(() {
        accounts = acc;
        conferences = conf;
        activities = act;
      });
    }
  }

  /// Promo announcement from the bot (announcements.json in the
  /// repo, updated by the bot). Shown only when there is an active
  /// one AND the user has not dismissed this id. Never throws;
  /// on any failure there is simply no banner.
  Future<void> _loadAnnouncement() async {
    try {
      final a = await RemoteConfigService.fetchAnnouncement();
      if (a == null || !mounted) return;
      final dismissed = await _storage.read(key: _dismissedKey);
      if (dismissed == a.id || !mounted) return;
      setState(() => _announcement = a);
    } catch (_) {
      // No banner — the dashboard works without it.
    }
  }

  /// Dismiss the banner and remember its id, so the same
  /// announcement is not shown again.
  Future<void> _dismissAnnouncement() async {
    final a = _announcement;
    if (a != null) {
      await _storage.write(key: _dismissedKey, value: a.id);
    }
    if (mounted) setState(() => _announcement = null);
  }

  /// Tap on the banner (not the ×): open its link, if any.
  Future<void> _openAnnouncementLink() async {
    final link = _announcement?.link.trim() ?? '';
    if (link.isEmpty) return;
    await launchUrl(
      Uri.parse(link),
      mode: LaunchMode.externalApplication,
    );
  }

  // --- Real stats (computed from local data, never hardcoded) ---
  // Active Agents = accounts with status 'connected'.
  int get _activeAgents =>
      accounts.where((a) => a.status == 'connected').length;
  // Running Workflows = conferences with stage 'running'.
  int get _runningWorkflows =>
      conferences.where((r) => r.stage == 'running').length;
  // Tasks Completed = conferences with stage 'done'.
  int get _doneConferences =>
      conferences.where((r) => r.stage == 'done').length;
  // Success Rate = done / total conferences (0 when there are none).
  int get _successRate => conferences.isEmpty
      ? 0
      : (_doneConferences * 100 / conferences.length).round();

  void _openAccount(AgentAccount a) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfileBrowserScreen(account: a)),
    );
  }

  void _openAnalytics() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AnalyticsScreen()),
    ).then((_) {
      if (mounted) _load();
    });
  }

  void _onNavTap(int index) {
    if (index == 2) {
      // Conferences: push the existing list screen, restore the
      // tab and refresh when the user comes back.
      final prev = _tabIndex;
      setState(() => _tabIndex = 2);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const ConferenceListScreen()),
      ).then((_) {
        if (mounted) {
          setState(() => _tabIndex = prev);
          _load();
        }
      });
      return;
    }
    if (index == 4) {
      final prev = _tabIndex;
      setState(() => _tabIndex = 4);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SettingsScreen()),
      ).then((_) {
        if (mounted) {
          setState(() => _tabIndex = prev);
          _load();
        }
      });
      return;
    }
    setState(() => _tabIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(child: _body()),
          bottomNavigationBar: _bottomNav(),
        ),
      ),
    );
  }

  Widget _body() {
    switch (_tabIndex) {
      case 1:
        return AgentsScreen(
          onEdit: _editAccount,
          onDelete: _deleteAccount,
          onOpen: _openAccount,
          onAdd: () => _showAddAccountDialog(),
          onViewAllActivity: () => setState(() => _tabIndex = 3),
        );
      case 3:
        return const ActivityScreen();
      default:
        return _homeTab();
    }
  }

  // ---------------- Home tab (reference left screen) ----------------

  Widget _homeTab() {
    final recent = activities.take(5).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        _header(),
        if (_announcement != null) ...[
          const SizedBox(height: 12),
          _announcementBanner(),
        ],
        if (widget.trialMode) ...[
          const SizedBox(height: 12),
          _trialBanner(),
        ],
        const SizedBox(height: 20),
        if (showGuide) _guideCard(),
        Row(
          children: [
            _statCard(
              icon: Icons.group,
              label: 'ایجنت‌های فعال',
              value: '$_activeAgents',
              onSeeMore: () => setState(() => _tabIndex = 1),
            ),
            const SizedBox(width: 12),
            _statCard(
              icon: Icons.autorenew,
              label: 'کنفرانس‌های در حال اجرا',
              value: '$_runningWorkflows',
              onSeeMore: () => _onNavTap(2),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _statCard(
              icon: Icons.check_circle,
              label: 'کارهای انجام‌شده',
              value: '$_doneConferences',
              onSeeMore: () => _onNavTap(2),
            ),
            const SizedBox(width: 12),
            _statCard(
              icon: Icons.analytics,
              label: 'نرخ موفقیت',
              value: '$_successRate٪',
              onSeeMore: _openAnalytics,
            ),
          ],
        ),
        const SizedBox(height: 24),
        PurpleStyle.sectionHeader('اقدامات سریع'),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _quickAction(
                icon: Icons.person_add,
                label: 'افزودن حساب',
                onTap: _showAddAccountDialog,
              ),
              _quickAction(
                icon: Icons.language,
                label: 'افزودن وب‌سایت',
                onTap: () =>
                    _showAddAccountDialog(initialProvider: 'generic'),
              ),
              _quickAction(
                icon: Icons.groups,
                label: 'کنفرانس جدید',
                onTap: () => _onNavTap(2),
              ),
              _quickAction(
                icon: Icons.analytics,
                label: 'مشاهده آمار',
                onTap: _openAnalytics,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        PurpleStyle.sectionHeader(
          'فعالیت‌های اخیر',
          actionLabel: 'مشاهده همه',
          onAction: () => setState(() => _tabIndex = 3),
        ),
        const SizedBox(height: 12),
        if (recent.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28),
            decoration: PurpleStyle.glass(),
            child: const Center(
              child: Text(
                'هنوز فعالیتی ثبت نشده است.',
                style: TextStyle(color: PurpleStyle.labelText),
              ),
            ),
          )
        else
          for (final e in recent) _activityRow(e),
        PurpleStyle.developerCredit(),
      ],
    );
  }

  /// Promo announcement banner (from the bot). Gold/purple card
  /// with the title + body. Tapping the card opens its link (if
  /// any); the × dismisses it and remembers the id so it is not
  /// shown again. It never blocks the UI.
  Widget _announcementBanner() {
    final a = _announcement!;
    return InkWell(
      borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
      onTap: _openAnnouncementLink,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF7C4DFF), Color(0xFFB388FF)],
          ),
          borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
          border: Border.all(color: const Color(0xFFFFD54F).withOpacity(0.6)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.campaign,
                color: Color(0xFFFFD54F), size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (a.title.isNotEmpty)
                    Text(
                      a.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  if (a.body.isNotEmpty) ...[
                    if (a.title.isNotEmpty) const SizedBox(height: 2),
                    Text(
                      a.body,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _dismissAnnouncement,
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.close, color: Colors.white, size: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Trial countdown banner (trial mode only): remaining time in
  /// mm:ss + a hint to get a license. Tapping opens the license
  /// screen (via [widget.onGoToLicense]).
  Widget _trialBanner() {
    return InkWell(
      borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
      onTap: widget.onGoToLicense,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: PurpleStyle.glass(),
        child: Row(
          children: [
            const Icon(Icons.timer_outlined, color: PurpleStyle.lavender),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'استفاده رایگان — $_trialClock مانده؛ برای ادامه لایسنس بگیرید',
                style: const TextStyle(
                  color: PurpleStyle.titleText,
                  fontSize: 13,
                ),
              ),
            ),
            const Icon(Icons.chevron_left,
                color: PurpleStyle.labelText, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [PurpleStyle.accent, PurpleStyle.accentSoft],
            ),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withOpacity(0.25)),
          ),
          child: const Center(
            child: Text(
              'ط',
              style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Welcome Back,',
                style: TextStyle(
                    color: PurpleStyle.labelText, fontSize: 13),
              ),
              SizedBox(height: 2),
              Text(
                'طاها',
                style: TextStyle(
                  color: PurpleStyle.titleText,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.notifications_none,
              color: PurpleStyle.labelText),
          tooltip: 'فعالیت‌ها',
          onPressed: () => setState(() => _tabIndex = 3),
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert, color: PurpleStyle.labelText),
          tooltip: 'بیشتر',
          onSelected: (value) {
            if (value == 'extensions') {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const ExtensionsScreen()),
              );
            } else if (value == 'geo') {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const GeoSettingsScreen()),
              );
            } else if (value == 'permissions') {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const PermissionsScreen()),
              );
            } else if (value == 'guide') {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const GuideScreen()),
              );
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: 'extensions',
              child: Text('افزونه‌ها'),
            ),
            PopupMenuItem(
              value: 'geo',
              child: Text('موقعیت جغرافیایی'),
            ),
            PopupMenuItem(
              value: 'permissions',
              child: Text('مجوزهای دستگاه'),
            ),
            PopupMenuItem(
              value: 'guide',
              child: Text('راهنما'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _guideCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: PurpleStyle.glass(),
      child: const Text(
        'راهنما: ۱) با دکمه + یک حساب اضافه کنید ۲) روی حساب بزنید تا در مرورگر داخلی با پروفایل جداگانه خودش باز شود — هر حساب ورود خودش را دارد و با حساب‌های دیگر قاطی نمی‌شود ۳) دکمه خانه شما را مستقیم به میز مدیریت برمی‌گرداند ۴) در مرورگر هر حساب، از منوی «بیشتر» می‌توانید داده‌های فقط همان حساب را پاک کنید. Muse Meta API عمومی ندارد؛ ورود دستی است.',
        style: TextStyle(color: PurpleStyle.titleText, fontSize: 13),
      ),
    );
  }

  Widget _statCard({
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onSeeMore,
  }) {
    return Expanded(
      child: Container(
        decoration: PurpleStyle.glass(),
        child: InkWell(
          borderRadius:
              BorderRadius.circular(PurpleStyle.cardRadius),
          onTap: onSeeMore,
          child: Padding(
            padding: const EdgeInsets.all(16),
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
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'مشاهده بیشتر',
                          style: TextStyle(
                              color: PurpleStyle.labelText,
                              fontSize: 11),
                        ),
                        SizedBox(width: 2),
                        Icon(Icons.chevron_left,
                            color: PurpleStyle.labelText, size: 14),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _quickAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: PurpleStyle.glass(radius: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: PurpleStyle.lavender, size: 20),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  color: PurpleStyle.titleText,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _activityRow(ActivityEntry e) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: PurpleStyle.glass(radius: 16),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: PurpleStyle.accent.withOpacity(0.25),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.history,
              color: PurpleStyle.lavender, size: 20),
        ),
        title: Text(
          e.title,
          style: const TextStyle(
              color: PurpleStyle.titleText, fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          e.subtitle.isEmpty
              ? persianRelativeTime(e.time)
              : '${e.subtitle} • ${persianRelativeTime(e.time)}',
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
      ),
    );
  }

  // ---------------- Bottom navigation ----------------

  Widget _bottomNav() {
    const items = [
      (Icons.home, 'خانه'),
      (Icons.group, 'ایجنت‌ها'),
      (Icons.groups, 'کنفرانس‌ها'),
      (Icons.show_chart, 'فعالیت'),
      (Icons.settings, 'تنظیمات'),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF2A1B4A).withOpacity(0.9),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: _navItem(i, items[i].$1, items[i].$2),
            ),
        ],
      ),
    );
  }

  Widget _navItem(int index, IconData icon, String label) {
    final active = _tabIndex == index;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          icon,
          color: active ? Colors.white : PurpleStyle.labelText,
          size: 22,
        ),
        if (active) ...[
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ],
      ],
    );
    final pill = active
        ? Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: PurpleStyle.accent,
              borderRadius: BorderRadius.circular(24),
            ),
            child: content,
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: content,
          );
    return InkWell(
      onTap: () => _onNavTap(index),
      borderRadius: BorderRadius.circular(24),
      child: Center(child: pill),
    );
  }

  // ---------------- Account dialogs (preserved) ----------------

  Future<void> _editAccount(AgentAccount account) async {
    final nameController = TextEditingController(text: account.displayName);
    final urlController =
        TextEditingController(text: account.websiteUrl ?? '');
    const browsers = {
      'auto': 'خودکار (تنظیمات)',
      'chrome': 'کروم (خارجی)',
      'kiwi': 'کیوی (خارجی، افزونه‌دار)',
      'firefox': 'فایرفاکس (خارجی)',
    };
    String browser = account.browser;
    bool requireVpn = account.requireVpn;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
          title: const Text('ویرایش حساب'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'نام حساب'),
                ),
                if (account.providerSlug == 'generic') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlController,
                    decoration: const InputDecoration(
                      labelText: 'آدرس وب‌سایت',
                      hintText: 'https://example.com',
                    ),
                    textDirection: TextDirection.ltr,
                  ),
                ],
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('فقط با فیلترشکن باز شود'),
                  subtitle: const Text(
                      'اگر فیلترشکن وصل نباشد، این حساب اصلاً باز نمی‌شود تا آی‌پی و لوکیشن لو نرود.'),
                  value: requireVpn,
                  onChanged: (v) => setDialogState(() => requireVpn = v),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: browsers.containsKey(browser) ? browser : 'auto',
                  decoration: const InputDecoration(
                      labelText: 'مرورگر خارجی (برای دکمه باز کردن خارجی)'),
                  items: browsers.entries
                      .map((e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(e.value),
                          ))
                      .toList(),
                  onChanged: (v) =>
                      setDialogState(() => browser = v ?? 'auto'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'مرورگر اصلی داخل خود اپ است و هر حساب پروفایل جداگانه خودش را دارد؛ این گزینه فقط برای دکمه «باز کردن خارجی» است.',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('ذخیره'),
            ),
          ],
        ),
        ),
      ),
    );
    if (result != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('نام حساب را وارد کنید.')),
        );
      }
      return;
    }
    String? websiteUrl = account.websiteUrl;
    if (account.providerSlug == 'generic') {
      websiteUrl = urlController.text.trim();
      if (!websiteUrl.startsWith('http://') &&
          !websiteUrl.startsWith('https://')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('آدرس وب‌سایت باید با http:// یا https:// شروع شود.')),
          );
        }
        return;
      }
    }
    final updated = AgentAccount(
      id: account.id,
      providerSlug: account.providerSlug,
      displayName: name,
      status: account.status,
      region: account.region,
      lastActivityAt: account.lastActivityAt,
      websiteUrl: websiteUrl,
      browser: browser,
      requireVpn: requireVpn,
    );
    await api.updateAccount(updated);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام حساب ویرایش شد.')),
      );
    }
  }

  Future<void> _deleteAccount(AgentAccount account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف حساب'),
        content: Text('حساب «${account.displayName}» حذف شود؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await api.deleteAccount(account.id);
      await _activity.record('حساب حذف شد', account.displayName);
      // Also delete this account's browser profile store, so its
      // login and website data do not stay on the device. Other
      // accounts' profiles are untouched. If the profile is still
      // loaded somewhere, Android reports it as busy and the store
      // stays — the message says so instead of claiming success.
      final profile =
          await ProfileBrowserService.deleteProfile(account.profileName);
      _load();
      if (mounted && !profile.deleted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'حساب حذف شد؛ داده‌های مرورگرش کامل پاک نشد (${profile.status}) و بعد از بستن کامل مرورگر باید دوباره پاک شود.')),
        );
      }
    }
  }

  /// [initialProvider] pre-selects a service: the "Add website"
  /// quick action opens this dialog on 'generic' (custom URL).
  Future<void> _showAddAccountDialog({String initialProvider = 'muse'}) async {
    const browsers = {
      'auto': 'خودکار (تنظیمات)',
      'chrome': 'کروم (خارجی)',
      'kiwi': 'کیوی (خارجی، افزونه‌دار)',
      'firefox': 'فایرفاکس (خارجی)',
    };
    String provider =
        providerLabels.containsKey(initialProvider) ? initialProvider : 'muse';
    String browser = 'auto';
    bool requireVpn = false;
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('افزودن حساب'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: provider,
                    decoration: const InputDecoration(labelText: 'سرویس'),
                    items: providerLabels.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ))
                        .toList(),
                    onChanged: (v) =>
                        setDialogState(() => provider = v ?? 'muse'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'نام حساب',
                      hintText: 'مثلاً Muse شخصی',
                    ),
                  ),
                  if (provider == 'generic') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlController,
                      decoration: const InputDecoration(
                        labelText: 'آدرس وب‌سایت',
                        hintText: 'https://example.com',
                      ),
                      textDirection: TextDirection.ltr,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'هر سایتی را با آدرسش اضافه کنید — مثلاً جیمیل، تلگرام وب یا هر وب‌اپ دیگری. داخل TurkBot با پروفایل جداگانه خودش باز می‌شود.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: browser,
                    decoration: const InputDecoration(
                        labelText: 'مرورگر خارجی (برای دکمه باز کردن خارجی)'),
                    items: browsers.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ))
                        .toList(),
                    onChanged: (v) =>
                        setDialogState(() => browser = v ?? 'auto'),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('فقط با فیلترشکن باز شود'),
                    subtitle: const Text(
                        'اگر فیلترشکن وصل نباشد، این حساب اصلاً باز نمی‌شود تا آی‌پی و لوکیشن لو نرود.'),
                    value: requireVpn,
                    onChanged: (v) => setDialogState(() => requireVpn = v),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'هر حساب در مرورگر داخلی پروفایل جداگانه خودش را دارد و ورودش با حساب‌های دیگر قاطی نمی‌شود.',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('افزودن'),
              ),
            ],
          ),
        ),
      ),
    );
    if (result != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('نام حساب را وارد کنید.')),
        );
      }
      return;
    }
    String? websiteUrl;
    if (provider == 'generic') {
      websiteUrl = urlController.text.trim();
      if (!websiteUrl.startsWith('http://') &&
          !websiteUrl.startsWith('https://')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('آدرس وب‌سایت باید با http:// یا https:// شروع شود.')),
          );
        }
        return;
      }
    }
    try {
      final settings = await AppSettingsStore().load();
      await api.createAccount(provider, name,
          websiteUrl: websiteUrl,
          region: settings.defaultRegion,
          browser: browser,
          requireVpn: requireVpn);
      await _activity.record('حساب اضافه شد', name);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حساب «$name» اضافه شد.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('افزودن حساب ناموفق بود: $e')),
        );
      }
    }
  }
}
