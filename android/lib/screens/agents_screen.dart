import 'package:flutter/material.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import 'purple_style.dart';

/// Agents page — the user's accounts as agents (reference right
/// screen): search, status filter chips, one glass card per agent
/// with real per-account stats, and a compact Recent Activity list.
/// Tapping a card opens the account in its own in-app browser.
///
/// Status mapping: connected → فعال, needs_login → بیکار,
/// expired → آفلاین, paused → مشغول. All numbers come from the
/// local accounts + conferences; nothing is hardcoded.
class AgentsScreen extends StatefulWidget {
  const AgentsScreen({
    super.key,
    required this.onEdit,
    required this.onDelete,
    required this.onOpen,
    this.onAdd,
    this.onViewAllActivity,
  });

  /// Edit / delete reuse the dashboard's dialogs. The screen
  /// reloads its own lists after either completes.
  final Future<void> Function(AgentAccount account) onEdit;
  final Future<void> Function(AgentAccount account) onDelete;

  /// Open the account in ProfileBrowserScreen.
  final void Function(AgentAccount account) onOpen;

  /// Add a new account (the dashboard's add-account dialog).
  /// Null hides the add actions.
  final Future<void> Function()? onAdd;

  /// 'View all' in the Recent Activity section (switches to the
  /// Activity tab). Null hides the action.
  final VoidCallback? onViewAllActivity;

  @override
  State<AgentsScreen> createState() => _AgentsScreenState();
}

class _AgentsScreenState extends State<AgentsScreen> {
  final _api = ApiClient();
  final _activity = ActivityService();
  final _searchController = TextEditingController();

  List<AgentAccount> _accounts = [];
  List<ConferenceRoom> _conferences = [];
  List<ActivityEntry> _recent = [];
  String _query = '';
  String _filter = 'all'; // all | active | idle | offline | busy

  static const _providerLabels = {
    'muse': 'Muse Meta',
    'grok': 'Grok',
    'chatgpt': 'ChatGPT',
    'flow': 'Google Flow',
    'gmail': 'Gmail',
    'outlook': 'Outlook',
    'generic': 'وب‌سایت دلخواه',
  };

  static const _filters = [
    ('all', 'همه'),
    ('active', 'فعال'),
    ('idle', 'بیکار'),
    ('offline', 'آفلاین'),
    ('busy', 'مشغول'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    List<AgentAccount> accounts = [];
    List<ConferenceRoom> conferences = [];
    List<ActivityEntry> recent = [];
    try {
      accounts = await _api.listAccounts();
    } catch (_) {}
    try {
      conferences = await _api.listConferences();
    } catch (_) {}
    try {
      recent = await _activity.list();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _conferences = conferences;
        _recent = recent.take(3).toList();
      });
    }
  }

  /// The reference filter chip for this account's status.
  static String _filterOf(AgentAccount a) {
    switch (a.status) {
      case 'connected':
        return 'active';
      case 'expired':
        return 'offline';
      case 'paused':
        return 'busy';
      default:
        return 'idle'; // needs_login and anything else
    }
  }

  static String _statusLabel(AgentAccount a) {
    switch (_filterOf(a)) {
      case 'active':
        return 'فعال';
      case 'offline':
        return 'آفلاین';
      case 'busy':
        return 'مشغول';
      default:
        return 'بیکار';
    }
  }

  static Color _statusColor(AgentAccount a) {
    switch (_filterOf(a)) {
      case 'active':
        return PurpleStyle.okGreen;
      case 'offline':
        return PurpleStyle.offGrey;
      case 'busy':
        return PurpleStyle.busyPurple;
      default:
        return PurpleStyle.warnAmber;
    }
  }

  List<AgentAccount> get _visible {
    final q = _query.trim();
    return _accounts.where((a) {
      if (_filter != 'all' && _filterOf(a) != _filter) return false;
      if (q.isEmpty) return true;
      final name = a.displayName.toLowerCase();
      final provider = (_providerLabels[a.providerSlug] ?? a.providerSlug)
          .toLowerCase();
      final needle = q.toLowerCase();
      return name.contains(needle) || provider.contains(needle);
    }).toList();
  }

  Widget _agentCard(AgentAccount a) {
    // Real per-account numbers, from the local conferences.
    final memberConfs =
        _conferences.where((r) => r.memberIds.contains(a.id)).toList();
    final doneCount = memberConfs.where((r) => r.stage == 'done').length;
    final success = memberConfs.isEmpty
        ? 0
        : (doneCount * 100 / memberConfs.length).round();
    final usage = _conferences.isEmpty
        ? 0.0
        : memberConfs.length / _conferences.length;
    final lastActive = a.lastActivityAt == null
        ? '—'
        : persianRelativeTime(a.lastActivityAt!);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: PurpleStyle.glass(),
      child: InkWell(
        borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        onTap: () => widget.onOpen(a),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: PurpleStyle.accent.withOpacity(0.25),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.support_agent,
                      color: PurpleStyle.lavender,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.displayName,
                          style: const TextStyle(
                            color: PurpleStyle.titleText,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_providerLabels[a.providerSlug] ?? a.providerSlug} • ${_statusLabel(a)}',
                          style: const TextStyle(
                            color: PurpleStyle.labelText,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: _statusColor(a).withOpacity(0.18),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _statusLabel(a),
                      style: TextStyle(
                        color: _statusColor(a),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert,
                        color: PurpleStyle.labelText),
                    tooltip: 'بیشتر',
                    onSelected: (value) async {
                      if (value == 'edit') {
                        await widget.onEdit(a);
                        _load();
                      } else if (value == 'delete') {
                        await widget.onDelete(a);
                        _load();
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text('ویرایش'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('حذف'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _miniStat('وظایف امروز', '${memberConfs.length}'),
                  ),
                  Expanded(
                    child: _miniStat('موفقیت', '$success٪'),
                  ),
                  Expanded(
                    child: _miniStat('آخرین فعالیت', lastActive),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text(
                    'مشارکت',
                    style: TextStyle(
                        color: PurpleStyle.labelText, fontSize: 12),
                  ),
                  const Spacer(),
                  Text(
                    '${(usage * 100).round()}٪',
                    style: const TextStyle(
                        color: PurpleStyle.labelText, fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: usage,
                  minHeight: 6,
                  backgroundColor: Colors.white.withOpacity(0.12),
                  valueColor: const AlwaysStoppedAnimation<Color>(
                      PurpleStyle.lavender),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniStat(String label, String value) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(
                color: PurpleStyle.labelText, fontSize: 11),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              color: PurpleStyle.titleText,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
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

  /// Gold circular "+" button: opens the add-account dialog, then
  /// reloads the list. Only shown when an add action is supplied.
  Widget _addButton() {
    return Container(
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
      child: IconButton(
        icon: const Icon(Icons.add, color: PurpleStyle.bgMid),
        tooltip: 'افزودن ایجنت',
        onPressed: () async {
          await widget.onAdd?.call();
          await _load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'ایجنت‌ها',
                style: TextStyle(
                  color: PurpleStyle.titleText,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Text(
              '${_accounts.length} ایجنت',
              style: const TextStyle(color: PurpleStyle.labelText),
            ),
            if (widget.onAdd != null) ...[
              const SizedBox(width: 10),
              _addButton(),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Container(
          decoration: PurpleStyle.glass(radius: 16),
          child: TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v),
            style: const TextStyle(color: PurpleStyle.titleText),
            decoration: const InputDecoration(
              hintText: 'جستجوی ایجنت‌ها',
              hintStyle: TextStyle(color: PurpleStyle.faintText),
              prefixIcon:
                  Icon(Icons.search, color: PurpleStyle.labelText),
              border: InputBorder.none,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final f in _filters)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: Text(f.$2),
                    selected: _filter == f.$1,
                    onSelected: (_) => setState(() => _filter = f.$1),
                    selectedColor: PurpleStyle.accent,
                    backgroundColor:
                        Colors.white.withOpacity(0.07),
                    labelStyle: TextStyle(
                      color: _filter == f.$1
                          ? Colors.white
                          : PurpleStyle.labelText,
                      fontWeight: _filter == f.$1
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                    side: BorderSide(
                        color: Colors.white.withOpacity(0.10)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (visible.isEmpty && _accounts.isEmpty)
          Container(
            padding:
                const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
            decoration: PurpleStyle.glass(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'هنوز ایجنتی اضافه نشده است.',
                  style: TextStyle(color: PurpleStyle.labelText),
                  textAlign: TextAlign.center,
                ),
                if (widget.onAdd != null) ...[
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () async {
                      await widget.onAdd?.call();
                      await _load();
                    },
                    icon: const Icon(Icons.add, color: PurpleStyle.bgMid),
                    label: const Text(
                      'افزودن اولین ایجنت',
                      style: TextStyle(
                        color: PurpleStyle.bgMid,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: PurpleStyle.warnAmber,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          )
        else if (visible.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 32),
            decoration: PurpleStyle.glass(),
            child: const Center(
              child: Text(
                'ایجنت‌ای با این مشخصات پیدا نشد.',
                style: TextStyle(color: PurpleStyle.labelText),
              ),
            ),
          )
        else
          for (final a in visible) _agentCard(a),
        const SizedBox(height: 8),
        PurpleStyle.sectionHeader(
          'فعالیت‌های اخیر',
          actionLabel: 'مشاهده همه',
          onAction: widget.onViewAllActivity,
        ),
        const SizedBox(height: 12),
        if (_recent.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'هنوز فعالیتی ثبت نشده است.',
              style: TextStyle(color: PurpleStyle.labelText),
            ),
          )
        else
          for (final e in _recent) _activityRow(e),
      ],
    );
  }
}
