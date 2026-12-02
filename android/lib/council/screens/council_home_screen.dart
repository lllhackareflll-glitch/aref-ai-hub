import 'package:flutter/material.dart';

import '../../services/safe_decode.dart';
import '../council_backend_client.dart';
import '../council_key_store.dart';
import '../council_settings.dart';
import '../council_store.dart';
import '../models/council_agent.dart';
import '../models/council_session.dart';
import '../provider_manager.dart';
import 'council_agent_screen.dart';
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

/// Home of AREF AI COUNCIL: API-key status, stats, test (Mock) mode,
/// council settings, the session list, new-session creation and
/// agent management.
class CouncilHomeScreen extends StatefulWidget {
  const CouncilHomeScreen({super.key});

  @override
  State<CouncilHomeScreen> createState() => _CouncilHomeScreenState();
}

class _CouncilHomeScreenState extends State<CouncilHomeScreen> {
  final CouncilStore _store = CouncilStore();
  final TextEditingController _backendUrlController =
      TextEditingController();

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
        ? 'آدرس بک‌اند پاک شد — شورا تا ثبت آدرس جدید شروع نمی‌شود.'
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
        _loading = false;
      });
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
    if (_agents.length < 2) {
      _snack('برای ساخت جلسه دست‌کم ۲ ایجنت لازم است.');
      return;
    }
    final topicController = TextEditingController();
    final selected = <String>{
      for (final a in _agents) a.id,
    };
    var rounds = _maxRounds;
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
                    tokenBudget: _tokenBudget,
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
                      leading: CircleAvatar(
                        backgroundColor: a.avatarColor != null
                            ? Color(a.avatarColor!)
                            : _gold,
                        child: Text(
                          a.name.trim().isEmpty ? '؟' : a.name.trim()[0],
                          style: const TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.bold),
                        ),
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

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: const Text(
          'AREF AI COUNCIL',
          style: TextStyle(color: _gold, fontWeight: FontWeight.bold),
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _gold))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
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
                        'شورا روی بک‌اند هاست‌شده اجرا می‌شود؛ بدون آدرس بک‌اند جلسه شروع نمی‌شود. کلید API اینجا ذخیره نمی‌شود.',
                        style: TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _backendUrlController,
                        style: const TextStyle(color: Colors.white),
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          hintText: 'https://council.example.com',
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
                            onPressed:
                                _testingBackend ? null : _testBackendHealth,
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
                  onPressed: _showNewSessionDialog,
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
