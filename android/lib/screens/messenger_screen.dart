import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:turkbot_fg/turkbot_fg.dart';
import '../widgets/monthly_usage_bar.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../council/council_access_service.dart';
import '../council/council_store.dart';
import '../council/models/council_session.dart';
import '../council/screens/council_home_screen.dart';
import '../council/widgets/council_avatar.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/activity_service.dart';
import '../services/agent_lock_service.dart';
import '../services/api_client.dart';
import '../services/brief_service.dart';
import '../services/department_service.dart';
import '../services/import_export_service.dart';
import '../services/license_service.dart';
import '../services/notes_service.dart';
import '../services/notification_service.dart';
import '../services/profile_browser_service.dart';
import '../widgets/background_sync_host.dart';
import '../services/provider_urls.dart';
import '../services/remote_config_service.dart';
import '../services/reminder_service.dart';
import '../services/section_config_service.dart';
import '../council/avatar_service.dart';
import '../services/section_image_service.dart';
import '../widgets/section_image.dart';
import '../services/settings_service.dart';
import '../services/thread_service.dart';
import '../services/usage_priority_service.dart';
import '../services/trial_service.dart';
import '../services/update_service.dart';
import '../widgets/agent_lock_gate.dart';
import '../services/nav_routing.dart';
import '../widgets/loading_page.dart';
import '../widgets/animated_menu_card.dart';
import '../widgets/service_avatar.dart';
import '../widgets/verified_badge.dart';
import 'account_dialogs.dart';
import 'activity_screen.dart';
import 'agent_chat_screen.dart';
import 'analytics_screen.dart';
import 'announcements_screen.dart';
import 'apps_screen.dart';
import 'automations_screen.dart';
import 'computer_assistant_screen.dart';
import 'conference_screen.dart';
import 'devices_screen.dart';
import 'extensions_screen.dart';
import 'geo_settings_screen.dart';
import 'guide_screen.dart';
import 'home_overlay_screen.dart';
import '../widgets/main_menu_nav.dart';
import 'license_screen.dart';
import 'notes_screen.dart';
import 'notifications_screen.dart';
import 'permissions_screen.dart';
import 'profile_screen.dart';
import 'published_apps_screen.dart';
import 'purple_style.dart';
import 'settings_screen.dart';
import 'support_screen.dart';
import 'team_map_screen.dart';
import 'templates_screen.dart';

/// "خلاصه روزت" (your brief) comes from [BriefService] — built
/// from real local data only (accounts that need the user, due
/// reminders, conferences waiting for a decision, the active
/// announcement). The local builder below ([_buildBriefLocal])
/// is only the fallback when the service throws; an empty brief
/// means there is genuinely nothing to report.

/// TurkBot main shell — MausBot-style two-pane messenger.
///
/// Wide (>= 700px): a 280px sidebar (roster + search + + at the
/// top, sections, profile + gear in the footer) beside the main
/// pane (agent chat, conference room, or the home/brief view).
/// Narrow: the sidebar full-screen; tapping an agent or a
/// conference pushes its full-screen page.
///
/// The trial contract matches the old DashboardScreen: in trial
/// mode the banner counts down and [onTrialExpired] locks the app
/// at zero; tapping the banner calls [onGoToLicense].
class MessengerScreen extends StatefulWidget {
  final bool trialMode;
  final VoidCallback? onTrialExpired;
  final VoidCallback? onGoToLicense;

  /// 1.1.55: plan/free time ended. App opens normally (own
  /// work/data/settings/subscription visible) but paid
  /// features/actions are disabled until renewal.
  final bool expiredMode;

  const MessengerScreen({
    super.key,
    this.trialMode = false,
    this.onTrialExpired,
    this.onGoToLicense,
    this.expiredMode = false,
  });

  @override
  State<MessengerScreen> createState() => _MessengerScreenState();
}

class _MessengerScreenState extends State<MessengerScreen>
    with SingleTickerProviderStateMixin {
  final api = ApiClient();
  final _activity = ActivityService();
  final _departments = DepartmentStore();
  final _threads = ThreadStore();
  final _reminders = ReminderStore();
  final _searchController = TextEditingController();

  List<AgentAccount> accounts = [];
  List<ConferenceRoom> conferences = [];
  List<Department> departments = [];
  List<ActivityEntry> activities = [];
  List<Reminder> reminders = [];
  Map<String, ChatMessage?> lastMessages = {};
  List<BriefItem> briefItems = [];
  AppSettings settings = const AppSettings();

  /// Generation guard (L6): _load is called from dozens of places
  /// with no flag; two concurrent loads used to race and the older
  /// one could win. Each _load takes the next generation and every
  /// setState below is ignored when a newer _load has started.
  int _loadGeneration = 0;

  /// SHARED B — brief generation guard: every _refreshBrief takes
  /// the next generation and ignores its result when a newer
  /// refresh (or a mark/create flow) has started, so a stale brief
  /// can never overwrite the fresh one.
  int _briefGeneration = 0;

  String _query = '';
  String? _selectedAgentId;
  String? _selectedConferenceId;

  /// Narrow (phone) only: when true the home view (stats) is shown
  /// instead of the agent list. The wide layout always shows the
  /// sidebar + main pane, so the home view is reachable there via
  /// _mainPane; on a phone the narrow build used to always show
  /// _sidebar(), so tapping "خانه" did nothing visible.
  bool _showHome = true; // 1.1.68: dashboard is FIRST page
  // 1.1.70: bottom-nav «چت» has its OWN new-style chats view.
  // Before, it only flipped _showHome=false and the narrow
  // build rendered _sidebar() — the OLD dashboard (Aref
  // 2026-12-14 00:18). See nav_routing.dart.
  bool _showChats = false;
  final _navHistory = NavHistory();
  bool _initialLoading = true;
  bool _showHiddenAgents = false;
  final Set<String> _expandedSections = {
    'agents',
    'groups',
    'apps',
    'cloud',
  };

  /// Trial countdown (seconds left). Only used in trial mode.
  int _trialRemaining = TrialService.trialDuration.inSeconds;
  Timer? _trialTimer;

  /// The stored license (validated), or null when no key was ever
  /// activated. Drives the plan card at the top of the home page.
  LicenseResult? _license;

  /// Unread message notifications (badge on the home bell).
  int _unreadNotifications = 0;

  /// Notes count, for the home-menu notes card subtitle.
  /// Loaded best-effort in [_load]; a failure leaves it at 0.
  int _notesCount = 0;

  /// Promo announcement from the bot (announcements.json in the
  /// repo). Null when there is none, or when the user dismissed
  /// this one (its id is stored in secure storage).
  Announcement? _announcement;
  static const _storage = FlutterSecureStorage();
  static const _dismissedKey = 'turkbot_announcement_dismissed';

  /// Remote home-menu sections (app_sections.json in the
  /// turkbot-config repo, edited from the bot). Defaults until
  /// the first fetch finishes: every section visible, none
  /// locked, app titles, fixed order. A failed fetch leaves the
  /// default in place — a config error never hides or locks
  /// anything. See [_loadSectionConfig].
  AppSectionsConfig _sections = AppSectionsConfig.defaults();

  /// User-set per-section PINs (Settings → قفل و رمزها):
  /// section id -> has PIN. Loaded in [_load].
  Map<String, bool> _sectionHasPin = {};
  static const _lockableSections = [
    'home', 'council', 'agents', 'groups', 'automations',
    'apps', 'cloud', 'guide', 'support', 'notes', 'settings',
  ];

  /// Custom images for the home-menu section cards (Item 4):
  /// section id -> local image path (photo or GIF), from
  /// [SectionImageStore]. Empty = the card shows its icon.
  Map<String, String> _sectionImages = {};

  /// Council sessions, for the sidebar council subtitle only.
  /// Loaded best-effort in [_load]: a failure leaves the count
  /// at 0 and never breaks the home screen.
  List<CouncilSession> _councilSessions = [];

  /// Council entitlement (code / licence / none + today's quota),
  /// resolved best-effort in [_load]. Null until the first load
  /// finishes; the council subtitle falls back to the generic
  /// text until then. The lock/activation logic itself lives in
  /// [CouncilHomeScreen] — this is only the menu subtitle.
  CouncilAccess? _councilAccess;

  /// Sidebar council subtitle, from data already loaded here:
  /// an active session first, then the entitlement state
  /// (needs activation / today's quota used up / sessions left
  /// today + how many sessions exist). Never claims access the
  /// user does not have — [CouncilAccess] is the single source
  /// for the entitlement rules.
  String get _councilSubtitle {
    final activeCount =
        _councilSessions.where((s) => !s.isFinished).length;
    if (activeCount > 0) return 'جلسه فعال';
    final access = _councilAccess;
    if (access == null) return 'جلسه شورا با هوش مصنوعی';
    if (!access.hasAccess) return 'نیاز به فعال‌سازی';
    if (access.sessionsLeftToday <= 0) return 'سهمیه امروز تمام شد';
    if (_councilSessions.isEmpty) {
      return '${access.sessionsLeftToday} جلسه امروز باقی مانده';
    }
    return '${_councilSessions.length} جلسه • '
        '${access.sessionsLeftToday} جلسه امروز باقی مانده';
  }
  /// Auto-hide the announcement banner 1 minute after it is
  /// shown (the user asked: once read, it should disappear
  /// instead of sitting on the home page). The timer is
  /// cancelled on manual dismiss and on dispose.
  Timer? _announcementTimer;

  /// Drives the banner's fade-out ([AnimatedOpacity] in
  /// [_homeView]): dismissing first flips this to false, and
  /// the banner itself is only removed when the fade ends.
  bool _announcementVisible = true;

  /// Advanced-mode (Item 3) 3D menu: ONE shared entry controller
  /// for the whole sidebar menu (D3 — a single ~700 ms controller;
  /// each card gets a staggered [Interval] over it via
  /// [menuEntryAnimation], and the card subtree is never rebuilt
  /// per frame). It only runs when Advanced mode turns ON
  /// (tracked by [_lastAdvancedMode]): a plain reload while
  /// Advanced stays on must NOT re-animate the menu.
  /// [_menuCardIndex] is the per-build stagger counter, reset at
  /// the top of [_sidebar] so cards animate top-to-bottom in
  /// build order (note: the remote `order` can re-order sections
  /// after they are built, so the visual stagger may differ
  /// slightly from the final display order — cosmetic only).
  AnimationController? _menuAnimController;
  bool _lastAdvancedMode = false;
  int _menuCardIndex = 0;

  bool get _isWide => MediaQuery.of(context).size.width >= 700;

  AgentAccount? get _selectedAgent {
    if (_selectedAgentId == null) return null;
    for (final a in accounts) {
      if (a.id == _selectedAgentId) return a;
    }
    return null;
  }

  ConferenceRoom? get _selectedConference {
    if (_selectedConferenceId == null) return null;
    for (final r in conferences) {
      if (r.id == _selectedConferenceId) return r;
    }
    return null;
  }

  AgentAccount? _accountById(String? id) {
    if (id == null) return null;
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  ConferenceRoom? _conferenceById(String? id) {
    if (id == null) return null;
    for (final r in conferences) {
      if (r.id == id) return r;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    // Root main menu registers its reset so Home icons in
    // any section land directly here (1.1.72).
    MainMenuNav.resetToMainMenu = () {
      if (mounted) _goHome();
    };
    _menuAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _load();
    _loadAnnouncement();
    _loadSectionConfig();
    if (widget.trialMode) _startTrialTimer();
    _checkUpdate();
  }

  @override
  void dispose() {
    _menuAnimController?.dispose();
    _trialTimer?.cancel();
    _announcementTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Counts the trial down. At zero the timer stops, the user is
  /// notified (in-app notification: when the free plan comes
  /// back) and the app locks (via [widget.onTrialExpired]).
  /// - Ticks every 5s, not 1s: a 1s countdown does not need a
  ///   full-screen setState + storage read (L13).
  /// - In-flight guard + try/catch: overlapping ticks cannot pile
  ///   up, and a storage throw can no longer reach the zone error
  ///   screen (L13/D3).
  /// - The plan is a WALL-CLOCK window (TrialService): it runs
  ///   from the first open of the day and keeps running while
  ///   the app is closed. Each tick still records 5 foreground
  ///   seconds (the accumulator is a floor for the remaining
  ///   time), but the countdown itself no longer pauses on exit.
  bool _trialTickRunning = false;

  Future<void> _startTrialTimer() async {
    final remaining = await TrialService.trialRemainingSeconds();
    if (!mounted) return;
    setState(() => _trialRemaining = remaining);
    if (remaining <= 0) {
      await TrialService.recordTrialEndedNotification();
      widget.onTrialExpired?.call();
      return;
    }
    _trialTimer =
        Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_trialTickRunning || !mounted) return;
      _trialTickRunning = true;
      try {
        await TrialService.addUsedSeconds(5);
        final left = await TrialService.trialRemainingSeconds();
        if (!mounted) return;
        if (left <= 0) {
          _trialTimer?.cancel();
          await TrialService.recordTrialEndedNotification();
          widget.onTrialExpired?.call();
          return;
        }
        setState(() => _trialRemaining = left);
      } catch (_) {
        // Trial clock is best-effort; expiry enforcement lives
        // in the license check, not in this timer.
      } finally {
        _trialTickRunning = false;
      }
    });
  }

  String get _trialClock {
    final m = _trialRemaining ~/ 60;
    final s = _trialRemaining % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    List<AgentAccount> acc = [];
    List<ConferenceRoom> conf = [];
    List<Department> deps = [];
    List<ActivityEntry> act = [];
    List<Reminder> rems = [];
    AppSettings s = const AppSettings();
    LicenseResult? lic;
    int unreadNotifs = 0;
    int notesCount = 0;
    List<CouncilSession> councilSessions = [];
    CouncilAccess? councilAccess;
    // The loads are independent: run them in parallel with
    // Future.wait so the sidebar opens fast instead of waiting
    // for 8 sequential awaits. Each keeps its own try/catch, so
    // one failing source does not fail the others (same as before,
    // just parallel).
    await Future.wait([
      () async {
        try {
          acc = await api.listAccounts();
        } catch (_) {}
      }(),
      () async {
        try {
          conf = await api.listConferences();
        } catch (_) {}
      }(),
      () async {
        try {
          deps = await _departments.list();
        } catch (_) {}
      }(),
      () async {
        try {
          act = await _activity.list();
        } catch (_) {}
      }(),
      () async {
        try {
          rems = await _reminders.list();
        } catch (_) {}
      }(),
      () async {
        try {
          s = await AppSettingsStore().load();
        } catch (_) {}
      }(),
      () async {
        try {
          lic = await LicenseService().currentPlan();
        } catch (_) {}
      }(),
      () async {
        try {
          unreadNotifs = await NotificationService().unreadCount();
        } catch (_) {}
      }(),
      () async {
        try {
          notesCount = (await NotesStore().list()).length;
        } catch (_) {}
      }(),
      () async {
        try {
          final lock = AgentLockService();
          final map = <String, bool>{};
          for (final id in _lockableSections) {
            map[id] =
                await lock.hasPin(AgentLockService.sectionId(id));
          }
          _sectionHasPin = map;
        } catch (_) {}
      }(),
      () async {
        try {
          councilSessions = await CouncilStore()
              .loadSessions()
              .timeout(const Duration(seconds: 3));
        } catch (_) {
          councilSessions = [];
        }
      }(),
      () async {
        try {
          councilAccess = await CouncilAccess.resolve();
        } catch (_) {
          councilAccess = null;
        }
      }(),
    ]);
    // One bulk read of the threads blob (L9, reuses E05): N
    // parallel lastMessage() calls each re-read + re-parsed it.
    Map<String, ChatMessage?> lasts = {};
    try {
      lasts = await _threads.lastMessagesForAll();
    } catch (_) {}
    // Most-used first (1.1.70): pinned, then usage frequency/
    // recency; a saved manual drag order wins.
    acc = await UsagePriorityService.sorted(acc);
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      accounts = acc;
      conferences = conf;
      departments = deps;
      activities = act;
      reminders = rems;
      settings = s;
      _license = lic;
      _unreadNotifications = unreadNotifs;
      _notesCount = notesCount;
      _councilSessions = councilSessions;
      _councilAccess = councilAccess;
      lastMessages = lasts;
      _recomputeStats(acc, conf);
      if (_selectedAgentId != null &&
          !acc.any((a) => a.id == _selectedAgentId)) {
        _selectedAgentId = null;
      }
      if (_selectedConferenceId != null &&
          !conf.any((r) => r.id == _selectedConferenceId)) {
        _selectedConferenceId = null;
      }
    });
    // Advanced-mode menu entry (Item 3): replay the staggered
    // 3D entry only when Advanced mode just turned ON (first
    // load with it on, or back from Settings after enabling it).
    // A reload while it stays on — or off — does nothing, so the
    // menu never re-animates on every agent/section reload.
    if (s.advancedMode && s.advancedMode != _lastAdvancedMode) {
      _menuAnimController?.forward(from: 0.0);
    }
    _lastAdvancedMode = s.advancedMode;
    if (mounted && _initialLoading) {
      setState(() => _initialLoading = false);
    }
    if (generation == _loadGeneration) await _refreshBrief();
    // Home reload: re-check the remote section config. The
    // service TTL-gates the network (10 min), so this is
    // usually just the in-memory copy — no extra fetch.
    await _loadSectionConfig();
    await _loadSectionImages();
  }

  /// Best-effort load of the section card images (Item 4).
  /// A failure leaves the map empty — every card shows its icon.
  Future<void> _loadSectionImages() async {
    try {
      final images = await SectionImageStore().load();
      if (!mounted) return;
      setState(() => _sectionImages = images);
    } catch (_) {}
  }

  /// Long-press on a section card: pick a new photo/GIF for it,
  /// or remove the current one (Item 4). The card's normal tap
  /// still navigates — only the long-press edits the image.
  Future<void> _editSectionImage(String sectionId) async {
    final current = _sectionImages[sectionId];
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('عکس کارت بخش'),
          content: Text(current == null
              ? 'برای این بخش عکس یا گیف انتخاب شود؟'
              : 'عکس این بخش عوض یا حذف شود؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('انصراف'),
            ),
            if (current != null)
              TextButton(
                onPressed: () => Navigator.pop(context, 'remove'),
                child: const Text('حذف عکس',
                    style: TextStyle(color: Colors.redAccent)),
              ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, 'pick'),
              child: const Text('انتخاب عکس یا گیف'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || choice == 'cancel' || !mounted) return;
    if (choice == 'remove') {
      await SectionImageStore().removeImage(sectionId);
    } else {
      String? picked;
      try {
        picked = await AvatarService.pickAndSaveImage(
          prefix: 'section-image-$sectionId',
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
        return;
      }
      if (picked == null) return;
      await SectionImageStore().setImage(sectionId, picked);
    }
    await _loadSectionImages();
  }

  /// Stats snapshot (finding 28): computed ONLY from the freshly
  /// loaded lists, at the end of [_load]. The UI reads these
  /// fields, never the in-memory lists mid-load.
  int _activeAgentsCount = 0;
  int _runningWorkflowsCount = 0;
  int _doneConferencesCount = 0;
  int _successRateValue = 0;

  void _recomputeStats(
      List<AgentAccount> acc, List<ConferenceRoom> conf) {
    // Real dashboard stats (1.1.55): never blank/0 when the user
    // actually has agents/work. Active = connected agents (or
    // all registered agents when none marked connected yet);
    // running = running + draft conferences; done = done
    // conferences; success falls back to connected/total.
    final connected =
        acc.where((a) => a.status == 'connected').length;
    _activeAgentsCount = connected > 0 ? connected : acc.length;
    _runningWorkflowsCount = conf
        .where((r) => r.stage == 'running' || r.stage == 'draft')
        .length;
    _doneConferencesCount = conf.where((r) => r.stage == 'done').length;
    _successRateValue = conf.isNotEmpty
        ? (_doneConferencesCount * 100 / conf.length).round()
        : (acc.isEmpty
            ? 0
            : (_activeAgentsCount * 100 / acc.length).round());
  }

  /// Promo announcement from the bot (announcements.json in the
  /// repo, updated by the bot). Shown only when there is an active
  /// one AND the user has not dismissed this id, and only when
  /// announcements are enabled in settings. Never throws; on any
  /// failure there is simply no banner.
  Future<void> _loadAnnouncement() async {
    try {
      final s = await AppSettingsStore().load();
      if (!s.showAnnouncements) return;
      final a = await RemoteConfigService.fetchAnnouncement();
      if (a == null || !mounted) return;
      final dismissed = await _storage.read(key: _dismissedKey);
      if (dismissed == a.id || !mounted) return;
      setState(() {
        _announcement = a;
        _announcementVisible = true;
      });
      // Auto-hide 1 minute after the banner is shown: once the
      // user has read it, it should disappear instead of sitting
      // on the home page. Dismissing stores the id, so the same
      // announcement never comes back.
      _announcementTimer?.cancel();
      _announcementTimer =
          Timer(const Duration(minutes: 1), () => _dismissAnnouncement());
      _refreshBrief();
    } catch (_) {
      // No banner — the shell works without it.
    }
  }

  /// Remote home-menu sections (app_sections.json, edited from
  /// the bot). Never throws and never locks the user out: on
  /// any failure the service returns the full default and this
  /// just keeps it. Only rebuilds when the config actually
  /// changed, so the frequent home reloads stay cheap.
  Future<void> _loadSectionConfig() async {
    try {
      final cfg = await SectionConfigService.fetchSections();
      if (!mounted || cfg == _sections) return;
      setState(() => _sections = cfg);
    } catch (_) {
      // Defaults stay — the menu works without the config.
    }
  }

  /// Remote title for a section, or the app's [fallback] when
  /// the file sets no title override.
  String _sectionTitle(String id, String fallback) =>
      _sections.titleFor(id, fallback);

  /// Remote subtitle for a section, or the app's [fallback]
  /// when the file sets no subtitle override.
  String _sectionSubtitle(String id, String fallback) =>
      _sections.subtitleFor(id, fallback);

  bool _sectionVisible(String id) => _sections.isVisible(id);

  bool _sectionLocked(String id) => _sections.isLocked(id);

  /// User's own per-section PIN lock (separate from the
  /// remote-config lock above).
  bool _userSectionLocked(String id) =>
      (_sectionHasPin[id] ?? false) &&
      !AgentLockService.isUnlocked(
          AgentLockService.sectionId(id));

  Future<bool> _unlockSection(String id, String title) =>
      promptLockUnlock(
        context,
        lockId: AgentLockService.sectionId(id),
        lockName: title,
      );

  /// Open a section page only after its own PIN (if set).
  Future<void> _openSection(
      String id, String title, Widget page) async {
    const freeSections = {'settings', 'guide', 'notifications', 'notes'};
    if (widget.expiredMode && !freeSections.contains(id)) {
      _expiredBlocked();
      return;
    }
    if (!await _unlockSection(id, title)) return;
    if (mounted) _pushAndReload(page);
  }

  /// A locked section never opens: tapping its card only says
  /// so (in Persian) instead of navigating.
  void _showSectionLocked() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('این بخش قفل است')),
    );
  }

  /// A section rendered as a locked card: same glass style as
  /// [_menuCard], but with a lock instead of the chevron, and
  /// tapping it only shows «این بخش قفل است».
  Widget _lockedMenuCard({
    String? sectionId,
    required IconData icon,
    required String title,
    String? subtitle,
    bool gold = false,
    bool goldAvatar = false,
    bool verifiedBadge = false,
  }) {
    return _menuCard(
      sectionId: sectionId,
      icon: icon,
      title: title,
      subtitle: subtitle,
      gold: gold,
      goldAvatar: goldAvatar,
      verifiedBadge: verifiedBadge,
      onTap: _showSectionLocked,
      trailing: const Icon(Icons.lock,
          color: PurpleStyle.labelText, size: 18),
    );
  }

  /// The home-menu sections in remote-config order. Each entry
  /// is the section's whole block (header + body for the
  /// expandable ones), so `order` moves a section as one unit
  /// and never splits a header from its rows.
  List<Widget> _orderedSidebarParts(
      Map<String, List<Widget>> parts) {
    final out = <Widget>[];
    for (final id in _sections.orderedIds(parts.keys)) {
      out.addAll(parts[id] ?? const <Widget>[]);
    }
    return out;
  }

  /// Dismiss the banner and remember its id, so the same
  /// announcement is not shown again. The banner fades out
  /// (400 ms) instead of vanishing at once: this only flips
  /// [_announcementVisible] to false, and the banner itself is
  /// removed in the [AnimatedOpacity.onEnd] in [_homeView].
  /// When there is nothing to fade (already invisible or gone)
  /// it is removed directly, as before.
  Future<void> _dismissAnnouncement() async {
    _announcementTimer?.cancel();
    final a = _announcement;
    if (a != null) {
      await _storage.write(key: _dismissedKey, value: a.id);
    }
    if (!mounted) return;
    if (_announcement != null && _announcementVisible) {
      setState(() => _announcementVisible = false);
    } else {
      setState(() => _announcement = null);
    }
    _refreshBrief();
  }

  /// Tap on the banner (not the ×): tapping the banner counts as
  /// reading it, so it is dismissed for good first (its id is
  /// stored, so it never comes back) and only then is its link
  /// opened. The 1-minute auto-hide timer is untouched.
  Future<void> _onAnnouncementTap() async {
    final link = _announcement?.link.trim() ?? '';
    await _dismissAnnouncement();
    if (link.isEmpty) return;
    await launchUrl(
      Uri.parse(link),
      mode: LaunchMode.externalApplication,
    );
  }

  /// "خلاصه روزت" from [BriefService]. On any failure the local
  /// builder below is used instead, so the brief never breaks
  /// the home view. SHARED B: a stale result (an older generation
  /// finishing after a newer refresh started) is ignored.
  Future<void> _refreshBrief() async {
    final gen = ++_briefGeneration;
    try {
      final items = await BriefService.load();
      if (!mounted || gen != _briefGeneration) return;
      setState(() => briefItems = _orderBriefItems(items));
    } catch (_) {
      if (!mounted || gen != _briefGeneration) return;
      setState(() => briefItems = _buildBriefLocal());
    }
  }

  /// Finding 29: login items first, then the cap of 6 — but ALL
  /// login items are always included even if that exceeds the cap
  /// (the cap applies only to the non-login remainder).
  List<BriefItem> _orderBriefItems(List<BriefItem> items) {
    final logins = items.where((i) => i.kind == 'login').toList();
    final rest = items.where((i) => i.kind != 'login').toList();
    final room = 6 - logins.length;
    return [
      ...logins,
      ...rest.take(room > 0 ? room : 0),
    ];
  }

  /// Local fallback for the brief, built from the same real
  /// sources: accounts that need a (re-)login, reminders whose
  /// time arrived, live conferences, and the active announcement.
  List<BriefItem> _buildBriefLocal() {
    final items = <BriefItem>[];
    for (final a in accounts) {
      if (a.status == 'needs_login' || a.status == 'expired') {
        items.add(BriefItem(
          title: '«${a.displayName}» نیاز به ورود دارد',
          subtitle: providerLabels[a.providerSlug] ?? a.providerSlug,
          kind: 'login',
          refId: a.id,
        ));
      }
    }
    final now = DateTime.now();
    for (final r in reminders) {
      if (!r.done && !r.time.isAfter(now)) {
        items.add(BriefItem(
          title: r.title,
          subtitle: r.message.isEmpty
              ? 'یادآور رسید — ${persianRelativeTime(r.time)}'
              : r.message,
          kind: 'reminder',
          refId: r.id,
        ));
      }
    }
    for (final r in conferences) {
      if (r.stage == 'running' || r.stage == 'discussion') {
        items.add(BriefItem(
          title: r.title,
          subtitle: '${_stageLabel(r)} • ${r.memberIds.length} عضو',
          kind: 'conference',
          refId: r.id,
        ));
      }
    }
    final a = _announcement;
    if (a != null) {
      items.add(BriefItem(
        title: a.title.isEmpty ? 'اعلان جدید' : a.title,
        subtitle: a.body,
        kind: 'announcement',
        refId: a.id,
      ));
    }
    // Finding 29: login items first, cap 6, but ALL login items
    // always included even past the cap.
    return _orderBriefItems(items);
  }

  void _onBriefTap(BriefItem item) {
    switch (item.kind) {
      case 'login':
        final a = _accountById(item.refId);
        if (a != null) _selectAgent(a);
        break;
      case 'reminder':
        _pushAndReload(AutomationsScreen());
        break;
      case 'conference':
        final r = _conferenceById(item.refId);
        if (r != null) _selectConference(r);
        break;
      case 'announcement':
        _pushAndReload(AnnouncementsScreen());
        break;
    }
  }

  /// Mark a "needs login" account as connected, right from the
  /// daily-summary card. The user said the "وارد شدم ✓ (ثبت دستی)"
  /// button does not exist for him — it lives in the agent chat
  /// under the brief, but he never found it there. So the same
  /// self-reported mark (D16: never verified, the app cannot tell
  /// whether the site login really happened) is offered here, on
  /// the home dashboard where he is actually looking.
  Future<void> _markAccountLoggedIn(BriefItem item) async {
    var a = _accountById(item.refId);
    if (a == null) {
      // Finding 4: never silently return on a stale in-memory
      // list — reload once and re-lookup before giving up.
      await _load();
      if (!mounted) return;
      a = _accountById(item.refId);
      if (a == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'حساب پیدا نشد — لیست تازه‌سازی شد، دوباره تلاش کنید')),
        );
        return;
      }
    }
    // SHARED A: save-or-upsert, verified; on failure show an
    // error and do NOT reload (the reload would revert the mark).
    final ok = await api.saveAccount(a.copyWith(status: 'connected'));
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ثبت نشد — دوباره تلاش کنید')),
        );
      }
      return;
    }
    // Finding 1: bump the brief generation before the final
    // refresh so no stale brief can overwrite the fresh one.
    _briefGeneration++;
    await _load();
    if (!mounted) return;
    // Only claim success when the stored account really is
    // connected now (finding 1).
    final fresh = _accountById(a.id);
    if (fresh != null && fresh.status == 'connected') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'حساب «${a.displayName}» به‌عنوان «واردشده (به گفته شما)» علامت خورد — ایجنت فعال شد.',
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ثبت نشد — دوباره تلاش کنید')),
      );
    }
  }

  // --- Real stats (computed from local data, never hardcoded) ---
  // Snapshot fields, filled by _recomputeStats at the end of _load
  // from the freshly loaded lists (finding 28). Active Agents =
  // accounts with status 'connected'. Running Workflows =
  // conferences with stage 'running'. Tasks Completed =
  // conferences with stage 'done'. Success Rate = done / total
  // conferences (0 when there are none).
  int get _activeAgents => _activeAgentsCount;
  // ignore: unused_element
  int get _runningWorkflows => _runningWorkflowsCount;
  // ignore: unused_element
  int get _doneConferences => _doneConferencesCount;
  int get _successRate => _successRateValue;

  String _stageLabel(ConferenceRoom r) {
    switch (r.stage) {
      case 'voting':
        return 'رای‌گیری نقش‌ها';
      case 'running':
        return 'در حال اجرا';
      case 'done':
        return 'انجام شد';
      default:
        return 'در حال گفت‌وگو';
    }
  }

  static String _statusText(AgentAccount a) {
    switch (a.status) {
      case 'connected':
        return 'آماده';
      case 'expired':
        return 'نیاز به ورود دوباره';
      case 'paused':
        return 'متوقف';
      default:
        return 'نیاز به ورود';
    }
  }

  // ---------------- Navigation helpers ----------------

  void _pushAndReload(Widget page) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => page),
    ).then((_) {
      if (mounted) _load();
    });
  }

  void _goHome() {
    if (_isWide) {
      setState(() {
        _selectedAgentId = null;
        _selectedConferenceId = null;
      });
    } else {
      // Narrow (phone): the home view (stats) is NOT the sidebar —
      // the narrow build used to always show _sidebar(), so tapping
      // "خانه" only cleared the selection and nothing changed on
      // screen. Show the home view instead (with its own back
      // button to return to the list).
      setState(() {
        _selectedAgentId = null;
        _selectedConferenceId = null;
        _showHome = true;
        _showChats = false;
      });
      _navHistory.visit(NarrowView.dashboard);
    }
  }

  /// Bottom bar (1.1.71, Aref): ONLY a back button.
  /// داشبورد/چت/+/منو/اعلان‌ها/پروفایل removed from bottom;
  /// «منو» lives at the TOP (dashboard greeting).
  Widget _bottomNav({required String active}) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
      decoration: BoxDecoration(
        color: PurpleStyle.cardFill.withOpacity(0.65),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          InkWell(
            onTap: () async {
              // 1.1.74: walk visited history one step back,
              // never dashboard<->chats loop; at home exit.
              final prev = _navHistory.back();
              if (prev != null) {
                setState(() {
                  _showChats = prev == NarrowView.chats;
                  _showHome = prev == NarrowView.dashboard;
                });
              } else if (!await Navigator.of(context).maybePop()) {
                // 1.1.75: back at home minimizes, never kills
                // (sync/notifications stay alive).
                await TurkbotFg.moveToBack();
              }
            },
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.arrow_back, size: 22, color: PurpleStyle.lavender),
                SizedBox(width: 6),
                Text('برگشت',
                    style: TextStyle(
                        color: PurpleStyle.lavender, fontSize: 13)),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  /// Narrow home view: the new dashboard + bottom nav.
  Widget _narrowHomeView() {
    return Column(
      children: [
        Expanded(child: _homeView()),
        _bottomNav(active: 'داشبورد'),
      ],
    );
  }

  /// New-style chats list (1.1.70): every account/chat, unread
  /// first, last message preview. Back from a chat returns
  /// HERE (state kept), never to the old menu.
  /// Folder-style grid (1.1.70, Aref screenshot): webs/apps as
  /// icon tiles like a phone folder. Tap opens; drag (finger
  /// or mouse) reorders and persists manual order; long-press
  /// / right-click shows all info/options (pin, lock, hide,
  /// edit, duplicate, copy id, delete).
  Widget _chatsView() {
    _navHistory.visit(NarrowView.chats);
    // 1.1.74: dedupe chat entries (روبیکا x3 in video) —
    // one tile per real section (slug + normalized name),
    // connected record wins.
    final seen = <String, AgentAccount>{};
    for (final a in accounts
        .where((a) => !a.hidden && a.status != 'paused')) {
      final key =
          '${a.providerSlug}|${a.displayName.trim().toLowerCase()}';
      final prev = seen[key];
      if (prev == null ||
          (prev.status != 'connected' && a.status == 'connected')) {
        seen[key] = a;
      }
    }
    final list = seen.values.toList();
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('چت‌ها',
                    style: TextStyle(
                        color: PurpleStyle.titleText,
                        fontSize: 22,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                const Text(
                    'با انگشت بکش و جابه‌جا کن؛ نگه دار تا همه گزینه‌ها بیاید.',
                    style:
                        TextStyle(color: PurpleStyle.labelText)),
                const SizedBox(height: 12),
                Expanded(
                  child: list.isEmpty
                      ? Container(
                          decoration: PurpleStyle.glass(),
                          child: const Center(
                            child: Text('هنوز چتی نیست.',
                                style: TextStyle(
                                    color: PurpleStyle.labelText)),
                          ),
                        )
                      : GridView.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 96,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.82,
                          ),
                          itemCount: list.length,
                          itemBuilder: (context, i) =>
                              _gridTile(list[i], list),
                        ),
                ),
              ],
            ),
          ),
        ),
        _bottomNav(active: 'چت'),
      ],
    );
  }

  Widget _gridTile(AgentAccount a, List<AgentAccount> list) {
    final tile = Container(
      decoration: PurpleStyle.glass(radius: 20),
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              ServiceAvatar.forAccount(a, radius: 26),
              if (a.unread)
                const Positioned(
                  right: -4,
                  top: -4,
                  child: Badge(label: Text('جدید')),
                ),
              if (a.pinned)
                const Positioned(
                  left: -6,
                  top: -6,
                  child: Icon(Icons.push_pin,
                      size: 16, color: PurpleStyle.labelText),
                ),
              Positioned(
                left: -10,
                bottom: -10,
                child: IconButton(
                  icon: const Icon(Icons.more_vert,
                      size: 18, color: PurpleStyle.labelText),
                  tooltip: 'همه گزینه‌ها',
                  onPressed: () {
                    final box = context.findRenderObject()
                        as RenderBox?;
                    final pos = box?.localToGlobal(Offset.zero) ??
                        Offset.zero;
                    _showAgentMenu(a, pos);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            (a.displayName.trim().isEmpty ||
                    RegExp(r'^\d+$').hasMatch(a.displayName.trim()))
                ? a.providerSlug
                : a.displayName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: PurpleStyle.titleText,
                fontWeight: FontWeight.bold,
                fontSize: 12),
          ),
        ],
      ),
    );
    return DragTarget<AgentAccount>(
      onAcceptWithDetails: (details) {
        final from = list.indexWhere((x) => x.id == details.data.id);
        final to = list.indexWhere((x) => x.id == a.id);
        if (from < 0 || to < 0 || from == to) return;
        setState(() {
          final visible = accounts.where((x) => !x.hidden).toList();
          final moved = visible.removeAt(from);
          visible.insert(to, moved);
          accounts = [
            ...visible,
            ...accounts.where((x) => x.hidden),
          ];
        });
        UsagePriorityService.saveManualOrder(
            accounts.map((x) => x.id).toList());
      },
      builder: (context, candidate, rejected) => LongPressDraggable<AgentAccount>(
        data: a,
        feedback: Material(
          type: MaterialType.transparency,
          child: SizedBox(width: 88, height: 104, child: tile),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: tile),
        onDragEnd: (details) {
          // Long-press released without moving to a target =
          // show all info/options (Aref: نگه داشتن = اطلاعات).
          if (!details.wasAccepted) {
            _showAgentMenu(a, details.offset);
          }
        },
        child: GestureDetector(
          onTap: () => _selectAgent(a),
          onSecondaryTapDown: (d) =>
              _showAgentMenu(a, d.globalPosition),
          child: tile,
        ),
      ),
    );
  }

  /// Stat-card tap (1.1.55): clean list of ONLY that group;
  /// tapping an item opens its main access/menu.
  void _showStatList(String title, List<Widget> tiles) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'بازگشت',
              onPressed: () => Navigator.of(ctx).maybePop(),
            ),
            title: Text(title),
          ),
          body: tiles.isEmpty
              ? const Center(child: Text('موردی نیست.'))
              : ListView(children: tiles),
        ),
      ),
    ));
  }

  List<Widget> _agentTiles(List<AgentAccount> list) => [
        for (final a in list)
          ListTile(
            leading: const Icon(Icons.smart_toy),
            title: Text(a.displayName),
            subtitle: Text(a.providerSlug),
            trailing: const Icon(Icons.chevron_left),
            onTap: () {
              Navigator.of(context).maybePop();
              _selectAgent(a);
            },
          ),
      ];

  // ignore: unused_element
  List<Widget> _confTiles(List<ConferenceRoom> list) => [
        for (final r in list)
          ListTile(
            leading: const Icon(Icons.groups),
            title: Text(r.title),
            subtitle: Text(r.stage),
            trailing: const Icon(Icons.chevron_left),
            onTap: () {
              Navigator.of(context).maybePop();
              _selectConference(r);
            },
          ),
      ];

  Future<void> _checkUpdate() async {
    final info = await UpdateService.check();
    if (info == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('نسخه جدید TurkBot ${info.version} آماده است.'),
        duration: const Duration(seconds: 12),
        action: SnackBarAction(
          label: 'به‌روزرسانی',
          onPressed: () => launchUrl(Uri.parse(info.url),
              mode: LaunchMode.externalApplication),
        ),
      ),
    );
  }

  bool _expiredBlocked() {
    if (!widget.expiredMode) return false;
    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('اشتراک تمام شده است'),
          content: const Text(
              'کارها و داده‌هایت سر جایش است و تنظیمات باز است؛ برای استفاده از اپ‌ها و ایجنت‌ها اشتراک را تمدید کن.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('بعداً'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                widget.onGoToLicense?.call();
              },
              child: const Text('تمدید اشتراک'),
            ),
          ],
        ),
      ),
    );
    return true;
  }

  Future<void> _selectAgent(AgentAccount a) async {
    if (_expiredBlocked()) return;
    UsagePriorityService.recordOpen(a.id);
    if (a.unread) {
      final updated = a.copyWith(unread: false);
      // SHARED A: check the save; on failure say so and do NOT
      // proceed as if the unread flag was cleared.
      final ok = await api.saveAccount(updated);
      if (!ok) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('ذخیره نشد — دوباره تلاش کنید')),
          );
        }
        return;
      }
      final i = accounts.indexWhere((x) => x.id == a.id);
      if (i >= 0 && mounted) {
        setState(() => accounts[i] = updated);
      }
    }
    if (_isWide) {
      setState(() {
        _selectedAgentId = a.id;
        _selectedConferenceId = null;
      });
    } else {
      // Narrow (1.1.70): keep _showChats/_showHome as-is so
      // back returns to the chats list / dashboard the user
      // came from — never the old menu.
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AgentChatScreen(
            account: a,
            onAccountChanged: _load,
            // Phone (narrow): the chat is a full-screen route, so
            // it shows its own back button in the header.
            showBackButton: true,
          ),
        ),
      );
      if (mounted) _load();
    }
  }

  void _selectAgentById(String id) {
    final a = _accountById(id);
    if (a != null) _selectAgent(a);
  }

  Future<void> _selectConference(ConferenceRoom r) async {
    if (_expiredBlocked()) return;
    if (_isWide) {
      setState(() {
        _selectedConferenceId = r.id;
        _selectedAgentId = null;
      });
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ConferenceDetailScreen(
            room: r,
            accounts: accounts,
          ),
        ),
      );
      if (mounted) _load();
    }
  }

  // ---------------- "+" menu ----------------

  Future<void> _onPlusSelected(String value) async {
    switch (value) {
      case 'new_chat':
        await _newChat();
        break;
      case 'new_agent':
        await _createAgentOneClick();
        break;
      case 'new_group':
        await _createConference();
        break;
      case 'new_department':
        await _addDepartment();
        break;
      case 'templates':
        _pushAndReload(TemplatesScreen());
        break;
      case 'import':
        final ok = await ImportExportService.importFromFile(context);
        if (ok) await _load();
        break;
    }
  }

  /// "گفت‌وگوی جدید": pick an agent from a dialog and open its
  /// chat. With no agents at all, the add-account dialog opens
  /// instead — the button never does nothing.
  Future<void> _newChat() async {
    if (accounts.isEmpty) {
      final created = await AccountDialogs.showAddAccount(context);
      if (created != null) {
        await _load();
        _selectAgentById(created.id);
      }
      return;
    }
    final picked = await showDialog<AgentAccount>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('گفت‌وگوی جدید'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final a in accounts)
                  ListTile(
                    leading: ServiceAvatar.forAccount(a, radius: 20),
                    title: Text(a.displayName),
                    subtitle: Text(
                        providerLabels[a.providerSlug] ?? a.providerSlug),
                    onTap: () => Navigator.pop(context, a),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('لغو'),
            ),
          ],
        ),
      ),
    );
    if (picked != null) _selectAgent(picked);
  }

  /// Empty agents section: the add-account dialog (same entry
  /// point as "گفت‌وگوی جدید" with no agents); the new agent's
  /// chat opens at once.
  Future<void> _addAgentFromEmpty() async {
    final created = await AccountDialogs.showAddAccount(context);
    if (created != null) {
      await _load();
      _selectAgentById(created.id);
    }
  }

  /// "ایجنت جدید": ONE-CLICK create from the saved defaults
  /// (Settings → عمومی): the default provider and model, and a
  /// name no other agent has ("ایجنت N"). The chat opens at once;
  /// the name, model and job are shaped afterwards in agent
  /// settings.
  Future<void> _createAgentOneClick() async {
    final names = accounts.map((a) => a.displayName).toSet();
    var n = 1;
    while (names.contains('ایجنت $n')) {
      n++;
    }
    final name = 'ایجنت $n';
    if (!await _freePlanGate(settings.defaultProvider)) return;
    try {
      var created = await api.createAccount(
        settings.defaultProvider,
        name,
        region: settings.defaultRegion,
        requireVpn: settings.defaultRequireVpn,
      );
      if (settings.defaultModel != null) {
        final updated =
            created.copyWith(model: settings.defaultModel);
        // SHARED A: the model save must be verified.
        if (!await api.saveAccount(updated)) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text('ذخیره مدل پیش‌فرض انجام نشد.')),
            );
          }
        } else {
          created = updated;
        }
      }
      await _activity.record('ایجنت ساخته شد', name);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
              'ایجنت ساخته شد — از تنظیمات ایجنت می‌توانید نام، مدل و کارش را مشخص کنید.'),
          action: SnackBarAction(
            label: 'تنظیمات',
            onPressed: () async {
              final a = _accountById(created.id);
              if (a != null) {
                final saved =
                    await AccountDialogs.showEditAccount(context, a);
                if (saved) _load();
              }
            },
          ),
        ),
      );
      _selectAgentById(created.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ساخت ایجنت ناموفق بود: $e')),
        );
      }
    }
  }

  /// "گروه جدید": the shared create-conference dialog; on
  /// success the new room is selected.
  Future<void> _createConference() async {
    final before = conferences.map((r) => r.id).toSet();
    final created = await showCreateConferenceDialog(context);
    if (!created) return;
    // SHARED B: a stale brief must not overwrite the fresh load.
    _briefGeneration++;
    await _load();
    if (!mounted) return;
    // Finding 13/14: re-read the room list directly from storage
    // (not the in-memory list) to find the new id.
    final freshRooms = await api.listConferences();
    final fresh =
        freshRooms.where((r) => !before.contains(r.id)).toList();
    if (fresh.isNotEmpty && mounted) {
      _selectConference(fresh.last);
    }
  }

  /// "افزودن دپارتمان": ask for the name, create it, reload.
  Future<void> _addDepartment() async {
    final nameController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('دپارتمان جدید'),
          content: TextField(
            controller: nameController,
            decoration: const InputDecoration(
              labelText: 'نام دپارتمان',
              hintText: 'مثلاً بازاریابی',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('ساختن'),
            ),
          ],
        ),
      ),
    );
    if (result != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('نام دپارتمان را وارد کنید.')),
        );
      }
      return;
    }
    await _departments.create(name);
    await _load();
  }

  // ---------------- Header computer menu ----------------

  void _onComputerSelected(String value) {
    switch (value) {
      case 'computer_assistant':
        _pushAndReload(ComputerAssistantScreen());
        break;
      case 'devices':
        _pushAndReload(DevicesScreen());
        break;
      case 'computer_settings':
        _pushAndReload(
            SettingsScreen(initialSection: 'computer'));
        break;
    }
  }

  // ---------------- Profile menu ----------------

  void _onProfileSelected(String value) {
    switch (value) {
      case 'profile':
        _pushAndReload(ProfileScreen());
        break;
      case 'devices':
        _pushAndReload(DevicesScreen());
        break;
      case 'settings':
        _pushAndReload(SettingsScreen());
        break;
      case 'automations':
        _pushAndReload(AutomationsScreen());
        break;
      case 'team_map':
        _pushAndReload(TeamMapScreen());
        break;
      case 'published_apps':
        _pushAndReload(PublishedAppsScreen());
        break;
      case 'skills':
        _pushAndReload(ExtensionsScreen());
        break;
      case 'plan':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => LicenseScreen(onActivated: () {
              _load();
            }),
          ),
        ).then((_) {
          if (mounted) _load();
        });
        break;
      case 'geo':
        _pushAndReload(GeoSettingsScreen());
        break;
      case 'notifications':
        _pushAndReload(AnnouncementsScreen());
        break;
      case 'guide':
        _pushAndReload(GuideScreen());
        break;
      case 'apps':
        _pushAndReload(AppsScreen());
        break;
    }
  }

  // ---------------- Roster context menu ----------------

  Future<void> _showAgentMenu(AgentAccount a, Offset pos) async {
    final size = MediaQuery.of(context).size;
    final hasLock = await AgentLockService().hasPin(a.id);
    if (!mounted) return;
    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx,
        pos.dy,
        size.width - pos.dx,
        size.height - pos.dy,
      ),
      items: [
        PopupMenuItem(
          enabled: false,
          child: Text(
              '${a.displayName} • ${a.providerSlug} • ${a.status} • ${a.countryLabelFa}${a.unread ? ' • خوانده‌نشده' : ''}${hasLock ? ' • 🔒' : ''}'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'pin',
          child: Text(a.pinned ? 'برداشتن سنجاق' : 'سنجاق کردن'),
        ),
        PopupMenuItem(
          value: 'unread',
          child:
              Text(a.unread ? 'خوانده‌شده' : 'علامت خوانده‌نشده'),
        ),
        PopupMenuItem(
          value: 'lock',
          child: Text(hasLock
              ? '🔒 تغییر یا برداشتن قفل اپ'
              : '🔒 قفل کردن اپ'),
        ),
        const PopupMenuItem(
          value: 'edit',
          child: Text('ویرایش پروفایل'),
        ),
        const PopupMenuItem(
          value: 'duplicate',
          child: Text('تکثیر'),
        ),
        const PopupMenuItem(
          value: 'copy_id',
          child: Text('کپی شناسه گفت‌وگو'),
        ),
        PopupMenuItem(
          value: 'stop',
          child: Text(a.status == 'paused'
              ? 'فعال کردن دوباره'
              : 'متوقف کردن'),
        ),
        PopupMenuItem(
          value: 'hide',
          child: Text(a.hidden ? 'نمایش دادن' : 'پنهان کردن'),
        ),
        const PopupMenuItem(
          value: 'delete',
          child: Text('حذف'),
        ),
      ],
    );
    if (value != null) await _onAgentMenuAction(value, a);
  }

  Future<void> _onAgentMenuAction(String value, AgentAccount a) async {
    switch (value) {
      case 'pin':
        await api.updateAccount(a.copyWith(pinned: !a.pinned));
        await _load();
        break;
      case 'unread':
        await api.updateAccount(a.copyWith(unread: !a.unread));
        await _load();
        break;
      case 'lock':
        await showAgentPinDialog(
          context,
          accountId: a.id,
          accountName: a.displayName,
        );
        await _load();
        break;
      case 'edit':
        final saved = await AccountDialogs.showEditAccount(context, a);
        if (saved) await _load();
        break;
      case 'duplicate':
        await _duplicateAccount(a);
        break;
      case 'copy_id':
        await Clipboard.setData(ClipboardData(text: a.id));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('شناسه گفت‌وگو کپی شد.')),
          );
        }
        break;
      case 'stop':
        await api.updateAccount(a.copyWith(
            status: a.status == 'paused' ? 'connected' : 'paused'));
        await _load();
        break;
      case 'hide':
        await api.updateAccount(a.copyWith(hidden: !a.hidden));
        await _load();
        break;
      case 'delete':
        await _deleteAccount(a);
        break;
    }
  }

  /// Duplicate: a new account with the same provider, website,
  /// browser, region and VPN switch, named "<name> (کپی)", and
  /// the same model, instructions, avatar colour and department.
  Future<bool> _freePlanGate(String providerSlug) async {
    final plan = await LicenseService().currentPlan();
    final paid = plan != null && plan.valid && !plan.expired;
    final allowed = LicenseService.freePlanAllows(
      providerSlug: providerSlug,
      existingCountForProvider:
          accounts.where((a) => a.providerSlug == providerSlug).length,
      hasPaidPlan: paid,
    );
    if (!allowed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(LicenseService.freePlanLimitMessage)),
      );
    }
    return allowed;
  }

  Future<void> _duplicateAccount(AgentAccount a) async {
    if (!await _freePlanGate(a.providerSlug)) return;
    try {
      final copy = await api.createAccount(
        a.providerSlug,
        '${a.displayName} (کپی)',
        websiteUrl: a.websiteUrl,
        region: a.region,
        browser: a.browser,
        requireVpn: a.requireVpn,
      );
      final updated = copy.copyWith(
        model: a.model,
        clearModel: a.model == null,
        instructions: a.instructions,
        clearInstructions: a.instructions == null,
        avatarColor: a.avatarColor,
        clearAvatarColor: a.avatarColor == null,
        departmentId: a.departmentId,
        clearDepartment: a.departmentId == null,
      );
      await api.updateAccount(updated);
      await _activity.record('ایجنت تکثیر شد', updated.displayName);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('«${updated.displayName}» ساخته شد.')),
      );
      _selectAgentById(updated.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تکثیر ناموفق بود: $e')),
        );
      }
    }
  }

  /// Delete flow copied from the dashboard: confirm, delete the
  /// account, record it, and delete the account's own browser
  /// profile store (other accounts' profiles are untouched).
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
    if (ok != true) return;
    if (_selectedAgentId == account.id) _selectedAgentId = null;
    try {
      // Profile FIRST (D17): on profile-delete failure the
      // account stays, with a retryable warning, instead of a
      // "deleted" account whose login survives in an orphaned
      // profile store.
      BackgroundSyncHost.closeAccount(account.id);
      await Future<void>.delayed(const Duration(seconds: 2));
      final profile =
          await ProfileBrowserService.deleteProfile(account.profileName);
      if (!profile.deleted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(
                    'داده‌های مرورگر «${account.displayName}» پاک نشد (${profile.status})؛ حساب نگه داشته شد — ${ProfileBrowserService.deleteFailureHint(profile.status)}')),
          );
        }
        return;
      }
      await api.deleteAccount(account.id);
      await _activity.record('حساب حذف شد', account.displayName);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حذف حساب انجام نشد: $e')),
        );
      }
    }
  }

  // ---------------- Department ⋯ menu ----------------

  Future<void> _onDepartmentMenu(String value, Department dep) async {
    switch (value) {
      case 'add_agent':
        final created = await AccountDialogs.showAddAccount(
          context,
          departmentId: dep.id,
        );
        if (created != null) {
          await _load();
          _selectAgentById(created.id);
        }
        break;
      case 'rename':
        await _renameDepartment(dep);
        break;
      case 'vpn_all':
        await _departmentVpnDialog(dep);
        break;
      case 'mark_read':
        final members =
            accounts.where((a) => a.departmentId == dep.id).toList();
        for (final a in members) {
          if (a.unread) {
            await api.updateAccount(a.copyWith(unread: false));
          }
        }
        await _load();
        break;
      case 'export':
        await _exportDepartment(dep);
        break;
      case 'delete':
        await _deleteDepartment(dep);
        break;
    }
  }

  Future<void> _renameDepartment(Department dep) async {
    final nameController = TextEditingController(text: dep.name);
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تغییر نام دپارتمان'),
          content: TextField(
            controller: nameController,
            decoration:
                const InputDecoration(labelText: 'نام دپارتمان'),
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
    );
    if (result != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) return;
    await _departments.rename(dep.id, name);
    await _load();
  }

  /// One switch, applied to every account in the department.
  Future<void> _departmentVpnDialog(Department dep) async {
    final members =
        accounts.where((a) => a.departmentId == dep.id).toList();
    var value =
        members.isNotEmpty && members.every((a) => a.requireVpn);
    final apply = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text('قفل فیلترشکن — ${dep.name}'),
            content: SwitchListTile(
              title: const Text('فقط با فیلترشکن باز شود'),
              subtitle: const Text(
                  'برای همه ایجنت‌های این دپارتمان اعمال می‌شود.'),
              value: value,
              onChanged: (v) => setDialogState(() => value = v),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('اعمال'),
              ),
            ],
          ),
        ),
      ),
    );
    if (apply != true) return;
    for (final a in members) {
      await api.updateAccount(a.copyWith(requireVpn: value));
    }
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(value
              ? 'قفل فیلترشکن برای همه ایجنت‌های «${dep.name}» روشن شد.'
              : 'قفل فیلترشکن برای همه ایجنت‌های «${dep.name}» خاموش شد.'),
        ),
      );
    }
  }

  /// Export the department + its accounts as one JSON file.
  Future<void> _exportDepartment(Department dep) async {
    final members =
        accounts.where((a) => a.departmentId == dep.id).toList();
    final data = {
      'department': dep.toJson(),
      'accounts': members.map((a) => a.toJson()).toList(),
    };
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'صادر کردن دپارتمان',
      fileName: 'department-${dep.id}.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: utf8.encode(jsonEncode(data)),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(path == null
            ? 'صادر کردن لغو شد.'
            : 'دپارتمان «${dep.name}» صادر شد.'),
      ),
    );
  }

  /// Deleting a department never deletes its agents — they become
  /// ungrouped (their departmentId is cleared).
  Future<void> _deleteDepartment(Department dep) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف دپارتمان'),
        content: Text(
            'دپارتمان «${dep.name}» حذف شود؟ ایجنت‌هایش حذف نمی‌شوند و بدون دپارتمان می‌مانند.'),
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
    if (ok != true) return;
    try {
      // Ungroup FIRST (D31, same order as departments_screen):
      // deleting first left half the members grouped on a throw.
      // The store enforces the same cleanup when passed the api
      // (E21), so either path is safe — this call uses it.
      await _departments.delete(dep.id, api: api);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('دپارتمان «${dep.name}» حذف شد.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'حذف دپارتمان کامل انجام نشد — بعضی ایجنت‌ها ممکن است هنوز گروه‌بندی شده باشند: $e')),
        );
      }
      await _load();
    }
  }

  // ---------------- Sidebar ----------------

  bool _sectionExpanded(String key) =>
      _expandedSections.contains(key) || _query.isNotEmpty;

  Future<void> _toggleSection(String key) async {
    if (!_expandedSections.contains(key) &&
        _userSectionLocked(key)) {
      final ok = await _unlockSection(
          key, _sectionTitle(key, key));
      if (!ok || !mounted) return;
    }
    setState(() {
      if (_expandedSections.contains(key)) {
        _expandedSections.remove(key);
      } else {
        _expandedSections.add(key);
      }
    });
  }

  /// Advanced-mode 3D wrap (Item 3, D1/D2): the SINGLE gate for
  /// the whole menu. In Simple mode (`advancedMode == false`)
  /// this returns [child] untouched — the exact current flat
  /// glass tree, zero transforms, zero animations. In Advanced
  /// mode it wraps the card in [AnimatedMenuCard] with the next
  /// staggered entry slot over the menu's one shared controller.
  /// Every menu row in this file goes through here ([_menuCard]
  /// covers all nav/section/locked cards; [_agentRow],
  /// [_conferenceRow] and [_emptyCreateButton] call it too), so
  /// no call site's signature or onTap/visibility/lock behaviour
  /// changes — only the visual rendering.
  Widget _advancedMenuWrap(Widget child) {
    if (!settings.advancedMode) return child;
    final controller = _menuAnimController;
    final index = _menuCardIndex++;
    return AnimatedMenuCard(
      enabled: true,
      entry: controller == null
          ? null
          : menuEntryAnimation(controller, index),
      child: child,
    );
  }

  /// Full-width glass menu card — the one shape every sidebar
  /// section uses (same as the "خانه" card): a 40px icon
  /// circle, bold white title, grey-lavender subtitle, and a
  /// chevron on the edge. [gold] gives the gold avatar circle
  /// (Home / Council). [trailing] replaces the chevron, e.g.
  /// with an expand arrow or a gold "+" for empty sections.
  Widget _menuCard({
    String? sectionId,
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
    bool active = false,
    bool goldAvatar = false,
    bool gold = false,
    bool verifiedBadge = false,
    Widget? trailing,
  }) {
    // The card itself is unchanged; the 3D treatment (Advanced
    // mode only) is applied by [_advancedMenuWrap] below, so
    // Simple mode keeps this exact tree.
    final card = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        // Item 4 — long-press a section card to set its
        // photo/GIF. Sub-rows pass no sectionId, so they
        // keep tap-only behaviour.
        onLongPress: sectionId == null
            ? null
            : () => _editSectionImage(sectionId),
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: PurpleStyle.cardFill
                .withOpacity(active ? 0.65 : 0.45),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color: Colors.white
                    .withOpacity(active ? 0.25 : 0.10)),
          ),
          child: Row(
            children: [
              // Item 4 — custom section image (photo or GIF)
              // when set, the plain icon circle otherwise.
              SectionImageView(
                imagePath: sectionId == null
                    ? null
                    : _sectionImages[sectionId],
                icon: icon,
                gold: gold,
                goldAvatar: goldAvatar,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (verifiedBadge)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 5),
                          const VerifiedBadge(size: 16),
                        ],
                      )
                    else
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: PurpleStyle.labelText,
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              trailing ??
                  const Icon(Icons.chevron_left,
                      color: PurpleStyle.faintText, size: 18),
            ],
          ),
        ),
      ),
    );
    return _advancedMenuWrap(card);
  }

  /// Small gold "+" circle shown on an empty section's card;
  /// taps create the first item instead of toggling the section.
  Widget _cardAddButton(VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: Material(
        color: PurpleStyle.warnAmber,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: const Padding(
            padding: EdgeInsets.all(5),
            child: Icon(Icons.add,
                color: PurpleStyle.bgMid, size: 16),
          ),
        ),
      ),
    );
  }

  /// Beautiful full-width create button shown under an empty
  /// section's card (glass card + gold "+" circle + label +
  /// chevron), replacing the old grey empty text.
  Widget _emptyCreateButton({
    required String label,
    required VoidCallback onTap,
  }) {
    final button = Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: PurpleStyle.glass(radius: 16),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: PurpleStyle.warnAmber,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: PurpleStyle.warnAmber.withOpacity(0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(Icons.add,
                    color: PurpleStyle.bgMid, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              const Icon(Icons.chevron_left,
                  color: PurpleStyle.faintText, size: 18),
            ],
          ),
        ),
      ),
    );
    return _advancedMenuWrap(button);
  }

  /// A section header is now a [_menuCard] too: tapping it
  /// toggles the section open/closed (expand arrow on the
  /// edge), and the counter stays as its subtitle ("• N").
  /// [onAdd] puts a gold "+" on the card when the section is
  /// empty, so the first item can be created right from it.
  Widget _sectionHeader(
    String key,
    String title,
    int count, {
    required IconData icon,
    VoidCallback? onAdd,
  }) {
    final expanded = _sectionExpanded(key);
    return _menuCard(
      sectionId: key,
      icon: icon,
      // Remote title/subtitle overrides win when the file sets
      // them; otherwise the app title and the live '• N' count.
      title: _sectionTitle(key, title),
      subtitle: _sectionSubtitle(key, '• $count'),
      onTap: () => _toggleSection(key),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onAdd != null) _cardAddButton(onAdd),
          Icon(
            expanded
                ? Icons.keyboard_arrow_up
                : Icons.keyboard_arrow_down,
            color: PurpleStyle.labelText,
            size: 18,
          ),
        ],
      ),
    );
  }

  /// Agents matching the search (name, provider label, or the
  /// text of their last thread message), minus hidden ones
  /// unless the user asked to see them.
  List<AgentAccount> get _visibleAgents {
    final q = _query.trim().toLowerCase();
    return accounts.where((a) {
      if (a.hidden && !_showHiddenAgents) return false;
      if (q.isEmpty) return true;
      final name = a.displayName.toLowerCase();
      final provider =
          (providerLabels[a.providerSlug] ?? a.providerSlug)
              .toLowerCase();
      if (name.contains(q) || provider.contains(q)) return true;
      final last = lastMessages[a.id]?.text.toLowerCase() ?? '';
      return last.contains(q);
    }).toList();
  }

  List<ConferenceRoom> get _visibleConferences {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return conferences;
    return conferences
        .where((r) => r.title.toLowerCase().contains(q))
        .toList();
  }

  Widget _sidebar() {
    // Advanced-mode stagger order: restart the card counter so
    // the entry animation runs top-to-bottom on every sidebar
    // build (the counter only advances in Advanced mode).
    _menuCardIndex = 0;
    final hiddenCount = accounts.where((a) => a.hidden).length;
    final appAccounts = accounts
        .where((a) =>
            providerInfoFor(a.providerSlug)?.kind == 'app')
        .toList();
    final driveAccount = _accountByProvider('drive');
    // Home-menu sections, keyed by section id for the remote
    // config (app_sections.json, edited from the bot): a hidden
    // section is left out entirely, a locked section becomes a
    // single locked card (its body never renders), and the rest
    // keep their app behaviour. Built in the default order;
    // [_orderedSidebarParts] re-orders by the remote `order`.
    final parts = <String, List<Widget>>{};
    if (_sectionVisible('home')) {
      parts['home'] = [
        if (_sectionLocked('home'))
          _lockedMenuCard(
            sectionId: 'home',
            icon: Icons.home,
            title: _sectionTitle('home', 'خانه'),
            subtitle:
                _sectionSubtitle('home', 'خلاصه روزت و آمار'),
          )
        else
          _navRow(
            sectionId: 'home',
            icon: Icons.home,
            title: _sectionTitle('home', 'خانه'),
            subtitle:
                _sectionSubtitle('home', 'خلاصه روزت و آمار'),
            active: _selectedAgentId == null &&
                _selectedConferenceId == null,
            onTap: _goHome,
          ),
      ];
    }
    if (_sectionVisible('council')) {
      // Council at the top level, like Home: always visible,
      // never hidden inside a collapsed section. Opens the
      // council home screen, which owns the lock / activation /
      // daily-quota logic. A remote lock takes precedence.
      parts['council'] = [
        if (_sectionLocked('council'))
          _lockedMenuCard(
            sectionId: 'council',
            icon: Icons.forum,
            title: _sectionTitle(
                'council', 'شورای مشاوره هوش مصنوعی'),
            subtitle:
                _sectionSubtitle('council', _councilSubtitle),
            gold: true,
            verifiedBadge: true,
          )
        else
          _navRow(
            sectionId: 'council',
            icon: Icons.forum,
            title: _sectionTitle(
                'council', 'شورای مشاوره هوش مصنوعی'),
            subtitle:
                _sectionSubtitle('council', _councilSubtitle),
            gold: true,
            verifiedBadge: true,
            onTap: () => _openSection('council',
                _sectionTitle('council', 'شورا'),
                const CouncilHomeScreen()),
          ),
      ];
    }
    if (_sectionVisible('agents')) {
      if (_sectionLocked('agents')) {
        parts['agents'] = [
          _lockedMenuCard(
            sectionId: 'agents',
            icon: Icons.smart_toy,
            title: _sectionTitle('agents', 'ایجنت‌ها'),
            subtitle: _sectionSubtitle(
                'agents', '• ${_visibleAgents.length}'),
          ),
        ];
      } else {
        parts['agents'] = [
          _sectionHeader(
            'agents',
            'ایجنت‌ها',
            _visibleAgents.length,
            icon: Icons.smart_toy,
            // Empty: a gold "+" on the card opens the
            // add-account dialog (same as "گفت‌وگوی جدید").
            onAdd: accounts.isEmpty ? _addAgentFromEmpty : null,
          ),
          if (_sectionExpanded('agents') &&
              !_userSectionLocked('agents')) ...[
            ..._agentsSectionBody(hiddenCount),
          ],
        ];
      }
    }
    if (_sectionVisible('groups')) {
      if (_sectionLocked('groups')) {
        parts['groups'] = [
          _lockedMenuCard(
            sectionId: 'groups',
            icon: Icons.groups,
            title: _sectionTitle('groups', 'گروه‌ها'),
            subtitle: _sectionSubtitle(
                'groups', '• ${_visibleConferences.length}'),
          ),
        ];
      } else {
        parts['groups'] = [
          _sectionHeader(
            'groups',
            'گروه‌ها',
            _visibleConferences.length,
            icon: Icons.groups,
            // Empty: a gold "+" on the card opens the
            // create-conference dialog.
            onAdd: conferences.isEmpty ? _createConference : null,
          ),
          if (_sectionExpanded('groups') &&
              !_userSectionLocked('groups')) ...[
            ..._groupsSectionBody(),
          ],
        ];
      }
    }
    if (_sectionVisible('automations')) {
      parts['automations'] = [
        if (_sectionLocked('automations'))
          _lockedMenuCard(
            sectionId: 'automations',
            icon: Icons.schedule,
            title:
                _sectionTitle('automations', 'خودکارسازی‌ها'),
            subtitle: _sectionSubtitle(
              'automations',
              reminders.isEmpty
                  ? 'یادآوری تنظیم نشده است'
                  : '${reminders.length} یادآور',
            ),
          )
        else
          // Automations is a direct card now (no header +
          // nested row): tapping it opens the page.
          _navRow(
            sectionId: 'automations',
            icon: Icons.schedule,
            title:
                _sectionTitle('automations', 'خودکارسازی‌ها'),
            subtitle: _sectionSubtitle(
              'automations',
              reminders.isEmpty
                  ? 'یادآوری تنظیم نشده است'
                  : '${reminders.length} یادآور',
            ),
            onTap: () => _openSection('automations',
                _sectionTitle('automations', 'خودکارسازی‌ها'),
                AutomationsScreen()),
          ),
      ];
    }
    if (_sectionVisible('apps')) {
      if (_sectionLocked('apps')) {
        parts['apps'] = [
          _lockedMenuCard(
            sectionId: 'apps',
            icon: Icons.apps,
            title: _sectionTitle('apps', 'اپ‌های متصل'),
            subtitle: _sectionSubtitle(
                'apps', '• ${appAccounts.length + 1}'),
          ),
        ];
      } else {
        parts['apps'] = [
          _sectionHeader(
            'apps',
            'اپ‌های متصل',
            appAccounts.length + 1,
            icon: Icons.apps,
          ),
          if (_sectionExpanded('apps') &&
              !_userSectionLocked('apps')) ...[
            _navRow(
              icon: Icons.apps,
              title: 'همه اپ‌ها',
              subtitle: 'مدیریت اپ‌های متصل',
              onTap: () => _pushAndReload(AppsScreen()),
            ),
            for (final a in appAccounts) _agentRow(a),
          ],
        ];
      }
    }
    if (_sectionVisible('cloud')) {
      if (_sectionLocked('cloud')) {
        parts['cloud'] = [
          _lockedMenuCard(
            sectionId: 'cloud',
            icon: Icons.cloud,
            title: _sectionTitle('cloud', 'فضای ابری من'),
            subtitle: _sectionSubtitle('cloud', '• 2'),
          ),
        ];
      } else {
        parts['cloud'] = [
          _sectionHeader(
            'cloud',
            'فضای ابری من',
            2,
            icon: Icons.cloud,
          ),
          if (_sectionExpanded('cloud') &&
              !_userSectionLocked('cloud')) ...[
            if (driveAccount != null)
              _agentRow(driveAccount)
            else
              _navRow(
                icon: Icons.cloud,
                title: 'Google Drive',
                subtitle:
                    'هنوز درایو اضافه نشده است — برای افزودن بزنید',
                onTap: () async {
                  final created =
                      await AccountDialogs.showAddAccount(
                    context,
                    initialProvider: 'drive',
                  );
                  if (created != null) {
                    await _load();
                    _selectAgentById(created.id);
                  }
                },
              ),
            _navRow(
              icon: Icons.apps,
              title: 'مدیریت اپ‌ها',
              subtitle: 'افزودن و مدیریت اپ‌های متصل',
              onTap: () => _pushAndReload(AppsScreen()),
            ),
          ],
        ];
      }
    }
    if (settings.showHelperAgent && _sectionVisible('guide')) {
      parts['guide'] = [
        if (_sectionLocked('guide'))
          _lockedMenuCard(
            sectionId: 'guide',
            icon: Icons.help_outline,
            title: _sectionTitle('guide', 'راهنمای TurkBot'),
            subtitle:
                _sectionSubtitle('guide', 'راهنمای کامل برنامه'),
            goldAvatar: true,
          )
        else
          _navRow(
            sectionId: 'guide',
            icon: Icons.help_outline,
            title: _sectionTitle('guide', 'راهنمای TurkBot'),
            subtitle:
                _sectionSubtitle('guide', 'راهنمای کامل برنامه'),
            goldAvatar: true,
            onTap: () => _openSection('guide',
                _sectionTitle('guide', 'راهنما'), GuideScreen()),
          ),
      ];
    }
    // Support: next to the guide card; hidden only when the
    // remote config hides it.
    if (_sectionVisible('support')) {
      parts['support'] = [
        if (_sectionLocked('support'))
          _lockedMenuCard(
            sectionId: 'support',
            icon: Icons.support_agent,
            title: _sectionTitle('support', 'پشتیبانی'),
            subtitle: _sectionSubtitle(
                'support', 'واتساپ و روبیکا — Aref_5G'),
          )
        else
          _navRow(
            sectionId: 'support',
            icon: Icons.support_agent,
            title: _sectionTitle('support', 'پشتیبانی'),
            subtitle: _sectionSubtitle(
                'support', 'واتساپ و روبیکا — Aref_5G'),
            onTap: () => _openSection('support',
                _sectionTitle('support', 'پشتیبانی'),
                const SupportScreen()),
          ),
      ];
    }
    // Notes: next to the support card; hidden only when the
    // remote config hides it.
    if (_sectionVisible('notes')) {
      parts['notes'] = [
        if (_sectionLocked('notes'))
          _lockedMenuCard(
            sectionId: 'notes',
            icon: Icons.edit_note,
            title: _sectionTitle('notes', 'یادداشت‌ها'),
            subtitle: _sectionSubtitle(
                'notes', '$_notesCount یادداشت'),
          )
        else
          _navRow(
            sectionId: 'notes',
            icon: Icons.edit_note,
            title: _sectionTitle('notes', 'یادداشت‌ها'),
            subtitle: _sectionSubtitle(
                'notes', '$_notesCount یادداشت'),
            onTap: () => _openSection('notes',
                _sectionTitle('notes', 'یادداشت‌ها'),
                const NotesScreen()),
          ),
      ];
    }
    return Container(
      color: Color(settings.sidebarColor),
      child: Column(
        children: [
          if (settings.sidebarImagePath != null)
            SizedBox(
              height: 72,
              width: double.infinity,
              child: Image.file(
                File(settings.sidebarImagePath!),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const SizedBox.shrink(),
              ),
            ),
          _sidebarHeader(),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Container(
              decoration: PurpleStyle.glass(radius: 16),
              child: TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(color: PurpleStyle.titleText),
                decoration: const InputDecoration(
                  hintText: 'جست‌وجو',
                  hintStyle: TextStyle(color: PurpleStyle.faintText),
                  prefixIcon:
                      Icon(Icons.search, color: PurpleStyle.labelText),
                  border: InputBorder.none,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 8),
              children: _orderedSidebarParts(parts),
            ),
          ),
          const Divider(height: 1, color: Colors.white12),
          _sidebarFooter(),
        ],
      ),
    );
  }

  AgentAccount? _accountByProvider(String slug) {
    for (final a in accounts) {
      if (a.providerSlug == slug) return a;
    }
    return null;
  }

  /// True on Android/iOS — the device label is «این گوشی» there,
  /// «این کامپیوتر» on Windows (same rule as Settings).
  bool get _isMobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  String get _deviceLabel => _isMobile ? 'این گوشی' : 'این کامپیوتر';

  /// Sidebar header: the "این گوشی / این کامپیوتر ▾" menu and the gold "+".
  Widget _sidebarHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: PopupMenuButton<String>(
              tooltip: _deviceLabel,
              onSelected: _onComputerSelected,
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'computer_assistant',
                  child: Text('دستیار کامپیوتر'),
                ),
                const PopupMenuItem(
                  value: 'devices',
                  child: Text('دستگاه‌ها'),
                ),
                PopupMenuItem(
                  value: 'computer_settings',
                  child: Text('تنظیمات $_deviceLabel'),
                ),
              ],
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _deviceLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down,
                      color: PurpleStyle.labelText),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'افزودن',
            onSelected: _onPlusSelected,
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'new_chat',
                child: Text('گفت‌وگوی جدید'),
              ),
              PopupMenuItem(
                value: 'new_agent',
                child: Text('ایجنت جدید'),
              ),
              PopupMenuItem(
                value: 'new_group',
                child: Text('گروه جدید'),
              ),
              PopupMenuItem(
                value: 'new_department',
                child: Text('افزودن دپارتمان'),
              ),
              PopupMenuItem(
                value: 'templates',
                child: Text('قالب‌ها'),
              ),
              PopupMenuItem(
                value: 'import',
                child: Text('وارد کردن...'),
              ),
            ],
            child: Container(
              decoration: BoxDecoration(
                color: PurpleStyle.warnAmber,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: PurpleStyle.warnAmber.withOpacity(0.35),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(8),
              child: const Icon(Icons.add,
                  color: PurpleStyle.bgMid, size: 20),
            ),
          ),
        ],
      ),
    );
  }

  /// Footer: profile row (opens the profile menu) + gear.
  /// Footer: profile row (opens the profile menu) + gear.
  /// Remote `account` section: hidden hides the profile row
  /// (the gear stays), locked shows it with a lock icon and
  /// tapping it only says «این بخش قفل است». The remote title
  /// override replaces the displayed name line and the subtitle
  /// override replaces 'حساب شما'.
  Widget _sidebarFooter() {
    // 1.1.70: separate bottom «منو» entry -> منوی خانه grid
    // (wide/PC + old style; new style has it in bottom nav).
    final menuButton = IconButton(
      icon: const Icon(Icons.grid_view, color: PurpleStyle.labelText),
      tooltip: 'منوی خانه — همه بخش‌ها',
      onPressed: () => _pushAndReload(const HomeOverlayScreen()),
    );
    final gear = IconButton(
      icon: const Icon(Icons.settings,
          color: PurpleStyle.labelText),
      tooltip: 'تنظیمات',
      onPressed: () => _pushAndReload(SettingsScreen()),
    );
    if (!_sectionVisible('account')) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
        child: Row(
          children: [
            const Spacer(),
            menuButton,
            gear,
          ],
        ),
      );
    }
    final profileRow = Row(
      children: [
        // The user's own photo when one is set (Settings →
        // profile photo), otherwise the first letter of the
        // name on the purple accent — same shared avatar as
        // everywhere else, never a hand-built letter circle.
        CouncilAvatar(
          avatarPath: settings.userAvatarPath,
          name: settings.userName,
          avatarColor: PurpleStyle.accent.value,
          radius: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _sectionTitle('account', settings.userName),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                _sectionSubtitle('account', 'حساب شما'),
                style: const TextStyle(
                  color: PurpleStyle.labelText,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        if (_sectionLocked('account'))
          const Icon(Icons.lock,
              color: PurpleStyle.labelText, size: 18),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      child: Row(
        children: [
          Expanded(
            child: _sectionLocked('account')
                ? InkWell(
                    onTap: _showSectionLocked,
                    child: profileRow,
                  )
                : PopupMenuButton<String>(
                    tooltip: 'منو',
                    onSelected: _onProfileSelected,
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                          value: 'profile', child: Text('شما')),
                      PopupMenuItem(
                          value: 'devices',
                          child: Text('دستگاه‌ها')),
                      PopupMenuItem(
                          value: 'settings',
                          child: Text('تنظیمات')),
                      PopupMenuItem(
                          value: 'automations',
                          child: Text('خودکارسازی‌ها')),
                      PopupMenuItem(
                          value: 'team_map',
                          child: Text('نقشه تیم')),
                      PopupMenuItem(
                          value: 'published_apps',
                          child: Text('اپ‌های منتشرشده')),
                      PopupMenuItem(
                          value: 'skills', child: Text('مهارت‌ها')),
                      PopupMenuItem(
                          value: 'plan', child: Text('پلن و پرداخت')),
                      PopupMenuItem(
                          value: 'geo', child: Text('تغییر محل')),
                      PopupMenuItem(
                          value: 'notifications',
                          child: Text('اعلان‌ها')),
                      PopupMenuItem(
                          value: 'guide', child: Text('راهنما')),
                      PopupMenuItem(
                          value: 'apps', child: Text('اپ‌ها')),
                    ],
                    child: profileRow,
                  ),
          ),
          menuButton,
          gear,
        ],
      ),
    );
  }

  /// Agents section body: pinned first, then department groups
  /// (each with its ⋯ menu), then ungrouped agents at the bottom.
  /// While searching, the list is flat (no grouping).
  List<Widget> _agentsSectionBody(int hiddenCount) {
    final visible = _visibleAgents;
    if (visible.isEmpty) {
      // Truly empty (no agents at all): a beautiful create
      // button instead of grey text. A search with no match
      // keeps its small note — there is nothing to create there.
      if (accounts.isEmpty) {
        return [
          _emptyCreateButton(
            label: 'افزودن اولین ایجنت',
            onTap: _addAgentFromEmpty,
          ),
        ];
      }
      return [
        const Padding(
          padding:
              EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Text(
            'ایجنت‌ای با این مشخصات پیدا نشد.',
            style: TextStyle(color: PurpleStyle.labelText),
          ),
        ),
      ];
    }
    final pinned = visible.where((a) => a.pinned).toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final rest = visible.where((a) => !a.pinned).toList();
    final widgets = <Widget>[
      for (final a in pinned) _agentRow(a),
    ];
    if (_query.trim().isEmpty) {
      for (final dep in departments) {
        final members =
            rest.where((a) => a.departmentId == dep.id).toList();
        widgets.add(_departmentHeaderRow(dep, members.length));
        for (final a in members) {
          widgets.add(_agentRow(a));
        }
      }
      final ungrouped = rest
          .where((a) =>
              a.departmentId == null ||
              !departments.any((d) => d.id == a.departmentId))
          .toList();
      if (ungrouped.isNotEmpty && departments.isNotEmpty) {
        widgets.add(const Padding(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 2),
          child: Text(
            'بدون دپارتمان',
            style: TextStyle(
              color: PurpleStyle.labelText,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
        ));
      }
      for (final a in ungrouped) {
        widgets.add(_agentRow(a));
      }
    } else {
      for (final a in rest) {
        widgets.add(_agentRow(a));
      }
    }
    if (hiddenCount > 0) {
      widgets.add(
        Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: SwitchListTile(
            title: const Text(
              'نمایش ایجنت‌های پنهان',
              style: TextStyle(color: PurpleStyle.labelText),
            ),
            value: _showHiddenAgents,
            onChanged: (v) => setState(() => _showHiddenAgents = v),
            dense: true,
          ),
        ),
      );
    }
    return widgets;
  }

  Widget _departmentHeaderRow(Department dep, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: Color(dep.color),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${dep.name} • $count',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz,
                color: PurpleStyle.labelText, size: 18),
            tooltip: 'منوی دپارتمان',
            onSelected: (v) => _onDepartmentMenu(v, dep),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'add_agent',
                child: Text('افزودن ایجنت'),
              ),
              PopupMenuItem(
                value: 'rename',
                child: Text('تغییر نام'),
              ),
              PopupMenuItem(
                value: 'vpn_all',
                child: Text('قفل فیلترشکن برای همه'),
              ),
              PopupMenuItem(
                value: 'mark_read',
                child: Text('علامت خوانده‌شده برای همه'),
              ),
              PopupMenuItem(
                value: 'export',
                child: Text('صادر کردن دپارتمان'),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Text('حذف دپارتمان'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _groupsSectionBody() {
    final visible = _visibleConferences;
    if (visible.isEmpty) {
      // Truly empty (no conferences at all): a beautiful create
      // button instead of grey text. A search with no match
      // keeps its small note — there is nothing to create there.
      if (conferences.isEmpty) {
        return [
          _emptyCreateButton(
            label: 'ساخت کنفرانس',
            onTap: _createConference,
          ),
        ];
      }
      return [
        const Padding(
          padding:
              EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Text(
            'کنفرانسی با این مشخصات پیدا نشد.',
            style: TextStyle(color: PurpleStyle.labelText),
          ),
        ),
      ];
    }
    return [for (final r in visible) _conferenceRow(r)];
  }

  /// One roster row (~64–72px): coloured avatar, bold name,
  /// grey subtitle (last message, else status), time on the side,
  /// a gold dot for unread and a pin icon for pinned. Tap opens
  /// the chat; long-press / right-click opens the context menu.
  Widget _agentRow(AgentAccount a) {
    final active = _selectedAgentId == a.id;
    final h = settings.density == 'compact' ? 56.0 : 68.0;
    final last = lastMessages[a.id];
    final subtitle = (last != null && last.text.trim().isNotEmpty)
        ? last.text.trim()
        : _statusText(a);
    final time = a.lastActivityAt == null
        ? '—'
        : persianRelativeTime(a.lastActivityAt!);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: GestureDetector(
        onLongPressStart: (d) => _showAgentMenu(a, d.globalPosition),
        onSecondaryTapDown: (d) =>
            _showAgentMenu(a, d.globalPosition),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            if (active && _isWide) {
              _goHome();
              return;
            }
            _selectAgent(a);
          },
          child: Container(
            height: h,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: active
                  ? Colors.white.withOpacity(0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                ServiceAvatar.forAccount(a, radius: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              a.displayName,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (a.pinned)
                            const Icon(
                              Icons.push_pin,
                              size: 14,
                              color: PurpleStyle.labelText,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: PurpleStyle.labelText,
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      time,
                      style: const TextStyle(
                        color: PurpleStyle.faintText,
                        fontSize: 11,
                      ),
                    ),
                    if (a.unread) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: PurpleStyle.warnAmber,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return _advancedMenuWrap(row);
  }

  Widget _conferenceRow(ConferenceRoom r) {
    final active = _selectedConferenceId == r.id;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _selectConference(r),
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? Colors.white.withOpacity(0.08)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: PurpleStyle.accent.withOpacity(0.25),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.groups,
                    color: PurpleStyle.lavender, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_stageLabel(r)} • ${r.memberIds.length} عضو',
                      style: const TextStyle(
                        color: PurpleStyle.labelText,
                        fontSize: 13,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return _advancedMenuWrap(row);
  }

  /// A navigation row is a [_menuCard]: the same full-width
  /// glass card as every other sidebar section (Home, Council,
  /// guide, apps, drive...). Kept as a thin wrapper so existing
  /// call sites do not change.
  Widget _navRow({
    String? sectionId,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool active = false,
    bool goldAvatar = false,
    // Gold avatar circle + gold icon (council). Unlike
    // [goldAvatar] (the guide "؟" badge) this keeps the icon.
    bool gold = false,
    bool verifiedBadge = false,
  }) {
    return _menuCard(
      sectionId: sectionId,
      icon: icon,
      title: title,
      subtitle: subtitle,
      onTap: onTap,
      active: active,
      goldAvatar: goldAvatar,
      gold: gold,
      verifiedBadge: verifiedBadge,
    );
  }

  // ---------------- Main pane: home / brief view ----------------

  Widget _mainPane() {
    final agent = _selectedAgent;
    if (agent != null) {
      return AgentChatScreen(
        account: agent,
        onAccountChanged: _load,
        // §5: embedded in the pane, the chat's back button must
        // go Home (clear the selection) — pop has nothing to pop.
        onBack: _goHome,
      );
    }
    final room = _selectedConference;
    if (room != null) {
      return ConferenceDetailScreen(
        room: room,
        accounts: accounts,
        // §5: same as above — the room's back button goes Home.
        onBack: _goHome,
      );
    }
    return _homeView();
  }

  Widget _homeView() {
    final recent = activities.take(5).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        const MonthlyUsageBar(),
        // Plan status FIRST, at the top of the home page: which
        // plan the user is on and how much time is left.
        if (settings.dashboardStyleNew) _dashboardGreeting(),
        const SizedBox(height: 12),
        _planCard(),
        if (_announcement != null) ...[
          const SizedBox(height: 12),
          // The banner fades out (400 ms) on dismiss instead of
          // vanishing at once; it is removed when the fade ends
          // (see [_dismissAnnouncement]).
          AnimatedOpacity(
            opacity: _announcementVisible ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 400),
            onEnd: () {
              if (!_announcementVisible && mounted) {
                setState(() => _announcement = null);
              }
            },
            child: _announcementBanner(),
          ),
        ],
        if (briefItems.isNotEmpty) ...[
          const SizedBox(height: 20),
          PurpleStyle.sectionHeader('خلاصه روزت'),
          const SizedBox(height: 12),
          for (final item in briefItems) _briefCard(item),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            _statCard(
              icon: Icons.group,
              label: 'پیام‌های جدید',
              value: '$_unreadNotifications',
              onSeeMore: () =>
                  _pushAndReload(const NotificationsScreen()),
            ),
            const SizedBox(width: 12),
            _statCard(
              icon: Icons.autorenew,
              label: 'اپ‌های فعال',
              value: '${accounts.where((a) => a.status == 'connected').length}',
              onSeeMore: () {
                final apps = accounts
                    .where((a) =>
                        a.status == 'connected' &&
                        providerInfoFor(a.providerSlug)?.kind == 'app')
                    .toList();
                _showStatList('اپ‌های فعال',
                    _agentTiles(apps.isEmpty
                        ? accounts
                            .where((a) => a.status == 'connected')
                            .toList()
                        : apps));
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _statCard(
              icon: Icons.check_circle,
              label: 'ایجنت‌های فعال',
              value: '$_activeAgents',
              onSeeMore: () {
                final connected = accounts
                    .where((a) => a.status == 'connected')
                    .toList();
                _showStatList('ایجنت‌های فعال',
                    _agentTiles(connected.isEmpty ? accounts : connected));
              },
            ),
            const SizedBox(width: 12),
            _statCard(
              icon: Icons.analytics,
              label: 'موفقیت',
              value: '$_successRate٪',
              onSeeMore: () => _pushAndReload(AnalyticsScreen()),
            ),
          ],
        ),
        const SizedBox(height: 24),
        const SizedBox(height: 24),
        if (settings.dashboardStyleNew)
          PurpleStyle.sectionHeader('بخش کشورها'),
        const SizedBox(height: 12),
        for (final country in <String>{
          for (final a in accounts) a.countryLabelFa
        })
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            decoration: PurpleStyle.glass(radius: 20),
            child: ExpansionTile(
              leading: const Icon(Icons.public, color: PurpleStyle.lavender),
              title: Text(country,
                  style: const TextStyle(
                      color: PurpleStyle.titleText,
                      fontWeight: FontWeight.bold)),
              children: [
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  onReorder: (oldIndex, newIndex) {
                    setState(() {
                      final items = accounts
                          .where((a) => a.countryLabelFa == country)
                          .toList();
                      if (newIndex > oldIndex) newIndex--;
                      final moved = items.removeAt(oldIndex);
                      items.insert(newIndex, moved);
                      accounts = [
                        ...accounts
                            .where((a) => a.countryLabelFa != country),
                        ...items,
                      ];
                    });
                    // Manual drag order persists and wins over
                    // usage sorting (1.1.70).
                    UsagePriorityService.saveManualOrder(
                        accounts.map((a) => a.id).toList());
                  },
                  children: [
                    for (final a in accounts
                        .where((a) => a.countryLabelFa == country))
                      ListTile(
                        key: ValueKey(a.id),
                        leading: const Icon(Icons.smart_toy,
                            color: PurpleStyle.lavender),
                        title: Text(
                            a.displayName.trim().isEmpty
                                ? a.providerSlug
                                : a.displayName,
                            style: const TextStyle(
                                color: PurpleStyle.titleText)),
                        subtitle: Text(
                            a.status == 'connected' ? 'فعال' : a.status,
                            style: const TextStyle(
                                color: PurpleStyle.labelText)),
                        trailing: a.unread
                            ? const Badge(label: Text('جدید'))
                            : null,
                        onTap: () => _selectAgent(a),
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        PurpleStyle.sectionHeader('اقدامات سریع'),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _quickAction(
                icon: Icons.person_add,
                label: 'افزودن حساب',
                onTap: () async {
                  final created =
                      await AccountDialogs.showAddAccount(context);
                  if (created != null) {
                    await _load();
                    _selectAgentById(created.id);
                  }
                },
              ),
              _quickAction(
                icon: Icons.language,
                label: 'افزودن وب‌سایت',
                onTap: () async {
                  final created =
                      await AccountDialogs.showAddAccount(
                    context,
                    initialProvider: 'generic',
                  );
                  if (created != null) {
                    await _load();
                    _selectAgentById(created.id);
                  }
                },
              ),
              _quickAction(
                icon: Icons.groups,
                label: 'کنفرانس جدید',
                onTap: _createConference,
              ),
              _quickAction(
                icon: Icons.forum,
                label: 'شورا',
                onTap: () =>
                    _pushAndReload(const CouncilHomeScreen()),
              ),
              _quickAction(
                icon: Icons.analytics,
                label: 'مشاهده آمار',
                onTap: () => _pushAndReload(AnalyticsScreen()),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        PurpleStyle.sectionHeader(
          'فعالیت‌های اخیر',
          actionLabel: 'مشاهده همه',
          onAction: () => _pushAndReload(ActivityScreen()),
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

  Widget _briefCard(BriefItem item) {
    final icon = switch (item.kind) {
      'login' => Icons.login,
      'reminder' => Icons.alarm,
      'conference' => Icons.groups,
      _ => Icons.campaign,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: PurpleStyle.glass(radius: 16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _onBriefTap(item),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: PurpleStyle.accent.withOpacity(0.25),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon,
                    color: PurpleStyle.lavender, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: const TextStyle(
                        color: PurpleStyle.titleText,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (item.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.subtitle,
                        style: const TextStyle(
                            color: PurpleStyle.labelText),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              // Login items get the "I logged in ✓" button right
              // here on the home dashboard (the user never found
              // the same button inside the agent chat). Other
              // items keep the chevron.
              if (item.kind == 'login')
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: PurpleStyle.okGreen,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => _markAccountLoggedIn(item),
                  child: const Text('وارد شدم ✓',
                      style: TextStyle(fontSize: 12)),
                )
              else
                const Icon(Icons.chevron_left,
                    color: PurpleStyle.labelText, size: 18),
            ],
          ),
        ),
      ),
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
      onTap: _onAnnouncementTap,
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF7C4DFF), Color(0xFFB388FF)],
          ),
          borderRadius:
              BorderRadius.circular(PurpleStyle.cardRadius),
          border: Border.all(
              color: const Color(0xFFFFD54F).withOpacity(0.6)),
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
  /// Plan status at the TOP of the home page: which plan the user
  /// is on and how much time is left. Free daily plan shows the
  /// live countdown (ticked every 5s by the trial timer); a
  /// license shows its plan name and days left (lifetime shows
  /// no expiry). An expired stored license is noted, and the
  /// free plan is what actually applies. Tapping opens the
  /// license / plan screen.
  Widget _dashboardGreeting() {
    final now = DateTime.now();
    const weekdays = ['دوشنبه','سه‌شنبه','چهارشنبه','پنجشنبه','جمعه','شنبه','یکشنبه'];
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('سلام، ${settings.userName}! 👋',
                  style: const TextStyle(
                      color: PurpleStyle.titleText,
                      fontSize: 24,
                      fontWeight: FontWeight.bold)),
              Text('امروز ${weekdays[now.weekday - 1]} — خوش اومدی',
                  style: const TextStyle(color: PurpleStyle.labelText)),
            ],
          ),
        ),
        // «منو» at the TOP (1.1.71): opens منوی خانه stepwise.
        InkWell(
          onTap: () => _pushAndReload(const HomeOverlayScreen()),
          child: Container(
            decoration: BoxDecoration(
                color: PurpleStyle.cardFill.withOpacity(0.65),
                borderRadius: BorderRadius.circular(16)),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.grid_view, color: PurpleStyle.lavender, size: 20),
              SizedBox(width: 6),
              Text('منو',
                  style: TextStyle(
                      color: PurpleStyle.lavender,
                      fontWeight: FontWeight.bold)),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        PopupMenuButton<String>(
          tooltip: 'افزودن',
          onSelected: _onPlusSelected,
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'new_chat', child: Text('گفت‌وگوی جدید')),
            PopupMenuItem(value: 'new_agent', child: Text('ایجنت جدید')),
            PopupMenuItem(value: 'new_group', child: Text('گروه جدید')),
          ],
          child: Container(
            decoration: const BoxDecoration(
                color: Color(0xFFFBBF24), shape: BoxShape.circle),
            padding: const EdgeInsets.all(10),
            child: const Icon(Icons.add, color: Colors.black),
          ),
        ),
      ],
    );
  }

  Widget _planCard() {
    final lic = _license;
    final licensed =
        lic != null && lic.valid && !lic.expired && lic.expiry != null;
    final String title;
    final String sub;
    final IconData icon;
    if (licensed) {
      title = 'لایسنس ${LicenseService.planDisplayName(lic.plan ?? '')} فعاله';
      sub = LicenseService.remainingLabel(lic, DateTime.now());
      icon = Icons.check_circle;
    } else {
      title = 'پلن رایگان روزانه';
      final expiredNote =
          (lic != null && lic.expired) ? ' • لایسنس قبلی منقضی شده' : '';
      // When today's 30 minutes are used up, say so plainly
      // and when the next 30 minutes arrive (midnight), instead
      // of a bare 00:00.
      sub = _trialRemaining <= 0
          ? 'تموم شد — فردا ساعت ۱۲ شب ۳۰ دقیقه تازه$expiredNote'
          : '$_trialClock مانده امروز$expiredNote';
      icon = Icons.timer_outlined;
    }
    return InkWell(
      borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
      onTap: () {
        if (widget.onGoToLicense != null) {
          widget.onGoToLicense!();
        } else {
          // LicenseScreen requires onActivated (called when a
          // key is activated): reload so the plan card updates
          // to the new license; _pushAndReload reloads again
          // on return.
          _pushAndReload(
            LicenseScreen(onActivated: () {
              if (mounted) _load();
            }),
          );
        }
      },
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: PurpleStyle.glass(),
        child: Row(
          children: [
            Icon(icon, color: PurpleStyle.lavender),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: PurpleStyle.titleText,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: const TextStyle(
                      color: PurpleStyle.labelText,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_left,
                color: PurpleStyle.labelText, size: 18),
          ],
        ),
      ),
    );
  }

  // ignore: unused_element
  Widget _homeHeader() {
    return Row(
      children: [
        // The user's own photo when one is set, otherwise the
        // first letter of the name — same shared avatar as the
        // sidebar footer (see [_sidebarFooter]).
        CouncilAvatar(
          avatarPath: settings.userAvatarPath,
          name: settings.userName,
          avatarColor: PurpleStyle.accent.value,
          radius: 24,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Welcome Back,',
                style: TextStyle(
                    color: PurpleStyle.labelText, fontSize: 13),
              ),
              const SizedBox(height: 2),
              Text(
                settings.userName,
                style: const TextStyle(
                  color: PurpleStyle.titleText,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        // Message notifications bell with the unread count:
        // tapping opens the notification shade (grouped per app);
        // the badge clears when the messages are read.
        Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              icon: const Icon(Icons.notifications,
                  color: PurpleStyle.labelText),
              tooltip: 'اعلان‌های پیام',
              onPressed: () =>
                  _pushAndReload(const NotificationsScreen()),
            ),
            if (_unreadNotifications > 0)
              Positioned(
                right: 6,
                top: 6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  constraints: const BoxConstraints(minWidth: 18),
                  child: Text(
                    _unreadNotifications > 99
                        ? '99+'
                        : '$_unreadNotifications',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        ),
        IconButton(
          icon: const Icon(Icons.notifications_none,
              color: PurpleStyle.labelText),
          tooltip: 'فعالیت‌ها',
          onPressed: () => _pushAndReload(ActivityScreen()),
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert, color: PurpleStyle.labelText),
          tooltip: 'بیشتر',
          onSelected: (value) {
            if (value == 'extensions') {
              _pushAndReload(ExtensionsScreen());
            } else if (value == 'geo') {
              _pushAndReload(GeoSettingsScreen());
            } else if (value == 'permissions') {
              _pushAndReload(PermissionsScreen());
            } else if (value == 'guide') {
              _pushAndReload(GuideScreen());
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

  // ---------------- Build ----------------

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 700;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final prev = _navHistory.back();
        if (prev != null) {
          setState(() {
            _showChats = prev == NarrowView.chats;
            _showHome = prev == NarrowView.dashboard;
          });
        } else {
          await TurkbotFg.moveToBack();
        }
      },
      child: Directionality(
      textDirection: TextDirection.rtl,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(settings.textScale),
        ),
        child: Container(
          decoration:
              const BoxDecoration(gradient: PurpleStyle.pageGradient),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            bottomNavigationBar: widget.expiredMode
                ? Container(
                    color: const Color(0xFF4A3600),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'اشتراک تمام شده — داده‌ها و تنظیمات باز است؛ امکانات پولی غیرفعال است.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: widget.onGoToLicense,
                          child: const Text('تمدید اشتراک'),
                        ),
                      ],
                    ),
                  )
                : null,
            body: SafeArea(
              child: _initialLoading
                  ? const LoadingPage()
                  : wide
                      ? Row(
                          children: [
                            SizedBox(width: 280, child: _sidebar()),
                            const VerticalDivider(
                                width: 1, color: Colors.white12),
                            Expanded(child: _mainPane()),
                          ],
                        )
                      : switch (resolveNarrowView(
                          dashboardStyleNew: settings.dashboardStyleNew,
                          showHome: _showHome,
                          showChats: _showChats,
                        )) {
                          NarrowView.dashboard => _narrowHomeView(),
                          NarrowView.chats => _chatsView(),
                          NarrowView.oldMenu => _sidebar(),
                        },
            ),
          ),
        ),
      ),
      ),
    );
  }
}
