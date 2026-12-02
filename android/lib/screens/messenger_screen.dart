import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../council/council_store.dart';
import '../council/models/council_session.dart';
import '../council/screens/council_home_screen.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import '../services/brief_service.dart';
import '../services/department_service.dart';
import '../services/import_export_service.dart';
import '../services/license_service.dart';
import '../services/notification_service.dart';
import '../services/profile_browser_service.dart';
import '../services/provider_urls.dart';
import '../services/remote_config_service.dart';
import '../services/reminder_service.dart';
import '../services/settings_service.dart';
import '../services/thread_service.dart';
import '../services/trial_service.dart';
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
import 'license_screen.dart';
import 'notifications_screen.dart';
import 'permissions_screen.dart';
import 'profile_screen.dart';
import 'published_apps_screen.dart';
import 'purple_style.dart';
import 'settings_screen.dart';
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

  const MessengerScreen({
    super.key,
    this.trialMode = false,
    this.onTrialExpired,
    this.onGoToLicense,
  });

  @override
  State<MessengerScreen> createState() => _MessengerScreenState();
}

class _MessengerScreenState extends State<MessengerScreen> {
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
  bool _showHome = false;
  bool _showHiddenAgents = false;
  final Set<String> _expandedSections = {
    'agents',
    'groups',
    'automations',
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

  /// Promo announcement from the bot (announcements.json in the
  /// repo). Null when there is none, or when the user dismissed
  /// this one (its id is stored in secure storage).
  Announcement? _announcement;
  static const _storage = FlutterSecureStorage();
  static const _dismissedKey = 'turkbot_announcement_dismissed';

  /// Council sessions, for the sidebar section count only. Loaded
  /// best-effort in [_load]: a failure leaves the count at 0 and
  /// never breaks the home screen.
  List<CouncilSession> _councilSessions = [];
  /// Auto-hide the announcement banner 2 minutes after it is
  /// shown (the user asked: once read, it should disappear
  /// instead of sitting on the home page). The timer is
  /// cancelled on manual dismiss and on dispose.
  Timer? _announcementTimer;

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
    _load();
    _loadAnnouncement();
    if (widget.trialMode) _startTrialTimer();
  }

  @override
  void dispose() {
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
    List<CouncilSession> councilSessions = [];
    // The 8 loads are independent: run them in parallel with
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
          lic = await LicenseService().storedLicense();
        } catch (_) {}
      }(),
      () async {
        try {
          unreadNotifs = await NotificationService().unreadCount();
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
    ]);
    // One bulk read of the threads blob (L9, reuses E05): N
    // parallel lastMessage() calls each re-read + re-parsed it.
    Map<String, ChatMessage?> lasts = {};
    try {
      lasts = await _threads.lastMessagesForAll();
    } catch (_) {}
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
      _councilSessions = councilSessions;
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
    if (generation == _loadGeneration) await _refreshBrief();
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
    _activeAgentsCount =
        acc.where((a) => a.status == 'connected').length;
    _runningWorkflowsCount =
        conf.where((r) => r.stage == 'running').length;
    _doneConferencesCount = conf.where((r) => r.stage == 'done').length;
    _successRateValue = conf.isEmpty
        ? 0
        : (_doneConferencesCount * 100 / conf.length).round();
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
      setState(() => _announcement = a);
      // Auto-hide 2 minutes after the banner is shown: once the
      // user has read it, it should disappear instead of sitting
      // on the home page. Dismissing stores the id, so the same
      // announcement never comes back.
      _announcementTimer?.cancel();
      _announcementTimer =
          Timer(const Duration(minutes: 2), () => _dismissAnnouncement());
      _refreshBrief();
    } catch (_) {
      // No banner — the shell works without it.
    }
  }

  /// Dismiss the banner and remember its id, so the same
  /// announcement is not shown again.
  Future<void> _dismissAnnouncement() async {
    _announcementTimer?.cancel();
    final a = _announcement;
    if (a != null) {
      await _storage.write(key: _dismissedKey, value: a.id);
    }
    if (mounted) {
      setState(() => _announcement = null);
    }
    _refreshBrief();
  }

  /// Tap on the banner (not the ×): tapping the banner counts as
  /// reading it, so it is dismissed for good first (its id is
  /// stored, so it never comes back) and only then is its link
  /// opened. The 2-minute auto-hide timer is untouched.
  Future<void> _onAnnouncementTap() async {
    final link = _announcement?.link.trim() ?? '';
    await _dismissAnnouncement();
    if (link.isEmpty) return;
    await launchUrl(
      Uri.parse(link),
      mode: LaunchMode.externalApplication,
    );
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
  int get _runningWorkflows => _runningWorkflowsCount;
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
      });
    }
  }

  /// Narrow home view: the stats/brief page with a back button to
  /// return to the agent list. (Wide shows it in the main pane.)
  Widget _narrowHomeView() {
    return Column(
      children: [
        Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Colors.white.withOpacity(0.08)),
            ),
          ),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                tooltip: 'بازگشت',
                onPressed: () => setState(() => _showHome = false),
              ),
              const Text(
                'خانه',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _homeView()),
      ],
    );
  }

  Future<void> _selectAgent(AgentAccount a) async {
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
      // Narrow: opening a chat leaves the home view (if it was
      // showing) so that coming back shows the agent list.
      setState(() => _showHome = false);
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
    if (_isWide) {
      setState(() {
        _selectedConferenceId = r.id;
        _selectedAgentId = null;
      });
    } else {
      setState(() => _showHome = false);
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
                    leading: CircleAvatar(
                      backgroundColor: Color(a.avatarColorValue),
                      child: Text(
                        a.avatarLetter,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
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
          value: 'pin',
          child: Text(a.pinned ? 'برداشتن سنجاق' : 'سنجاق کردن'),
        ),
        PopupMenuItem(
          value: 'unread',
          child:
              Text(a.unread ? 'خوانده‌شده' : 'علامت خوانده‌نشده'),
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
  Future<void> _duplicateAccount(AgentAccount a) async {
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
    final members =
        accounts.where((a) => a.departmentId == dep.id).toList();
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

  void _toggleSection(String key) {
    setState(() {
      if (_expandedSections.contains(key)) {
        _expandedSections.remove(key);
      } else {
        _expandedSections.add(key);
      }
    });
  }

  Widget _sectionHeader(String key, String title, int count) {
    final expanded = _sectionExpanded(key);
    return InkWell(
      onTap: () => _toggleSection(key),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '$title • $count',
                style: const TextStyle(
                  color: PurpleStyle.labelText,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Icon(
              expanded
                  ? Icons.keyboard_arrow_up
                  : Icons.keyboard_arrow_down,
              color: PurpleStyle.labelText,
              size: 18,
            ),
          ],
        ),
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
    final hiddenCount = accounts.where((a) => a.hidden).length;
    final appAccounts = accounts
        .where((a) =>
            providerInfoFor(a.providerSlug)?.kind == 'app')
        .toList();
    final driveAccount = _accountByProvider('drive');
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
              children: [
                _navRow(
                  icon: Icons.home,
                  title: 'خانه',
                  subtitle: 'خلاصه روزت و آمار',
                  active: _selectedAgentId == null &&
                      _selectedConferenceId == null,
                  onTap: _goHome,
                ),
                _sectionHeader(
                    'agents', 'ایجنت‌ها', _visibleAgents.length),
                if (_sectionExpanded('agents')) ...[
                  ..._agentsSectionBody(hiddenCount),
                ],
                _sectionHeader(
                    'groups', 'گروه‌ها', _visibleConferences.length),
                if (_sectionExpanded('groups')) ...[
                  ..._groupsSectionBody(),
                ],
                _sectionHeader('council', 'شورا', _councilSessions.length),
                if (_sectionExpanded('council'))
                  _navRow(
                    icon: Icons.forum,
                    title: 'AREF AI COUNCIL',
                    subtitle: 'جلسه شورا با هوش مصنوعی',
                    onTap: () =>
                        _pushAndReload(const CouncilHomeScreen()),
                  ),
                _sectionHeader('automations', 'خودکارسازی‌ها', 1),
                if (_sectionExpanded('automations'))
                  _navRow(
                    icon: Icons.schedule,
                    title: 'خودکارسازی‌ها',
                    subtitle: reminders.isEmpty
                        ? 'یادآوری تنظیم نشده است'
                        : '${reminders.length} یادآور',
                    onTap: () => _pushAndReload(AutomationsScreen()),
                  ),
                _sectionHeader(
                    'apps', 'اپ‌های متصل', appAccounts.length + 1),
                if (_sectionExpanded('apps')) ...[
                  _navRow(
                    icon: Icons.apps,
                    title: 'همه اپ‌ها',
                    subtitle: 'مدیریت اپ‌های متصل',
                    onTap: () => _pushAndReload(AppsScreen()),
                  ),
                  for (final a in appAccounts) _agentRow(a),
                ],
                _sectionHeader('cloud', 'فضای ابری من', 2),
                if (_sectionExpanded('cloud')) ...[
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
                if (settings.showHelperAgent)
                  _navRow(
                    icon: Icons.help_outline,
                    title: 'راهنمای TurkBot',
                    subtitle: 'راهنمای کامل برنامه',
                    goldAvatar: true,
                    onTap: () => _pushAndReload(GuideScreen()),
                  ),
              ],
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
  Widget _sidebarFooter() {
    final name = settings.userName.trim();
    final letter = name.isEmpty ? 'ط' : name[0];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      child: Row(
        children: [
          Expanded(
            child: PopupMenuButton<String>(
              tooltip: 'منو',
              onSelected: _onProfileSelected,
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'profile', child: Text('شما')),
                PopupMenuItem(
                    value: 'devices', child: Text('دستگاه‌ها')),
                PopupMenuItem(
                    value: 'settings', child: Text('تنظیمات')),
                PopupMenuItem(
                    value: 'automations',
                    child: Text('خودکارسازی‌ها')),
                PopupMenuItem(
                    value: 'team_map', child: Text('نقشه تیم')),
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
                    value: 'notifications', child: Text('اعلان‌ها')),
                PopupMenuItem(value: 'guide', child: Text('راهنما')),
                PopupMenuItem(value: 'apps', child: Text('اپ‌ها')),
              ],
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: PurpleStyle.accent,
                    child: Text(
                      letter,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          settings.userName,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const Text(
                          'حساب شما',
                          style: TextStyle(
                            color: PurpleStyle.labelText,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings,
                color: PurpleStyle.labelText),
            tooltip: 'تنظیمات',
            onPressed: () => _pushAndReload(SettingsScreen()),
          ),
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
      return [
        Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Text(
            accounts.isEmpty
                ? 'هنوز ایجنتی اضافه نشده است. با دکمه + بالای صفحه یکی بسازید.'
                : 'ایجنت‌ای با این مشخصات پیدا نشد.',
            style: const TextStyle(color: PurpleStyle.labelText),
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
      return [
        Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Text(
            conferences.isEmpty
                ? 'هنوز کنفرانسی ساخته نشده است. با دکمه + بالای صفحه یکی بسازید.'
                : 'کنفرانسی با این مشخصات پیدا نشد.',
            style: const TextStyle(color: PurpleStyle.labelText),
          ),
        ),
        // Finding 43: an empty-state create button, so the groups
        // section is never a dead end.
        if (conferences.isEmpty)
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.add, size: 18),
              label: const Text('+ ساخت کنفرانس'),
              onPressed: _createConference,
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
    return Padding(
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
                CircleAvatar(
                  radius: 20,
                  backgroundColor: Color(a.avatarColorValue),
                  child: Text(
                    a.avatarLetter,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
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
  }

  Widget _conferenceRow(ConferenceRoom r) {
    final active = _selectedConferenceId == r.id;
    return Padding(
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
  }

  Widget _navRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool active = false,
    bool goldAvatar = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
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
                  color: goldAvatar
                      ? PurpleStyle.warnAmber
                      : PurpleStyle.accent.withOpacity(0.25),
                  shape: BoxShape.circle,
                ),
                child: goldAvatar
                    ? const Center(
                        child: Text(
                          '؟',
                          style: TextStyle(
                            color: PurpleStyle.bgMid,
                            fontWeight: FontWeight.bold,
                            fontSize: 20,
                          ),
                        ),
                      )
                    : Icon(icon,
                        color: PurpleStyle.lavender, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
              const Icon(Icons.chevron_left,
                  color: PurpleStyle.faintText, size: 18),
            ],
          ),
        ),
      ),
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
        // Plan status FIRST, at the top of the home page: which
        // plan the user is on and how much time is left.
        _planCard(),
        const SizedBox(height: 12),
        _homeHeader(),
        if (_announcement != null) ...[
          const SizedBox(height: 12),
          _announcementBanner(),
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
              label: 'ایجنت‌های فعال',
              value: '$_activeAgents',
              onSeeMore: () {
                setState(() {
                  _query = '';
                  _searchController.clear();
                  _expandedSections.add('agents');
                  // Narrow: the sections live in the list, so
                  // leave the home view to show them.
                  _showHome = false;
                });
              },
            ),
            const SizedBox(width: 12),
            _statCard(
              icon: Icons.autorenew,
              label: 'کنفرانس‌های در حال اجرا',
              value: '$_runningWorkflows',
              onSeeMore: () {
                setState(() {
                  _query = '';
                  _searchController.clear();
                  _expandedSections.add('groups');
                  _showHome = false;
                });
              },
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
              onSeeMore: () {
                setState(() {
                  _query = '';
                  _searchController.clear();
                  _expandedSections.add('groups');
                  _showHome = false;
                });
              },
            ),
            const SizedBox(width: 12),
            _statCard(
              icon: Icons.analytics,
              label: 'نرخ موفقیت',
              value: '$_successRate٪',
              onSeeMore: () => _pushAndReload(AnalyticsScreen()),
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
  Widget _planCard() {
    final lic = _license;
    final licensed =
        lic != null && lic.valid && !lic.expired && lic.expiry != null;
    final bool lifetime = licensed && lic!.plan == '9';
    final String title;
    final String sub;
    final IconData icon;
    if (licensed) {
      title = 'لایسنس ${LicenseService.planDisplayName(lic!.plan ?? '')}';
      if (lifetime) {
        sub = 'دائمی — بدون انقضا';
      } else {
        final days = lic.expiry!.difference(DateTime.now()).inDays;
        sub = days <= 0 ? 'امروز منقضی می‌شود' : '$days روز مانده';
      }
      icon = Icons.verified_outlined;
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

  Widget _homeHeader() {
    final name = settings.userName.trim();
    final letter = name.isEmpty ? 'ط' : name[0];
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
          child: Center(
            child: Text(
              letter,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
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
    return Directionality(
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
            body: SafeArea(
              child: wide
                  ? Row(
                      children: [
                        SizedBox(width: 280, child: _sidebar()),
                        const VerticalDivider(
                            width: 1, color: Colors.white12),
                        Expanded(child: _mainPane()),
                      ],
                    )
                  : (_showHome ? _narrowHomeView() : _sidebar()),
            ),
          ),
        ),
      ),
    );
  }
}
