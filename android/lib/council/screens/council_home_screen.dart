import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/remote_config_service.dart';
import '../../services/safe_decode.dart';
import '../council_access_service.dart';
import '../council_backend_client.dart';
import '../council_code_service.dart';
import '../council_key_store.dart';
import '../council_plans.dart';
import '../council_settings.dart';
import '../council_store.dart';
import '../models/council_agent.dart';
import '../models/council_session.dart';
import '../provider_manager.dart';
import '../widgets/council_avatar.dart';
import '../../widgets/verified_badge.dart';
import 'council_agent_screen.dart';
import 'council_guide_screen.dart';
import 'council_session_screen.dart';

/// Labels for agent roles (shared wording with the session screen).
const Map<String, String> councilRoleLabels = {
  'manager': 'مدیر کل',
  'chief': 'رئیس شورا',
  'supervisor': 'ناظر ارشد',
  'researcher': 'پژوهشگر',
  'analyst': 'تحلیلگر',
  'specialist': 'عضو متخصص',
};

const Map<String, String> councilStatusLabels = {
  'active': 'فعال',
  'voting': 'در حال رأی‌گیری',
  'review': 'بررسی ناظر',
  'done': 'تمام‌شده',
  'failed': 'ناموفق',
  'no_key': 'بدون کلید',
  'cancelled': 'لغوشده',
  'interrupted': 'ناتمام ماند — سرور ری‌استارت شد',
};

const Color _gold = Color(0xFFD4AF37);
const Color _bg = Color(0xFF05070F);
const Color _surface = Color(0xFF0E1526);

String councilFormatDate(DateTime d) {
  String p(int n) => n.toString().padLeft(2, '0');
  return '${d.year}/${p(d.month)}/${p(d.day)} ${p(d.hour)}:${p(d.minute)}';
}

/// Home of شورای مشاوره هوش مصنوعی: API-key status, stats, test (Mock) mode,
/// council settings, the session list, new-session creation and
/// agent management.
///
/// The council is PAID: the free plan has no access. Access comes
/// from a council activation code (CB-…, 1/3/5/10 sessions a day)
/// or an active TurkBot licence (1 session a day). While locked
/// ([CouncilAccess.kind] == 'none') the plans + activation form
/// are the primary content, the new-session button becomes a gold
/// "فعال‌سازی شورا" button and the backend health test is disabled
/// (no backend calls in locked state).
///
/// The CB- entry section ([_councilCodeEntrySection]) is ONE shared
/// widget rendered in ALL THREE states — locked/free, licence
/// holder (upgrade path under the plan card) and existing CB-
/// holder (renewal/upgrade under the plan card) — so a licence
/// holder is never left with "no place to enter the council code".
/// Entering a new code replaces the stored one; no delete-first.
///
/// Auto-activation (Item 1a): every load also asks the backend for
/// a pending code the bot registered for this device
/// ([_checkPendingCode]); when one is found it is validated locally
/// and activated without typing, then marked consumed server-side.
/// Any failure there is silent — manual entry stays the fallback.
class CouncilHomeScreen extends StatefulWidget {
  const CouncilHomeScreen({super.key});

  @override
  State<CouncilHomeScreen> createState() => _CouncilHomeScreenState();
}

class _CouncilHomeScreenState extends State<CouncilHomeScreen> {
  final CouncilStore _store = CouncilStore();
  final TextEditingController _backendUrlController =
      TextEditingController();
  final TextEditingController _codeController = TextEditingController();

  /// The activation card, so the locked-state bottom button can
  /// scroll to it.
  final GlobalKey _activationKey = GlobalKey();

  bool _loading = true;
  List<CouncilAgent> _agents = [];
  List<CouncilSession> _sessions = [];
  bool _hasKey = false;
  String _maskedKey = '••••';
  bool _useMock = false;
  int _maxRounds = 5;
  int _tokenBudget = 60000;
  bool _testing = false;
  bool _testingBackend = false;
  CouncilSettings _settings = const CouncilSettings();

  /// Paid-council entitlement (resolved on every load).
  CouncilAccess _access = const CouncilAccess(
    kind: 'none',
    dailyLimit: 0,
    sessionsUsedToday: 0,
    sessionsLeftToday: 0,
  );

  /// Council plans (online from turkbot-config when reachable,
  /// otherwise the hardcoded approved fallback).
  Map<String, CouncilPlan> _plans = CouncilPlans.fallback;
  bool _plansOnline = false;

  /// This device's id (shown in the locked state so the bot can
  /// issue a device-bound code for it).
  String _deviceId = '';
  bool _deviceIdFailed = false;

  bool _activating = false;
  String? _activationError;
  bool _removingCode = false;

  /// Guard for [_checkPendingCode]: one auto-activation check at
  /// a time, and never two overlapping checks from repeated loads.
  bool _checkingPendingCode = false;

  /// Archive filter for the session list: 'all' | 'active' |
  /// 'archived'.
  String _archiveFilter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _backendUrlController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  /// Persists rounds/budget/mock/backend-URL through
  /// [CouncilSettings] (same secure-storage key as before).
  Future<void> _saveSettings() async {
    _settings = _settings.copyWith(
      maxRounds: _maxRounds,
      tokenBudget: _tokenBudget,
      extras: {..._settings.extras, 'useMock': _useMock},
    );
    await _settings.save();
  }

  Future<void> _saveBackendUrl() async {
    final url = _backendUrlController.text.trim();
    _settings = _settings.copyWith(backendBaseUrl: url);
    await _settings.save();
    _snack(url.isEmpty
        ? 'آدرس بک‌اند پاک شد — در بازشدن بعدی، آدرس پیش‌فرض استفاده می‌شود.'
        : 'آدرس بک‌اند ذخیره شد.');
  }

  Future<void> _testBackendHealth() async {
    final url = _backendUrlController.text.trim();
    if (url.isEmpty) {
      _snack('اول آدرس بک‌اند را وارد کنید.');
      return;
    }
    setState(() => _testingBackend = true);
    try {
      final health = await CouncilBackendClient(baseUrl: url).getHealth();
      if (!mounted) return;
      final lines = health.providers.isEmpty
          ? 'ارائه‌دهنده‌ای گزارش نشد.'
          : health.providers
              .map((p) =>
                  '• ${p.name}: ${_backendProviderStatus(p.status)} — ${p.configured ? 'تنظیم‌شده' : 'بدون کلید'} (${p.dailyUsed}/${p.dailyLimit})')
              .join('\n');
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: _surface,
          title: Text(
            'سلامت بک‌اند: ${health.status == 'ok' ? 'سالم' : 'ناسالم'}',
            style: const TextStyle(color: Colors.white),
          ),
          content: SingleChildScrollView(
            child: Text(
              'نسخه: ${health.version.isEmpty ? '—' : health.version}\n$lines',
              style: const TextStyle(color: Colors.white70),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('بستن'),
            ),
          ],
        ),
      );
    } on BackendUnavailable catch (e) {
      _snack(e.persianMessage);
    } on BackendException catch (e) {
      _snack(e.persianMessage);
    } catch (_) {
      _snack('تست سلامت بک‌اند ناموفق بود.');
    } finally {
      if (mounted) setState(() => _testingBackend = false);
    }
  }

  static String _backendProviderStatus(String status) {
    switch (status) {
      case 'ok':
        return 'سالم';
      case 'no_key':
        return 'بدون کلید';
      case 'invalid_key':
        return 'کلید نامعتبر';
      case 'rate_limited':
        return 'سهمیه تمام شده';
      default:
        return status;
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final agents = await _store.ensureDefaultAgents();
      final sessions = await _store.loadSessions();
      final hasKey = await CouncilKeyStore.hasKey();
      final masked = await CouncilKeyStore.maskedKey();
      final settings = await CouncilSettings.load();
      final access = await CouncilAccess.resolve();
      final plans = await RemoteConfigService.fetchCouncilPlans();
      final deviceId = await CouncilCodeService.deviceId();
      if (!mounted) return;
      _backendUrlController.text = settings.backendBaseUrl;
      setState(() {
        _agents = agents;
        _sessions = sessions;
        _hasKey = hasKey;
        _maskedKey = masked;
        _settings = settings;
        _useMock = safeBool(settings.extras['useMock'], false);
        _maxRounds = settings.maxRounds;
        _tokenBudget = settings.tokenBudget;
        _access = access;
        _plans = plans;
        _plansOnline = RemoteConfigService.lastCouncilPlansOnline;
        _deviceId = deviceId;
        _deviceIdFailed = deviceId.isEmpty;
        _loading = false;
      });
      // Auto-activation check (Item 1a): runs on every council
      // open — which is every _load() — and, through this same
      // load path, on app launch when the council section is the
      // first screen opened. Fire-and-forget: it never blocks the
      // UI and never fails the load. See _checkPendingCode.
      _checkPendingCode();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  ProviderManager get _providers => ProviderManager(
        apiKeyReader: () => CouncilKeyStore.readKey(),
        useMock: _useMock,
      );

  // ---------------- Council activation ----------------

  void _scrollToActivation() {
    final ctx = _activationKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 400),
      );
    }
  }

  /// Validates and stores a CB- code, then re-resolves access so
  /// the plan card shows the CB- plan + expiry and the daily limit
  /// becomes the CB- plan's limit ([CouncilAccess.resolve] already
  /// prioritises a valid CB- code over a TB- licence — no change
  /// needed there). [CouncilCodeService.activate] OVERWRITES the
  /// stored code, so entering a new code replaces the old one:
  /// renewal/upgrade works WITHOUT deleting the old code first.
  /// Invalid / expired / wrong-device codes surface the Persian
  /// error from the validator and change nothing.
  Future<void> _activateCouncil() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _activationError = 'کد فعال‌سازی شورا را وارد کنید.');
      return;
    }
    setState(() {
      _activating = true;
      _activationError = null;
    });
    try {
      await CouncilCodeService().activate(code);
      if (!mounted) return;
      _codeController.clear();
      _snack('شورا فعال شد — خوش آمدید!');
      await _load();
    } on CouncilCodeException catch (e) {
      if (mounted) setState(() => _activationError = e.message);
    } catch (_) {
      if (mounted) {
        setState(() =>
            _activationError = 'فعال‌سازی ناموفق بود. دوباره تلاش کنید.');
      }
    } finally {
      if (mounted) setState(() => _activating = false);
    }
  }

  /// Auto-activation (Item 1a): asks the backend whether the
  /// Telegram bot registered a CB- code for this device
  /// (POST /council/codes/register, called by the bot immediately
  /// after issuing the code, BEFORE sending it to the user).
  ///
  /// When a pending code is found it goes through the SAME local
  /// checks as a manually typed code — checksum, device binding
  /// and expiry via [CouncilCodeService.validate] — and only then
  /// activates via [CouncilCodeService.activate]. Afterwards the
  /// backend is told the code was consumed, so it can never be
  /// claimed by a second device. The consume call is best-effort:
  /// if it fails (offline, 404 because the bot never registered
  /// it), the local activation still stands and the next check
  /// simply retries.
  ///
  /// Failures are deliberately silent-ish: no scary error, no
  /// state change — the manual CB- field below stays the fallback
  /// (and the bot always sends the code to the user as well, so
  /// the user can type it in). Runs on every [_load], i.e. every
  /// time the council section opens. A launch-time check belongs
  /// in main.dart (see the snippet in the round-5 handover); this
  /// screen's load path is the same check for the council open.
  Future<void> _checkPendingCode() async {
    if (_checkingPendingCode) return;
    if (_deviceId.isEmpty || !_settings.isBackendConfigured) return;
    _checkingPendingCode = true;
    try {
      final client =
          CouncilBackendClient(baseUrl: _settings.normalizedBaseUrl);
      final pending = await client.getPendingCode(_deviceId);
      if (pending == null || !mounted) return;
      final result = await CouncilCodeService().validate(pending.code);
      if (!result.valid) return;
      await CouncilCodeService().activate(pending.code);
      try {
        await client.consumePendingCode(
          deviceId: _deviceId,
          code: pending.code,
        );
      } catch (_) {
        // Best-effort: local activation stands; the next check
        // retries the consume (idempotent — same code re-activates
        // harmlessly and consume is attempted again).
      }
      if (!mounted) return;
      _codeController.clear();
      final planLabel =
          CouncilPlans.planDisplayName(result.plan ?? '');
      _snack('کد شورا به‌صورت خودکار فعال شد — پلن $planLabel');
      final access = await CouncilAccess.resolve();
      if (!mounted) return;
      setState(() => _access = access);
    } catch (_) {
      // Silent: network/backend failure must never scare the user
      // or block the council screen — manual entry is the fallback.
    } finally {
      _checkingPendingCode = false;
    }
  }

  Future<void> _removeCode() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('حذف کد شورا؟',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'کد فعال‌سازی شورا از این دستگاه حذف می‌شود و دسترسی پولی شورا از بین می‌رود. برای فعال‌سازی دوباره باید همان کد را دوباره وارد کنید.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('حذف',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _removingCode = true);
    try {
      await CouncilCodeService().clearCode();
      _snack('کد شورا حذف شد.');
      await _load();
    } catch (_) {
      _snack('حذف کد ناموفق بود. دوباره تلاش کنید.');
    } finally {
      if (mounted) setState(() => _removingCode = false);
    }
  }

  /// Opens the Telegram bot with this device's id, so the bot can
  /// issue a device-bound council code for it. Mirrors the
  /// licence screen: the id is awaited BEFORE building the deep
  /// link, and the link is never opened with an empty start
  /// parameter.
  Future<void> _openBot() async {
    final id = await CouncilCodeService.deviceId(
        forceRefresh: _deviceId.isEmpty);
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      _deviceIdFailed = id.isEmpty;
    });
    if (id.isEmpty) {
      _snack('شناسه دستگاه خوانده نشد — دوباره تلاش کنید');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _surface,
          title: const Text(
            'کد شورا برای کدام دستگاه؟',
            style: TextStyle(color: Colors.white),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'کدی که می‌گیرید فقط روی همین دستگاه کار می‌کند:',
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              SelectableText(
                id,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              const Text(
                'برای دستگاه دیگر باید از روی همان دستگاه کد بگیرید.',
                style: TextStyle(color: Colors.white70),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: _gold),
              child: const Text('ادامه به ربات',
                  style: TextStyle(color: Colors.black)),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final url =
        'https://t.me/VPN5G_IRBOT?start=${Uri.encodeComponent(id)}';
    await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
  }

  // ---------------- API key ----------------

  Future<void> _showKeyDialog() async {
    final controller = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('ثبت کلید Meta Model API',
            style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          obscureText: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'کلید را از dev.meta.ai وارد کنید',
            hintStyle: TextStyle(color: Colors.white38),
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: _gold),
            child: const Text('ذخیره کلید',
                style: TextStyle(color: Colors.black)),
          ),
        ],
      ),
    );
    if (saved != true) return;
    final key = controller.text.trim();
    if (key.isEmpty) {
      _snack('کلید خالی است.');
      return;
    }
    await CouncilKeyStore.writeKey(key);
    _snack('کلید ثبت شد.');
    await _load();
  }

  Future<void> _testConnection() async {
    if (_useMock) {
      _snack('حالت تست (Mock) فعال است؛ اتصال واقعی تست نمی‌شود.');
      return;
    }
    if (!_hasKey) {
      _snack('کلید ثبت نشده — اول کلید را ثبت کنید.');
      return;
    }
    setState(() => _testing = true);
    try {
      final ok = await _providers.testConnection();
      _snack(ok
          ? 'اتصال به Meta Model API برقرار شد.'
          : 'اتصال برقرار نشد — کلید یا شبکه را بررسی کنید.');
    } catch (_) {
      _snack('اتصال برقرار نشد — کلید یا شبکه را بررسی کنید.');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _deleteKey() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('حذف کلید؟',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'کلید Meta Model API حذف می‌شود و شورا دیگر پاسخ واقعی نمی‌دهد.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('حذف',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await CouncilKeyStore.deleteKey();
    _snack('کلید حذف شد.');
    await _load();
  }

  // ---------------- New session ----------------

  Future<void> _showNewSessionDialog() async {
    // Paid gate first: no dialog at all without access or quota.
    final access = await CouncilAccess.resolve();
    if (!access.canStartSession) {
      _snack(access.blockMessage);
      return;
    }
    if (_agents.length < 2) {
      _snack('برای ساخت جلسه دست‌کم ۲ ایجنت لازم است.');
      return;
    }
    final topicController = TextEditingController();
    final selected = <String>{
      for (final a in _agents) a.id,
    };
    // Paid default: 1 round (the user may raise it to 5) and a
    // 30,000-token budget. A complete 1-round session measures
    // ~20,000 tokens BEFORE the summary and ~23,000 with it (live
    // tests 2026-12-04: totals 20,220 / 20,227 / 21,001 at budget
    // 20,000, and 23,241 at budget 30,000 with a real model
    // summary). The old 20,000 default skipped the model summary
    // whenever pre-summary usage passed 17,000 (the summary
    // reserve gate) — the summary is the session's main output,
    // so the default must fit it. This does NOT change the
    // CouncilSettings defaults (5 / 60000) or the settings
    // sliders below.
    var rounds = 1;
    var tokenBudget = 30000;
    final created = await showDialog<CouncilSession>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('ساخت جلسه جدید',
              style: TextStyle(color: Colors.white)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: topicController,
                  maxLines: 3,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'موضوع جلسه',
                    labelStyle: TextStyle(color: Colors.white70),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('اعضا (دست‌کم ۲ نفر)',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
                for (final a in _agents)
                  CheckboxListTile(
                    value: selected.contains(a.id),
                    onChanged: (v) => setDialogState(() {
                      if (v == true) {
                        selected.add(a.id);
                      } else {
                        selected.remove(a.id);
                      }
                    }),
                    title: Text(a.name,
                        style: const TextStyle(color: Colors.white)),
                    subtitle: Text(
                      councilRoleLabels[a.role] ?? a.role,
                      style: const TextStyle(color: Colors.white54),
                    ),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('حداکثر دورها',
                        style: TextStyle(color: Colors.white)),
                    const SizedBox(width: 12),
                    DropdownButton<int>(
                      value: rounds,
                      dropdownColor: _surface,
                      style: const TextStyle(color: Colors.white),
                      items: [for (var i = 1; i <= 5; i++) i]
                          .map((n) => DropdownMenuItem(
                                value: n,
                                child: Text('$n'),
                              ))
                          .toList(),
                      onChanged: (v) => setDialogState(() {
                        if (v != null) rounds = v;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('بودجه توکن جلسه',
                        style: TextStyle(color: Colors.white)),
                    const SizedBox(width: 12),
                    DropdownButton<int>(
                      value: tokenBudget,
                      dropdownColor: _surface,
                      style: const TextStyle(color: Colors.white),
                      items: [10000, 15000, 20000, 30000]
                          .map((n) => DropdownMenuItem(
                                value: n,
                                child: Text(CouncilPlans.faDigits(n)),
                              ))
                          .toList(),
                      onChanged: (v) => setDialogState(() {
                        if (v != null) tokenBudget = v;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'پیش‌فرض پولی: ۱ دور و بودجه ۱۵٬۰۰۰ توکن تا جلسه ارزان بماند؛ اگر بحث عمیق‌تری می‌خواهید بیشتر کنید.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () async {
                final topic = topicController.text.trim();
                if (topic.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('موضوع جلسه خالی است.')),
                  );
                  return;
                }
                if (selected.length < 2) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('دست‌کم ۲ عضو انتخاب کنید.')),
                  );
                  return;
                }
                final members = _agents
                    .where((a) => selected.contains(a.id))
                    .toList();
                try {
                  // The session is created locally only; the
                  // hosted backend session is created when the
                  // user taps «شروع جلسه» in the session room
                  // (the room stores the backend id).
                  final session = CouncilSession(
                    id: newId('council-session'),
                    title: topic,
                    topic: topic,
                    memberIds:
                        members.map((a) => a.id).toList(),
                    maxRounds: rounds,
                    tokenBudget: tokenBudget,
                    createdAt: DateTime.now(),
                  );
                  await _store.saveSession(session);
                  if (context.mounted) {
                    Navigator.of(context).pop(session);
                  }
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text('ساخت جلسه ناموفق بود.')),
                    );
                  }
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: _gold),
              child: const Text('ساخت جلسه',
                  style: TextStyle(color: Colors.black)),
            ),
          ],
        ),
      ),
    );
    if (created != null && mounted) {
      await _load();
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CouncilSessionScreen(sessionId: created.id),
        ),
      );
      await _load();
    }
  }

  // ---------------- Agents management ----------------

  Future<void> _showAgentsManager() async {
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('مدیریت ایجنت‌ها',
              style: TextStyle(color: Colors.white)),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final a in _agents)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CouncilAvatar(
                        avatarPath: a.avatarPath,
                        avatarColor: a.avatarColor,
                        name: a.name,
                        radius: 20,
                      ),
                      title: Text(a.name,
                          style: const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        '${councilRoleLabels[a.role] ?? a.role} • ${a.model}',
                        style: const TextStyle(color: Colors.white54),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit,
                                color: Colors.white70),
                            onPressed: () async {
                              final changed = await Navigator.of(context)
                                  .push<bool>(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      CouncilAgentScreen(agent: a),
                                ),
                              );
                              if (changed == true) {
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                                await _load();
                              }
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete,
                                color: Colors.redAccent),
                            onPressed: () async {
                              if (a.role == 'manager') {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        'مدیر کل قابل حذف نیست؛ همیشه یک مدیر کل باید باشد.'),
                                  ),
                                );
                                return;
                              }
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  backgroundColor: _surface,
                                  title: Text('حذف «${a.name}»؟',
                                      style: const TextStyle(
                                          color: Colors.white)),
                                  content: const Text(
                                    'این ایجنت از فهرست شورا حذف می‌شود.',
                                    style:
                                        TextStyle(color: Colors.white70),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.of(context).pop(false),
                                      child: const Text('لغو'),
                                    ),
                                    ElevatedButton(
                                      onPressed: () =>
                                          Navigator.of(context).pop(true),
                                      style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.red),
                                      child: const Text('حذف',
                                          style: TextStyle(
                                              color: Colors.white)),
                                    ),
                                  ],
                                ),
                              );
                              if (ok != true) return;
                              final rest = _agents
                                  .where((e) => e.id != a.id)
                                  .toList();
                              await _store.saveAgents(rest);
                              await _load();
                              setDialogState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.add, color: _gold),
                      label: const Text('ایجنت جدید',
                          style: TextStyle(color: _gold)),
                      onPressed: () async {
                        final changed =
                            await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => const CouncilAgentScreen(),
                          ),
                        );
                        if (changed == true) {
                          if (context.mounted) Navigator.of(context).pop();
                          await _load();
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('بستن'),
            ),
          ],
        ),
      ),
    );
    await _load();
  }

  Future<void> _openAgentEditor(CouncilAgent a) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CouncilAgentScreen(agent: a),
      ),
    );
    if (changed == true) await _load();
  }

  Future<void> _openNewAgentEditor() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const CouncilAgentScreen(),
      ),
    );
    if (changed == true) await _load();
  }

  // ---------------- Sessions ----------------

  Future<void> _deleteSession(CouncilSession s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: Text('حذف جلسه «${s.title}»؟',
            style: const TextStyle(color: Colors.white)),
        content: const Text(
          'جلسه و همه پیام‌ها و رأی‌های آن حذف می‌شوند. ایجنت‌ها حذف نمی‌شوند.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('حذف', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _store.deleteSession(s.id);
    _snack('جلسه حذف شد.');
    await _load();
  }

  /// Archives or restores a session locally and, when the
  /// session exists on the hosted backend, there too. A backend
  /// failure never blocks the local change — it is reported
  /// instead of silently diverging.
  Future<void> _setArchived(CouncilSession s, bool archived) async {
    final updated = s.copyWith(isArchived: archived);
    await _store.saveSession(updated);
    final backendId = s.backendSessionId;
    if (backendId != null && _settings.isBackendConfigured) {
      try {
        final client =
            CouncilBackendClient(baseUrl: _settings.backendBaseUrl);
        if (archived) {
          await client.archiveSession(backendId);
        } else {
          await client.restoreSession(backendId);
        }
      } catch (_) {
        _snack(archived
            ? 'در بک‌اند آرشیو نشد؛ به‌صورت محلی آرشیو شد.'
            : 'در بک‌اند بازیابی نشد؛ به‌صورت محلی بازیابی شد.');
      }
    }
    _snack(archived ? 'جلسه آرشیو شد.' : 'جلسه بازیابی شد.');
    await _load();
  }

  Future<void> _openSession(CouncilSession s) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CouncilSessionScreen(sessionId: s.id),
      ),
    );
    await _load();
  }

  void _openGuide() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const CouncilGuideScreen(),
      ),
    );
  }

  // ---------------- Build ----------------

  @override
  Widget build(BuildContext context) {
    final activeCount = _sessions
        .where((s) =>
            s.status == 'active' ||
            s.status == 'voting' ||
            s.status == 'review')
        .length;
    final doneCount = _sessions.where((s) => s.status == 'done').length;
    final totalTokens =
        _sessions.fold<int>(0, (sum, s) => sum + s.totalTokens);
    final locked = !_access.hasAccess;
    final limitReached = _access.hasAccess && !_access.canStartSession;

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Flexible(
              child: Text(
                'شورای مشاوره هوش مصنوعی',
                style: TextStyle(color: _gold, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            SizedBox(width: 6),
            VerifiedBadge(),
          ],
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _gold))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
                // Hero.
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Text(
                          'شورای مشاوره هوش مصنوعی',
                          style: TextStyle(
                            color: _gold,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(width: 8),
                        VerifiedBadge(size: 22),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'شش ایجنت مستقل درباره موضوع شما بحث می‌کنند، رأی می‌دهند و مدیر کل جمع‌بندی نهایی را می‌نویسد.',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Plan card (entitled) or plans + activation (locked).
                // The CB- entry section is shown in ALL states: under
                // the plan card for entitled devices, inside the
                // locked card for everyone else (see
                // _councilCodeEntrySection).
                if (_access.hasAccess) ...[
                  _planCard(),
                  const SizedBox(height: 12),
                  _councilCodeEntrySection(
                    heading: _access.kind == 'councilCode'
                        ? 'تمدید یا ارتقای کد شورا'
                        : 'کد شورا دارید؟',
                    subtitle: _access.kind == 'councilCode'
                        ? 'کد جدید را وارد کنید تا جایگزین کد فعلی شود؛ نیازی به حذف کد قبلی نیست.'
                        : 'کد شورا را وارد کنید تا به پلن ۳/۵/۱۰ جلسه در روز ارتقا پیدا کنید — لایسنس TurkBot فقط روزی ۱ جلسه می‌دهد.',
                    showCurrentExpiry: _access.kind == 'councilCode',
                  ),
                ] else
                  _lockedCard(),
                const SizedBox(height: 12),
                // Agent cards row.
                Row(
                  children: [
                    const Text('ایجنت‌های شورا',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 17)),
                    const Spacer(),
                    TextButton(
                      onPressed: _showAgentsManager,
                      child: const Text('مدیریت',
                          style: TextStyle(color: _gold)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 168,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final a in _agents) _agentCard(a),
                      _addAgentCard(),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.menu_book, color: _gold),
                    label: const Text('راهنمای شورا',
                        style: TextStyle(color: _gold)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: _gold),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _openGuide,
                  ),
                ),
                const SizedBox(height: 12),
                if (limitReached) ...[
                  _limitNote(),
                  const SizedBox(height: 12),
                ],
                _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('کلید Meta Model API',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16)),
                      const SizedBox(height: 8),
                      if (!_hasKey) ...[
                        const Text(
                          'کلید Meta Model API ثبت نشده — شورا پاسخ واقعی نمی‌دهد.',
                          style: TextStyle(color: Colors.redAccent),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            ElevatedButton(
                              onPressed: _showKeyDialog,
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: _gold),
                              child: const Text('ثبت کلید',
                                  style: TextStyle(color: Colors.black)),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _testing ? null : _testConnection,
                              child: _testing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: _gold),
                                    )
                                  : const Text('تست اتصال',
                                      style: TextStyle(color: _gold)),
                            ),
                          ],
                        ),
                      ] else ...[
                        Text(
                          'کلید ثبت شده: $_maskedKey',
                          style: const TextStyle(color: Colors.greenAccent),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            OutlinedButton(
                              onPressed: _testing ? null : _testConnection,
                              child: _testing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: _gold),
                                    )
                                  : const Text('تست اتصال',
                                      style: TextStyle(color: _gold)),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: _deleteKey,
                              child: const Text('حذف کلید',
                                  style: TextStyle(color: Colors.redAccent)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _card(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _stat('${_agents.length}', 'ایجنت'),
                      _stat('$activeCount', 'جلسه فعال'),
                      _stat('$doneCount', 'تصمیم نهایی'),
                      _stat('$totalTokens', 'توکن مصرفی'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('بک‌اند شورا (هاست‌شده)',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16)),
                      const SizedBox(height: 8),
                      const Text(
                        'شورا روی بک‌اند هاست‌شده اجرا می‌شود؛ آدرس پیش‌فرض از قبل فعال است و در صورت تغییر بک‌اند می‌توانید آن را عوض کنید. کلید API اینجا ذخیره نمی‌شود.',
                        style: TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _backendUrlController,
                        style: const TextStyle(color: Colors.white),
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          hintText: CouncilSettings.defaultBackendUrl,
                          hintStyle: TextStyle(color: Colors.white38),
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _saveBackendUrl(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          ElevatedButton(
                            onPressed: _saveBackendUrl,
                            style: ElevatedButton.styleFrom(
                                backgroundColor: _gold),
                            child: const Text('ذخیره آدرس بک‌اند',
                                style: TextStyle(color: Colors.black)),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            // No backend calls while locked: the
                            // health test stays disabled until the
                            // council is activated.
                            onPressed: locked || _testingBackend
                                ? null
                                : _testBackendHealth,
                            child: _testingBackend
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: _gold),
                                  )
                                : const Text('تست سلامت بک‌اند',
                                    style: TextStyle(color: _gold)),
                          ),
                        ],
                      ),
                      if (locked) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'تست سلامت بک‌اند بعد از فعال‌سازی شورا در دسترس است.',
                          style:
                              TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('حالت تست (Mock)',
                            style: TextStyle(color: Colors.white)),
                        subtitle: const Text(
                          'فقط برای تست است؛ پاسخ‌ها شبیه‌سازی‌شده‌اند و واقعی نیستند. برای پاسخ واقعی آن را خاموش کنید و کلید ثبت کنید.',
                          style: TextStyle(
                              color: Colors.white54, fontSize: 12),
                        ),
                        value: _useMock,
                        activeColor: _gold,
                        onChanged: (v) async {
                          setState(() => _useMock = v);
                          await _saveSettings();
                        },
                      ),
                      const Divider(color: Colors.white10),
                      Row(
                        children: [
                          const Expanded(
                            child: Text('حداکثر دورهای بحث',
                                style: TextStyle(color: Colors.white)),
                          ),
                          Text('$_maxRounds',
                              style: const TextStyle(
                                  color: _gold, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      Slider(
                        value: _maxRounds.toDouble(),
                        min: 1,
                        max: 5,
                        divisions: 4,
                        activeColor: _gold,
                        label: '$_maxRounds',
                        onChanged: (v) =>
                            setState(() => _maxRounds = v.round()),
                        onChangeEnd: (_) => _saveSettings(),
                      ),
                      Row(
                        children: [
                          const Expanded(
                            child: Text('بودجه توکن هر جلسه',
                                style: TextStyle(color: Colors.white)),
                          ),
                          Text('$_tokenBudget',
                              style: const TextStyle(
                                  color: _gold, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      Slider(
                        value: _tokenBudget.toDouble().clamp(10000, 200000),
                        min: 10000,
                        max: 200000,
                        divisions: 19,
                        activeColor: _gold,
                        label: '$_tokenBudget',
                        onChanged: (v) =>
                            setState(() => _tokenBudget = v.round()),
                        onChangeEnd: (_) => _saveSettings(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Text('جلسات',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 17)),
                    const Spacer(),
                    _filterChip('همه', 'all'),
                    const SizedBox(width: 6),
                    _filterChip('فعال', 'active'),
                    const SizedBox(width: 6),
                    _filterChip('آرشیوشده', 'archived'),
                  ],
                ),
                const SizedBox(height: 8),
                if (_visibleSessions.isEmpty)
                  Text(
                    _archiveFilter == 'archived'
                        ? 'جلسه آرشیوشده‌ای نیست.'
                        : 'هنوز جلسه‌ای ساخته نشده است. با دکمه پایین صفحه جلسه بسازید.',
                    style: const TextStyle(color: Colors.white54),
                  )
                else
                  for (final s in _visibleSessions)
                    Card(
                      color: _surface,
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: s.isArchived
                            ? const Icon(Icons.archive,
                                color: Colors.white54)
                            : null,
                        title: Text(s.title,
                            style: const TextStyle(color: Colors.white)),
                        subtitle: Text(
                          '${councilStatusLabels[s.status] ?? s.status} • دور ${s.currentRound} از ${s.maxRounds} • ${councilFormatDate(s.createdAt)}${s.isArchived ? ' • آرشیوشده' : ''}',
                          style: const TextStyle(color: Colors.white54),
                        ),
                        trailing: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert,
                              color: Colors.white54),
                          color: _surface,
                          onSelected: (v) {
                            if (v == 'delete') _deleteSession(s);
                            if (v == 'archive') {
                              _setArchived(s, true);
                            }
                            if (v == 'restore') {
                              _setArchived(s, false);
                            }
                          },
                          itemBuilder: (context) => [
                            if (s.isArchived)
                              const PopupMenuItem(
                                value: 'restore',
                                child: Text('بازیابی از آرشیو',
                                    style:
                                        TextStyle(color: Colors.white)),
                              )
                            else
                              const PopupMenuItem(
                                value: 'archive',
                                child: Text('آرشیو جلسه',
                                    style:
                                        TextStyle(color: Colors.white)),
                              ),
                            const PopupMenuItem(
                              value: 'delete',
                              child: Text('حذف جلسه',
                                  style: TextStyle(color: Colors.redAccent)),
                            ),
                          ],
                        ),
                        onTap: () => _openSession(s),
                      ),
                    ),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (locked)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.vpn_key, color: Colors.black),
                    label: const Text('فعال‌سازی شورا',
                        style: TextStyle(color: Colors.black)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _gold,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _scrollToActivation,
                  ),
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.forum, color: Colors.black),
                    label: const Text('ساخت جلسه جدید',
                        style: TextStyle(color: Colors.black)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _gold,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    // Disabled when today's quota is used up.
                    onPressed:
                        limitReached ? null : _showNewSessionDialog,
                  ),
                ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _showAgentsManager,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _gold),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('مدیریت ایجنت‌ها',
                      style: TextStyle(color: _gold)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// ONE dedicated CB- entry section (Item 1b): field + gold
  /// «فعال‌سازی» button + help text. Rendered in ALL THREE states
  /// (locked, licence holder, CB- holder) — the same widget, the
  /// same controller and the same [_activateCouncil] logic, so the
  /// behaviour can never drift between states. It is a SEPARATE
  /// field from the TB- licence entry (license_screen.dart) and
  /// never reuses that screen. Only one instance is ever in the
  /// tree at a time, so the shared [_codeController] is safe.
  Widget _councilCodeEntrySection({
    required String heading,
    required String subtitle,
    bool showCurrentExpiry = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _gold.withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.vpn_key, color: _gold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  heading,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          if (showCurrentExpiry && _access.expiry != null) ...[
            const SizedBox(height: 8),
            Text(
              'کد فعلی تا تاریخ ${councilFormatDate(_access.expiry!)} معتبر است.',
              style: const TextStyle(color: _gold, fontSize: 13),
            ),
          ],
          const SizedBox(height: 12),
          Directionality(
            textDirection: TextDirection.ltr,
            child: TextField(
              controller: _codeController,
              textCapitalization: TextCapitalization.characters,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                letterSpacing: 1.5,
              ),
              decoration: const InputDecoration(
                labelText: 'کد شورا (CB-...)',
                hintText: 'CB-XXXX-XXXX-XXXX',
                hintStyle: TextStyle(color: Colors.white38),
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _activateCouncil(),
            ),
          ),
          if (_activationError != null) ...[
            const SizedBox(height: 8),
            Text(
              _activationError!,
              style: const TextStyle(color: Colors.redAccent),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _activating ? null : _activateCouncil,
              style: ElevatedButton.styleFrom(backgroundColor: _gold),
              child: _activating
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.black),
                    )
                  : const Text('فعال‌سازی',
                      style: TextStyle(color: Colors.black)),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.telegram, size: 20),
              label: const Text('دریافت کد از ربات'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _gold,
                side: BorderSide(color: _gold.withOpacity(0.6)),
              ),
              onPressed: _deviceId.isEmpty ? null : _openBot,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'کد را از ربات تلگرام @VPN5G_IRBOT بگیرید؛ کد فقط روی همین دستگاه کار می‌کند.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  /// Plan card for an entitled device: plan label, sessions left
  /// today with a progress bar, expiry date, and a "حذف کد"
  /// action while a council code is active.
  Widget _planCard() {
    final limit = _access.dailyLimit;
    final used = _access.sessionsUsedToday;
    final left = _access.sessionsLeftToday;
    final fraction =
        limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0.0;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.verified, color: _gold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _access.planLabel,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              if (_access.kind == 'councilCode')
                TextButton(
                  onPressed: _removingCode ? null : _removeCode,
                  child: const Text('حذف کد',
                      style: TextStyle(color: Colors.redAccent)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('جلسات امروز',
                  style: TextStyle(color: Colors.white70)),
              Text(
                '${CouncilPlans.sessionsLabel(left)} مانده از ${CouncilPlans.sessionsLabel(limit)}',
                style: const TextStyle(
                    color: _gold, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: fraction,
            backgroundColor: Colors.white10,
            color: _gold,
          ),
          const SizedBox(height: 6),
          Text(
            '$used از $limit جلسه امروز استفاده شده',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          if (_access.expiry != null) ...[
            const SizedBox(height: 8),
            Text(
              'تا تاریخ ${councilFormatDate(_access.expiry!)}',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }

  /// Locked state: the council plans + the activation form are
  /// the primary content. The health test stays disabled here,
  /// but the pending-code pickup ([_checkPendingCode], called from
  /// [_load]) IS allowed in the locked state — it is a read-only
  /// GET for this device's code and the only backend call a
  /// locked device makes; it fails silently.
  Widget _lockedCard() {
    return Container(
      key: _activationKey,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _gold.withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.lock, color: _gold),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'شورا قفل است — پلن رایگان به شورا دسترسی ندارد',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _plansOnline
                ? 'قیمت به‌روز'
                : 'قیمت‌های داخلی (به‌روزرسانی آنلاین فعلاً در دسترس نیست)',
            style: TextStyle(
              color: _plansOnline ? Colors.greenAccent : Colors.white54,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 8),
          for (final code in CouncilPlans.planOrder)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      CouncilPlans.planDisplayName(code),
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                  Text(
                    _plans[code]?.priceText ??
                        CouncilPlans.fallback[code]!.priceText,
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(width: 6),
                  const Text('۳۰ روزه',
                      style: TextStyle(color: Colors.white38, fontSize: 12)),
                ],
              ),
            ),
          const SizedBox(height: 8),
          if (_deviceId.isNotEmpty) ...[
            Row(
              children: [
                const Text('شناسه دستگاه:',
                    style: TextStyle(color: Colors.white54, fontSize: 12)),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    _deviceId,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                        color: Colors.white54, fontSize: 12),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, size: 16, color: _gold),
                  tooltip: 'کپی شناسه دستگاه',
                  onPressed: () async {
                    await Clipboard.setData(
                        ClipboardData(text: _deviceId));
                    _snack('شناسه دستگاه کپی شد.');
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
          ] else if (_deviceIdFailed) ...[
            const Text('شناسه دستگاه خوانده نشد',
                style: TextStyle(color: Colors.redAccent)),
            TextButton(
              onPressed: () async {
                final id = await CouncilCodeService.deviceId(
                    forceRefresh: true);
                if (mounted) {
                  setState(() {
                    _deviceId = id;
                    _deviceIdFailed = id.isEmpty;
                  });
                }
              },
              child: const Text('تلاش دوباره'),
            ),
            const SizedBox(height: 8),
          ],
          // The CB- entry form itself is the shared section —
          // the same widget licence/CB- holders see under their
          // plan card — so locked users get exactly the same field,
          // button and help text.
          _councilCodeEntrySection(
            heading: 'فعال‌سازی با کد شورا',
            subtitle:
                'کد فعال‌سازی شورا را از ربات تلگرام بگیرید و اینجا وارد کنید. کد فقط روی همین دستگاه کار می‌کند.',
          ),
          const SizedBox(height: 8),
          const Text(
            'دارنده لایسنس فعال TurkBot بدون کد شورا، روزی ۱ جلسه دارد.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  /// Note shown when today's quota is used up (midnight reset).
  Widget _limitNote() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.withOpacity(0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.hourglass_bottom,
              color: Colors.amber, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _access.blockMessage,
              style: const TextStyle(color: Colors.amber, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  /// One agent as a horizontal card: avatar (photo when set,
  /// otherwise the letter on its colour), name, role label and
  /// model. Tapping opens the agent editor.
  Widget _agentCard(CouncilAgent a) {
    return GestureDetector(
      onTap: () => _openAgentEditor(a),
      child: Container(
        width: 150,
        margin: const EdgeInsets.only(left: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CouncilAvatar(
              avatarPath: a.avatarPath,
              avatarColor: a.avatarColor,
              name: a.name,
              radius: 26,
            ),
            const SizedBox(height: 8),
            Text(
              a.name,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              councilRoleLabels[a.role] ?? a.role,
              style: const TextStyle(color: _gold, fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              a.model,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _addAgentCard() {
    return GestureDetector(
      onTap: _openNewAgentEditor,
      child: Container(
        width: 110,
        margin: const EdgeInsets.only(left: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: _gold.withOpacity(0.5), style: BorderStyle.solid),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add, color: _gold, size: 28),
            SizedBox(height: 8),
            Text(
              'ایجنت جدید',
              style: TextStyle(color: _gold, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  List<CouncilSession> get _visibleSessions {
    switch (_archiveFilter) {
      case 'active':
        return _sessions.where((s) => !s.isArchived).toList();
      case 'archived':
        return _sessions.where((s) => s.isArchived).toList();
      default:
        return _sessions;
    }
  }

  Widget _filterChip(String label, String value) {
    final selected = _archiveFilter == value;
    return ChoiceChip(
      label: Text(label,
          style: TextStyle(
              color: selected ? Colors.black : Colors.white70,
              fontSize: 12)),
      selected: selected,
      selectedColor: _gold,
      backgroundColor: _surface,
      onSelected: (_) => setState(() => _archiveFilter = value),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: child,
    );
  }

  Widget _stat(String value, String label) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }
}
