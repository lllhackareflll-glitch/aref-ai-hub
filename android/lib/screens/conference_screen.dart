import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/api_client.dart';
import '../services/provider_urls.dart';
import 'profile_browser_screen.dart';

/// Top-level create-conference dialog, extracted from
/// [_ConferenceListScreenState._createRoom] so the messenger shell
/// (and any other screen) can open the exact same flow: title +
/// brief, member checkboxes (min 1), an inline add-account form
/// (with the URL field for a custom website and the VPN switch),
/// and inline validation that keeps the dialog open on error.
/// [initialTitle]/[initialBrief]/[initialMemberIds] pre-fill the
/// dialog (e.g. from a template). Returns true when a room was
/// created and saved.
Future<bool> showCreateConferenceDialog(
  BuildContext context, {
  String? initialTitle,
  String? initialBrief,
  List<String>? initialMemberIds,
}) async {
  final api = ApiClient();
  List<AgentAccount> accounts = [];
  // Reload accounts fresh: a stale list would wrongly block creation
  // right after the user added an account.
  try {
    accounts = await api.listAccounts();
  } catch (_) {}
  // The "+" button ALWAYS opens the create dialog, even with zero
  // accounts: an empty list used to show only a brief SnackBar and
  // return, which looked like a dead button. The dialog itself
  // offers to add the first account inline.
  final titleController =
      TextEditingController(text: initialTitle ?? '');
  final briefController =
      TextEditingController(text: initialBrief ?? '');
  final selected = <String>{...?initialMemberIds};
  // Inline validation error, shown in red inside the dialog (not
  // a SnackBar after it closed).
  String? errorText;
  // Inline add-account form state, inside the same dialog.
  bool showAddAccount = false;
  String newProvider = 'muse';
  final newNameController = TextEditingController();
  final newUrlController = TextEditingController();
  bool requireVpn = false;
  bool addingAccount = false;
  // Providers offered by the inline add-account form: every
  // provider that opens a web workspace. API-only providers
  // (e.g. ModelGo) have no website, so an account for them would
  // open to nothing — they are set up in the Vault instead.
  final providers = Map.fromEntries(providerLabels.entries.where(
      (e) => providerInfoFor(e.key)?.kind != 'api'));
  // Inline add-account form: provider dropdown + name field + save.
  // It takes the dialog's setDialogState so it can refresh the
  // member checkboxes in place after an account is added — the
  // create dialog never closes.
  Widget addAccountForm(void Function(void Function()) setDialogState) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Align(
          alignment: Alignment.centerRight,
          child: Text('افزودن حساب جدید:',
              style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: newProvider,
          decoration: const InputDecoration(labelText: 'سرویس'),
          items: providers.entries
              .map((e) =>
                  DropdownMenuItem(value: e.key, child: Text(e.value)))
              .toList(),
          onChanged: (v) => setDialogState(() => newProvider = v ?? 'muse'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: newNameController,
          decoration: const InputDecoration(
            labelText: 'نام حساب',
            hintText: 'مثلاً Muse شخصی',
          ),
        ),
        if (newProvider == 'generic') ...[
          const SizedBox(height: 12),
          TextField(
            controller: newUrlController,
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
        SwitchListTile(
          title: const Text('فقط با فیلترشکن باز شود'),
          subtitle: const Text(
              'اگر فیلترشکن وصل نباشد، این حساب اصلاً باز نمی‌شود تا آی‌پی و لوکیشن لو نرود.'),
          value: requireVpn,
          onChanged: (v) => setDialogState(() => requireVpn = v),
        ),
        const SizedBox(height: 12),
        ElevatedButton(
          onPressed: addingAccount
              ? null
              : () async {
                  final name = newNameController.text.trim();
                  if (name.isEmpty) {
                    setDialogState(
                        () => errorText = 'نام حساب را وارد کنید.');
                    return;
                  }
                  if (newProvider == 'generic') {
                    final url = newUrlController.text.trim();
                    if (!url.startsWith('http://') &&
                        !url.startsWith('https://')) {
                      setDialogState(() => errorText =
                          'آدرس وب‌سایت باید با http:// یا https:// شروع شود.');
                      return;
                    }
                  }
                  setDialogState(() => addingAccount = true);
                  try {
                    final account = await api.createAccount(
                      newProvider,
                      name,
                      websiteUrl: newProvider == 'generic'
                          ? newUrlController.text.trim()
                          : null,
                      requireVpn: requireVpn,
                    );
                    accounts = await api.listAccounts();
                    setDialogState(() {
                      addingAccount = false;
                      showAddAccount = false;
                      errorText = null;
                      newNameController.clear();
                      newUrlController.clear();
                      requireVpn = false;
                      // Auto-select the new account so the user can
                      // continue creating right away.
                      selected.add(account.id);
                    });
                  } catch (e) {
                    setDialogState(() {
                      addingAccount = false;
                      errorText = 'افزودن حساب ناموفق بود: $e';
                    });
                  }
                },
          child: addingAccount
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('افزودن حساب'),
        ),
      ],
    );
  }
  final created = await showDialog<bool>(
    context: context,
    builder: (context) => Directionality(
      textDirection: TextDirection.rtl,
      child: StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('کنفرانس جدید'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(labelText: 'موضوع'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: briefController,
                  decoration: const InputDecoration(
                    labelText: 'پیام شما (یک پیام برای همه)',
                    hintText: 'کاری که باید تحلیل و اجرا شود…',
                  ),
                  maxLines: 4,
                ),
                const SizedBox(height: 12),
                if (accounts.isEmpty && !showAddAccount) ...[
                  const Text(
                    'هنوز حسابی ندارید — برای ساخت کنفرانس اول یک حساب اضافه کنید.',
                    style: TextStyle(color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(
                      onPressed: () =>
                          setDialogState(() => showAddAccount = true),
                      child: const Text('افزودن حساب'),
                    ),
                  ),
                ] else if (showAddAccount) ...[
                  addAccountForm(setDialogState),
                  if (accounts.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () =>
                            setDialogState(() => showAddAccount = false),
                        child: const Text('بازگشت به انتخاب اعضا'),
                      ),
                    ),
                  ],
                ] else ...[
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text('اعضا (حداقل ۱ حساب):'),
                  ),
                  for (final a in accounts)
                    CheckboxListTile(
                      title: Text(a.displayName),
                      subtitle: Text(a.providerSlug),
                      value: selected.contains(a.id),
                      onChanged: (v) => setDialogState(() {
                        errorText = null;
                        if (v == true) {
                          selected.add(a.id);
                        } else {
                          selected.remove(a.id);
                        }
                      }),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () =>
                          setDialogState(() => showAddAccount = true),
                      child: const Text('افزودن حساب جدید'),
                    ),
                  ),
                ],
                if (errorText != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    errorText!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              // Validate inline and keep the dialog open on error,
              // so the user sees the message instead of a SnackBar
              // after the dialog closed.
              onPressed: () {
                if (titleController.text.trim().isEmpty ||
                    briefController.text.trim().isEmpty) {
                  setDialogState(
                      () => errorText = 'موضوع و پیام را وارد کنید.');
                  return;
                }
                if (selected.isEmpty) {
                  setDialogState(
                      () => errorText = 'حداقل ۱ حساب انتخاب کنید.');
                  return;
                }
                Navigator.pop(context, true);
              },
              child: const Text('ساختن'),
            ),
          ],
        ),
      ),
    ),
  );
  if (created != true) return false;
  // Title, brief and at least 1 member were already validated
  // inline in the dialog (which stays open on error), so the data
  // is good by the time we get here.
  final room = ConferenceRoom(
    id: 'conf-${DateTime.now().millisecondsSinceEpoch}',
    title: titleController.text.trim(),
    brief: briefController.text.trim(),
    memberIds: selected.toList(),
  );
  try {
    await api.saveConference(room);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('ساخت کنفرانس ناموفق بود: $e')),
      );
    }
    return false;
  }
  return true;
}

/// Conference rooms: several connected AI accounts analyse ONE brief
/// from the user. The room works like a group chat: the brief is the
/// first message, each member's conclusion appears as its own message,
/// and after the discussion the members are voted into roles — one
/// executor (مجری) runs the work, one supervisor (ناظر) watches it,
/// one chief (ریس) has the final say.
///
/// The agents answer in their own workspaces (each provider's own
/// chat); the room gathers their conclusions here. No provider offers
/// an API for agents to talk to each other directly, so nothing here
/// pretends they do.
class ConferenceListScreen extends StatefulWidget {
  const ConferenceListScreen({super.key});
  @override
  State<ConferenceListScreen> createState() => _ConferenceListScreenState();
}

class _ConferenceListScreenState extends State<ConferenceListScreen> {
  final api = ApiClient();
  List<ConferenceRoom> rooms = [];
  List<AgentAccount> accounts = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Per-call guard (same as the messenger screen): one failing
    // source leaves the other list intact and the screen shows,
    // instead of a throw leaving the lists empty/stale.
    try {
      rooms = await api.listConferences();
    } catch (_) {}
    try {
      accounts = await api.listAccounts();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _renameRoom(ConferenceRoom room) async {
    final nameController = TextEditingController(text: room.title);
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('ویرایش نام کنفرانس'),
          content: TextField(
            controller: nameController,
            decoration: const InputDecoration(labelText: 'نام کنفرانس'),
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
    await api.saveConference(room.copyWith(title: name));
    _load();
  }

  Future<void> _deleteRoom(ConferenceRoom room) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف کنفرانس'),
        content: Text('کنفرانس «${room.title}» حذف شود؟'),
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
      await api.deleteConference(room.id);
      _load();
    }
  }

  Future<void> _createRoom() async {
    final created = await showCreateConferenceDialog(context);
    if (created) await _load();
  }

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

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('کنفرانس‌ها'),
        ),
        body: rooms.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('هنوز کنفرانسی ساخته نشده است.'),
                      const SizedBox(height: 8),
                      const Text(
                        'چند حساب هوش مصنوعی روی یک پیام با هم بحث می‌کنند، یکی نتیجه می‌گیرد و یکی اجرا می‌کند.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final r in rooms)
                    ListTile(
                      title: Text(r.title),
                      subtitle: Text(
                          '${r.memberIds.length} عضو • ${_stageLabel(r)}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit),
                            tooltip: 'ویرایش نام',
                            onPressed: () => _renameRoom(r),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete),
                            tooltip: 'حذف',
                            onPressed: () => _deleteRoom(r),
                          ),
                          const Icon(Icons.chevron_left),
                        ],
                      ),
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ConferenceDetailScreen(
                              room: r,
                              accounts: accounts,
                            ),
                          ),
                        );
                        _load();
                      },
                    ),
                ],
              ),
        floatingActionButton: FloatingActionButton(
          onPressed: _createRoom,
          tooltip: 'کنفرانس جدید',
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

/// Mission Control room: the agents sit in a row on the LEFT, the
/// selected one is shown LARGE on the RIGHT, and the conference thread
/// runs below it. Every message the user sends is discussed by ALL
/// members together; one member's result wins the vote and one member
/// (the executor) runs it.
///
/// HONESTY: turns, votes and the final conclusion come ONLY from text
/// the user pastes or types. Nothing here generates, simulates or
/// fakes an agent reply. A member with no turn yet shows
/// "هنوز پاسخی ثبت نشده" — never an invented reply.
class ConferenceDetailScreen extends StatefulWidget {
  final ConferenceRoom room;
  final List<AgentAccount> accounts;
  const ConferenceDetailScreen({
    super.key,
    required this.room,
    required this.accounts,
  });
  @override
  State<ConferenceDetailScreen> createState() =>
      _ConferenceDetailScreenState();
}

class _ConferenceDetailScreenState extends State<ConferenceDetailScreen> {
  static const _bg = Color(0xFF05070F);
  static const _surface = Color(0xFF0E1526);
  static const _gold = Color(0xFFD4AF37);
  static const _userTurnId = 'user';

  final api = ApiClient();
  late ConferenceRoom room;
  String? _selectedId;
  String? _turnMemberId;
  final _messageController = TextEditingController();
  final _turnTextController = TextEditingController();
  late final TextEditingController _finalController;
  final _votesDraft = <String, String?>{};

  @override
  void initState() {
    super.initState();
    room = widget.room;
    _finalController =
        TextEditingController(text: room.finalConclusion ?? '');
    final members = _members();
    if (members.isNotEmpty) {
      _selectedId = members.first.id;
      _turnMemberId = members.first.id;
    }
    _votesDraft.addAll(room.votes);
  }

  @override
  void dispose() {
    _messageController.dispose();
    _turnTextController.dispose();
    _finalController.dispose();
    super.dispose();
  }

  AgentAccount? _account(String id) {
    for (final a in widget.accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  List<AgentAccount> _members() =>
      room.memberIds.map(_account).whereType<AgentAccount>().toList();

  List<String> _rolesOf(String id) {
    final roles = <String>[];
    if (room.executorId == id) roles.add('مجری');
    if (room.supervisorId == id) roles.add('ناظر');
    if (room.chiefId == id) roles.add('ریس');
    return roles;
  }

  List<DiscussionTurn> _turnsOf(String id) =>
      room.turns.where((t) => t.accountId == id).toList();

  int _votesFor(String id) =>
      room.votes.values.where((v) => v == id).length;

  String? _voteWinner() {
    if (room.votes.isEmpty) return null;
    final tally = <String, int>{};
    for (final v in room.votes.values) {
      tally[v] = (tally[v] ?? 0) + 1;
    }
    String? winner;
    var best = 0;
    for (final m in _members()) {
      final c = tally[m.id] ?? 0;
      if (c > best) {
        best = c;
        winner = m.id;
      }
    }
    return winner;
  }

  String get _stageLabel {
    switch (room.stage) {
      case 'voting':
        return 'رای‌گیری';
      case 'running':
        return 'در حال اجرا';
      case 'done':
        return 'انجام شد';
      default:
        return 'در حال گفت‌وگو';
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'connected':
        return 'متصل';
      case 'paused':
        return 'متوقف';
      case 'expired':
        return 'منقضی';
      default:
        return 'نیاز به ورود';
    }
  }

  String _senderName(String accountId) {
    if (accountId == _userTurnId) return 'شما';
    return _account(accountId)?.displayName ?? 'عضو حذف‌شده';
  }

  Map<int, List<DiscussionTurn>> _groupedTurns() {
    final map = <int, List<DiscussionTurn>>{};
    for (final t in room.turns) {
      map.putIfAbsent(t.round, () => []).add(t);
    }
    final sorted = <int, List<DiscussionTurn>>{};
    for (final k in map.keys.toList()..sort()) {
      sorted[k] = map[k]!;
    }
    return sorted;
  }

  Future<bool> _saveRoom() async {
    try {
      await api.saveConference(room);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره نشد: $e')),
        );
      }
      return false;
    }
    if (mounted) setState(() {});
    return true;
  }

  Future<void> _saveRoles() async {
    // Roles are saved immediately when picked (_pickRole); this just
    // persists the room again. Stage changes only via the explicit
    // buttons (start voting / start execution / mark done), so saving
    // roles never jumps the room straight to "running".
    if (await _saveRoom() && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نقش‌ها ذخیره شد.')),
      );
    }
  }

  Future<void> _pickRole(String role, String? memberId) async {
    try {
      switch (role) {
        case 'executor':
          room = memberId == null
              ? room.copyWith(clearExecutor: true)
              : room.copyWith(executorId: memberId);
          break;
        case 'supervisor':
          room = memberId == null
              ? room.copyWith(clearSupervisor: true)
              : room.copyWith(supervisorId: memberId);
          break;
        case 'chief':
          room = memberId == null
              ? room.copyWith(clearChief: true)
              : room.copyWith(chiefId: memberId);
          break;
      }
      if (room.stage == 'discussion' &&
          room.executorId != null &&
          room.supervisorId != null &&
          room.chiefId != null) {
        room = room.copyWith(stage: 'voting');
      }
      await api.saveConference(room);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره نشد: $e')),
        );
      }
      return;
    }
    setState(() {});
  }

  Future<void> _deleteRoom() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف کنفرانس'),
        content: Text('کنفرانس «${room.title}» حذف شود؟'),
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
      await api.deleteConference(room.id);
      if (mounted) Navigator.pop(context);
    }
  }

  /// A new message for everyone: it becomes a user turn in the current
  /// round, and the round number goes up so members can react in the
  /// new round.
  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    final turn = DiscussionTurn(
      id: 'turn-${DateTime.now().millisecondsSinceEpoch}',
      accountId: _userTurnId,
      round: room.currentRound,
      text: text,
      createdAt: DateTime.now(),
    );
    room = room.copyWith(
      turns: [...room.turns, turn],
      currentRound: room.currentRound + 1,
    );
    _messageController.clear();
    await _saveRoom();
  }

  /// The ONLY way a member turn enters the room: the user pastes the
  /// member's reply (copied from that member's own workspace) here.
  Future<void> _registerTurn() async {
    final member =
        _turnMemberId == null ? null : _account(_turnMemberId!);
    final text = _turnTextController.text.trim();
    if (member == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اول یک عضو انتخاب کنید.')),
      );
      return;
    }
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('پاسخ عضو را بنویسید یا بچسبانید.')),
      );
      return;
    }
    final turn = DiscussionTurn(
      id: 'turn-${DateTime.now().millisecondsSinceEpoch}',
      accountId: member.id,
      round: room.currentRound,
      text: text,
      createdAt: DateTime.now(),
    );
    room = room.copyWith(turns: [...room.turns, turn]);
    _turnTextController.clear();
    if (await _saveRoom() && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('پاسخ ${member.displayName} ثبت شد.')),
      );
    }
  }

  void _copyConversation() {
    final b = StringBuffer();
    b.writeln('کنفرانس: ${room.title}');
    b.writeln('پیام: ${room.brief}');
    final rounds = _groupedTurns();
    for (final round in rounds.keys) {
      b.writeln();
      b.writeln('دور $round:');
      for (final t in rounds[round]!) {
        b.writeln('- ${_senderName(t.accountId)}: ${t.text}');
      }
    }
    if (room.votes.isNotEmpty) {
      b.writeln();
      b.writeln('رای‌ها:');
      for (final e in room.votes.entries) {
        b.writeln('- ${_senderName(e.key)} → ${_senderName(e.value)}');
      }
    }
    if (room.finalConclusion != null &&
        room.finalConclusion!.trim().isNotEmpty) {
      b.writeln();
      b.writeln('نتیجه نهایی: ${room.finalConclusion}');
    }
    Clipboard.setData(ClipboardData(text: b.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('گفت‌وگو کپی شد.')),
    );
  }

  Future<void> _startVoting() async {
    room = room.copyWith(stage: 'voting');
    await _saveRoom();
  }

  Future<void> _saveVotes() async {
    final candidates =
        _members().where((m) => _turnsOf(m.id).isNotEmpty).toList();
    final votes = <String, String>{};
    for (final e in _votesDraft.entries) {
      final voter = _account(e.key);
      final candidate = e.value == null ? null : _account(e.value!);
      if (voter != null &&
          candidate != null &&
          candidates.any((c) => c.id == candidate.id)) {
        votes[e.key] = e.value!;
      }
    }
    room = room.copyWith(votes: votes);
    if (await _saveRoom() && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('رای‌ها ثبت شد.')),
      );
    }
  }

  Future<void> _saveFinalConclusion() async {
    final text = _finalController.text.trim();
    room = text.isEmpty
        ? room.copyWith(clearFinalConclusion: true)
        : room.copyWith(finalConclusion: text);
    if (await _saveRoom() && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نتیجه نهایی ثبت شد.')),
      );
    }
  }

  Future<void> _startExecution() async {
    final executor =
        room.executorId == null ? null : _account(room.executorId!);
    if (executor == null) return;
    final text = (room.finalConclusion?.trim().isNotEmpty ?? false)
        ? room.finalConclusion!.trim()
        : room.brief;
    await Clipboard.setData(ClipboardData(text: text));
    room = room.copyWith(stage: 'running', status: 'decided');
    if (!await _saveRoom()) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('متن اجرا کپی شد؛ فضای کاری مجری باز می‌شود.')),
    );
    await Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => ProfileBrowserScreen(account: executor)),
    );
  }

  Future<void> _markDone() async {
    room = room.copyWith(stage: 'done', status: 'done');
    await _saveRoom();
  }

  Widget _memberDropdown(String label, String? value, String role) {
    final members =
        room.memberIds.map(_account).whereType<AgentAccount>().toList();
    // A stored role may point at an account that was deleted since:
    // guard the value, or the dropdown crashes (no matching item).
    final safeValue =
        (value != null && members.any((m) => m.id == value)) ? value : null;
    return DropdownButtonFormField<String>(
      value: safeValue,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(value: null, child: Text('— انتخاب —')),
        for (final m in members)
          DropdownMenuItem(value: m.id, child: Text(m.displayName)),
      ],
      onChanged: (v) => _pickRole(role, v),
    );
  }

  @override
  Widget build(BuildContext context) {
    final members = _members();
    final selected = _selectedId == null ? null : _account(_selectedId!);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: Text(room.title),
          actions: [
            IconButton(
              icon: const Icon(Icons.delete),
              tooltip: 'حذف کنفرانس',
              onPressed: _deleteRoom,
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(members.length),
            _buildStatusCards(members),
            Expanded(
              // LTR Row: the agents list sits physically on the LEFT,
              // the selected agent's large card on the RIGHT. Persian
              // text inside each panel stays RTL (see _buildLeftPanel
              // and _buildRightPanel).
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildLeftPanel(members),
                    Expanded(child: _buildRightPanel(selected)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(int memberCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(room.title,
              style:
                  const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text('وضعیت همه اعضا، همه پیام‌ها، همه رای‌ها',
              style: TextStyle(color: Colors.grey)),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: _gold),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(_stageLabel,
                    style: const TextStyle(color: _gold, fontSize: 12)),
              ),
              const SizedBox(width: 8),
              Text('$memberCount عضو',
                  style: const TextStyle(color: Colors.grey)),
              const SizedBox(width: 8),
              Text('دور ${room.currentRound}',
                  style: const TextStyle(color: Colors.grey)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCards(List<AgentAccount> members) {
    return SizedBox(
      height: 78,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final m in members) _statusCard(m),
        ],
      ),
    );
  }

  Widget _statusCard(AgentAccount m) {
    final roles = _rolesOf(m.id);
    final selected = _selectedId == m.id;
    return GestureDetector(
      onTap: () => setState(() => _selectedId = m.id),
      child: Container(
        width: 150,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: selected ? _gold : _gold.withOpacity(0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _statusDot(m.status),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(m.displayName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (roles.isNotEmpty)
              Text(roles.join(' • '),
                  style: const TextStyle(color: _gold, fontSize: 11))
            else
              Text(m.providerSlug,
                  style: const TextStyle(color: Colors.grey, fontSize: 11)),
          ],
        ),
      ),
    );
  }

  Widget _statusDot(String status) {
    final color = status == 'connected'
        ? Colors.green
        : (status == 'paused' || status == 'expired')
            ? Colors.orange
            : Colors.grey;
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  Widget _roleChip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: _gold.withOpacity(0.2),
          borderRadius: BorderRadius.circular(10),
        ),
        child:
            Text(label, style: const TextStyle(color: _gold, fontSize: 11)),
      );

  Widget _countChip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label,
            style: const TextStyle(color: Colors.grey, fontSize: 11)),
      );

  Widget _buildLeftPanel(List<AgentAccount> members) {
    return Container(
      width: 300,
      decoration: BoxDecoration(
        color: _surface.withOpacity(0.5),
        border: Border(right: BorderSide(color: _gold.withOpacity(0.25))),
      ),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Text('AGENTS — برای باز کردن بزنید',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: Colors.grey)),
            ),
            Expanded(
              child: members.isEmpty
                  ? const Center(child: Text('عضوی نیست.'))
                  : ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      children: [
                        for (final m in members) _agentRow(m),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _agentRow(AgentAccount m) {
    final roles = _rolesOf(m.id);
    final turns = _turnsOf(m.id).length;
    final selected = _selectedId == m.id;
    final initial = m.displayName.isNotEmpty ? m.displayName[0] : '?';
    return GestureDetector(
      onTap: () => setState(() => _selectedId = m.id),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected ? _gold.withOpacity(0.15) : _surface,
          borderRadius: BorderRadius.circular(12),
          border:
              Border.all(color: selected ? _gold : _gold.withOpacity(0.2)),
        ),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: _gold.withOpacity(0.25),
              foregroundColor: _gold,
              child: Text(initial,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(m.displayName,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      _statusDot(m.status),
                    ],
                  ),
                  Text(m.providerSlug,
                      style:
                          const TextStyle(color: Colors.grey, fontSize: 12)),
                  if (roles.isNotEmpty || turns > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final r in roles) _roleChip(r),
                          if (turns > 0) _countChip('$turns پیام'),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRightPanel(AgentAccount? selected) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (selected == null)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('عضوی انتخاب نشده است.'),
              ),
            )
          else
            _selectedAgentCard(selected),
          const SizedBox(height: 16),
          const Text('گفت‌وگو',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          _threadCard(),
          const SizedBox(height: 16),
          _composerSection(),
          const SizedBox(height: 16),
          _registerTurnSection(),
          const SizedBox(height: 16),
          _votingSection(),
          const SizedBox(height: 16),
          _rolesSection(),
          const SizedBox(height: 16),
          _conclusionSection(),
          const SizedBox(height: 16),
          _executionSection(),
          const SizedBox(height: 16),
          const Text(
            'توضیح: هر عضو پیام را در فضای کاری خودش (مرورگر داخلی با پروفایل جداگانه خودش) تحلیل می‌کند و نتیجه‌اش اینجا جمع می‌شود؛ سرویس‌ها API مستقیمی برای گفت‌وگوی ایجنت‌ها با هم ندارند. پاسخ‌ها فقط از متنی که شما از فضای کاری عضو کپی می‌کنید ثبت می‌شوند؛ هیچ پاسخی به‌صورت خودکار ساخته نمی‌شود.',
            style: TextStyle(color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget _selectedAgentCard(AgentAccount m) {
    final roles = _rolesOf(m.id);
    final turns = _turnsOf(m.id).length;
    final votes = _votesFor(m.id);
    final initial = m.displayName.isNotEmpty ? m.displayName[0] : '?';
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 32,
                backgroundColor: _gold.withOpacity(0.25),
                foregroundColor: _gold,
                child: Text(initial,
                    style: const TextStyle(
                        fontSize: 28, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.displayName,
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.bold)),
                    Text(m.providerSlug,
                        style: const TextStyle(color: Colors.grey)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        _statusDot(m.status),
                        const SizedBox(width: 6),
                        Text(_statusLabel(m.status),
                            style: const TextStyle(
                                color: Colors.grey, fontSize: 12)),
                      ],
                    ),
                    if (roles.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 6,
                          children: [for (final r in roles) _roleChip(r)],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _statBox('پیام‌ها', '$turns'),
              const SizedBox(width: 8),
              _statBox('رای‌های گرفته', '$votes'),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => ProfileBrowserScreen(account: m)),
              ),
              child: const Text('OPEN CONTROL ROOM →'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statBox(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Text(value,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.bold)),
            Text(label,
                style: const TextStyle(color: Colors.grey, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _threadCard() {
    final rounds = _groupedTurns();
    final hasLegacy =
        room.conclusions.values.any((v) => v.trim().isNotEmpty);
    return Container(
      height: 420,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _gold.withOpacity(0.25)),
      ),
      child: ListView(
        children: [
          _ChatBubble(sender: 'شما', text: room.brief, isUser: true),
          if (hasLegacy) ...[
            const SizedBox(height: 8),
            const Text('نتیجه‌های ثبت‌شده قبلی:',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final e in room.conclusions.entries)
              if (e.value.trim().isNotEmpty)
                _ChatBubble(
                  sender: _senderName(e.key),
                  text: e.value,
                  isUser: false,
                ),
          ],
          if (room.turns.isEmpty && !hasLegacy) ...[
            const SizedBox(height: 12),
            const Text(
              'هنوز پاسخی ثبت نشده است. پاسخ هر عضو را از فضای کاری خودش کپی کنید و با «ثبت پاسخ عضو» پایین ثبت کنید.',
              style: TextStyle(color: Colors.grey),
            ),
          ],
          for (final round in rounds.keys) ...[
            const SizedBox(height: 8),
            Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: _gold.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text('دور $round',
                    style: const TextStyle(color: _gold, fontSize: 12)),
              ),
            ),
            for (final t in rounds[round]!)
              _ChatBubble(
                sender: _senderName(t.accountId),
                text: t.text,
                isUser: t.accountId == _userTurnId,
              ),
          ],
          if (room.votes.isNotEmpty) ...[
            const SizedBox(height: 12),
            _votesSummaryCard(),
          ],
          if (room.finalConclusion != null &&
              room.finalConclusion!.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: _gold, width: 1.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('نتیجه نهایی',
                      style: TextStyle(
                          color: _gold, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(room.finalConclusion!),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _votesSummaryCard() {
    final winner = _voteWinner();
    final tally = <String, int>{};
    for (final v in room.votes.values) {
      tally[v] = (tally[v] ?? 0) + 1;
    }
    final candidates = _members()
        .where((m) => (tally[m.id] ?? 0) > 0)
        .toList()
      ..sort((a, b) => (tally[b.id] ?? 0).compareTo(tally[a.id] ?? 0));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _gold.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('رای‌ها', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          for (final e in room.votes.entries)
            Text('${_senderName(e.key)} → ${_senderName(e.value)}',
                style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 6),
          for (final c in candidates)
            Row(
              children: [
                Expanded(child: Text(c.displayName)),
                Text('${tally[c.id]} رای',
                    style: TextStyle(
                        fontWeight: winner == c.id
                            ? FontWeight.bold
                            : FontWeight.normal,
                        color: winner == c.id ? _gold : Colors.grey)),
                if (winner == c.id)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: Text('★ برنده',
                        style: TextStyle(color: _gold, fontSize: 12)),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _composerSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _messageController,
          decoration: const InputDecoration(
            labelText: 'پیام جدید برای همه اعضا…',
            hintText: 'پیام را بنویسید؛ با ارسال، دور جدید شروع می‌شود.',
          ),
          maxLines: 3,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ElevatedButton(
                onPressed: _sendMessage,
                child: const Text('پیام جدید برای همه'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.copy),
                label: const Text('کپی گفت‌وگو برای اعضا'),
                onPressed: _copyConversation,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _registerTurnSection() {
    final members = _members();
    final safeMember = (_turnMemberId != null &&
            members.any((m) => m.id == _turnMemberId))
        ? _turnMemberId
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('ثبت پاسخ عضو:',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: safeMember,
          decoration: const InputDecoration(labelText: 'کدام عضو پاسخ داده؟'),
          items: [
            for (final m in members)
              DropdownMenuItem(value: m.id, child: Text(m.displayName)),
          ],
          onChanged: (v) => setState(() => _turnMemberId = v),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _turnTextController,
          decoration: const InputDecoration(
            labelText: 'پاسخ عضو را اینجا بچسبانید…',
            hintText: 'متن پاسخ را از فضای کاری عضو کپی کنید.',
          ),
          maxLines: 4,
        ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _registerTurn,
          child: const Text('ثبت پاسخ'),
        ),
        const Text(
          'پاسخ‌ها فقط از متنی که شما می‌چسبانید ثبت می‌شوند؛ هیچ پاسخی به‌صورت خودکار ساخته نمی‌شود.',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
      ],
    );
  }

  Widget _votingSection() {
    final members = _members();
    final candidates =
        members.where((m) => _turnsOf(m.id).isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('رای‌گیری:', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (room.stage == 'discussion')
          ElevatedButton(
            onPressed: _startVoting,
            child: const Text('شروع رای‌گیری'),
          ),
        if (room.stage == 'voting' || room.votes.isNotEmpty) ...[
          if (candidates.isEmpty)
            const Text(
              'هنوز هیچ عضوی پاسخی ثبت نکرده است؛ رای فقط به نتیجه عضوهایی داده می‌شود که پاسخ داده‌اند.',
              style: TextStyle(color: Colors.grey),
            ),
          for (final voter in members) ...[
            const SizedBox(height: 8),
            _voteDropdown(voter, candidates),
          ],
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: _saveVotes,
            child: const Text('ثبت رای‌ها'),
          ),
          if (room.votes.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'نتیجه رای‌ها در گفت‌وگو بالا نمایش داده می‌شود.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ),
        ],
      ],
    );
  }

  Widget _voteDropdown(AgentAccount voter, List<AgentAccount> candidates) {
    final draft = _votesDraft[voter.id];
    final safeValue =
        (draft != null && candidates.any((c) => c.id == draft)) ? draft : null;
    return DropdownButtonFormField<String>(
      value: safeValue,
      decoration: InputDecoration(
          labelText: 'رای «${voter.displayName}» به نتیجه کدام عضو؟'),
      items: [
        const DropdownMenuItem(value: null, child: Text('— انتخاب —')),
        for (final c in candidates)
          DropdownMenuItem(value: c.id, child: Text(c.displayName)),
      ],
      onChanged: (v) => setState(() => _votesDraft[voter.id] = v),
    );
  }

  Widget _rolesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('نقش‌ها:', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        _memberDropdown(
            'مجری — کار را عملی می‌کند', room.executorId, 'executor'),
        const SizedBox(height: 8),
        _memberDropdown(
            'ناظر — بر اجرا نظارت می‌کند', room.supervisorId, 'supervisor'),
        const SizedBox(height: 8),
        _memberDropdown(
            'ریس — حرف آخر را می‌زند', room.chiefId, 'chief'),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _saveRoles,
          child: const Text('ثبت نقش‌ها'),
        ),
      ],
    );
  }

  Widget _conclusionSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('نتیجه نهایی ریس:',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        TextField(
          controller: _finalController,
          decoration: const InputDecoration(
            labelText: 'نتیجه نهایی ریس',
            hintText: 'نتیجه‌ای که همه روی آن توافق کردند…',
          ),
          maxLines: 4,
        ),
        if (room.chiefId == null)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'هنوز ریس انتخاب نشده است؛ نتیجه نهایی را ریس ثبت می‌کند.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _saveFinalConclusion,
          child: const Text('ثبت نتیجه نهایی'),
        ),
      ],
    );
  }

  Widget _executionSection() {
    final executor =
        room.executorId == null ? null : _account(room.executorId!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('اجرا:', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: executor == null ? null : _startExecution,
          child: Text(executor == null
              ? 'اول مجری را انتخاب کنید'
              : 'شروع اجرا با مجری (${executor.displayName})'),
        ),
        if (room.stage == 'running') ...[
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: _markDone,
            child: const Text('علامت انجام شد'),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'وضعیت: ${room.memberIds.length} عضو • ${room.turns.length} پیام ثبت‌شده • $_stageLabel',
          style: const TextStyle(color: Colors.grey),
        ),
      ],
    );
  }
}

class _ChatBubble extends StatelessWidget {
  final String sender;
  final String text;
  final bool isUser;
  const _ChatBubble({
    required this.sender,
    required this.text,
    required this.isUser,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isUser ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isUser
              ? const Color(0xFFD4AF37).withOpacity(0.2)
              : const Color(0xFF0E1526),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(sender,
                style: const TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 12)),
            const SizedBox(height: 4),
            Text(text),
          ],
        ),
      ),
    );
  }
}
