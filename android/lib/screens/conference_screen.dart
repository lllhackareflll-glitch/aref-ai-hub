import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../council/widgets/council_avatar.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/api_client.dart';
import '../services/provider_urls.dart';
import '../services/safe_decode.dart';
import '../services/settings_service.dart';
import '../services/thread_service.dart';
import '../widgets/editable_avatar.dart';
import '../widgets/service_avatar.dart';
import 'profile_browser_screen.dart';

/// Top-level create-conference dialog, extracted from the old
/// conference list screen's _createRoom so the messenger shell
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
  // Room photo, picked with EditableAvatar below; saved on the
  // room (ConferenceRoom.avatarPath) so it survives restarts.
  String? roomAvatarPath;
  // Finding 13/14: every member checkbox defaults to CHECKED —
  // the user unchecks the ones they do not want, instead of
  // having to check each one.
  final selected = <String>{
    ...?initialMemberIds ?? accounts.map((a) => a.id),
  };
  // Scroll controller: on a validation failure the dialog scrolls
  // to the top, where the inline error sits (finding 13/14).
  final scrollController = ScrollController();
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
            controller: scrollController,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(labelText: 'موضوع'),
                ),
                // Finding 13/14: the validation error sits directly
                // under the title field (never below the fold), and
                // a SnackBar fires too.
                if (errorText != null) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      errorText!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                // Room photo: tap to pick; without a photo the
                // room shows the first letter of its title on gold.
                Center(
                  child: EditableAvatar(
                    avatarPath: roomAvatarPath,
                    name: titleController.text.trim().isEmpty
                        ? 'کنفرانس'
                        : titleController.text.trim(),
                    onChanged: (p) =>
                        setDialogState(() => roomAvatarPath = p),
                    radius: 28,
                    brandColor: 0xFFD4AF37,
                    prefix: 'conference-avatar',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: briefController,
                  decoration: const InputDecoration(
                    // Finding 13/14: the brief is optional — only
                    // the title is required.
                    labelText: 'پیام شما (اختیاری)',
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
                      secondary: ServiceAvatar.forAccount(a, radius: 18),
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
              // after the dialog closed. Finding 13/14: only the
              // title is required (the brief is optional); on
              // failure a SnackBar fires AND the inline error shows
              // under the title, with the dialog scrolled to top.
              onPressed: () {
                String? error;
                if (titleController.text.trim().isEmpty) {
                  error = 'موضوع را وارد کنید.';
                } else if (selected.isEmpty) {
                  error = 'حداقل ۱ حساب انتخاب کنید.';
                }
                if (error != null) {
                  setDialogState(() => errorText = error);
                  scrollController.animateTo(
                    0,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(error)),
                  );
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
  // Title and at least 1 member were already validated inline in
  // the dialog (which stays open on error), so the data is good by
  // the time we get here. The brief is optional (finding 13/14).
  // Finding 15: timestamp-only ids could collide within one
  // millisecond — add a random 32-bit suffix.
  final room = ConferenceRoom(
    id: 'conf_${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(1 << 32)}',
    title: titleController.text.trim(),
    brief: briefController.text.trim(),
    memberIds: selected.toList(),
    avatarPath: roomAvatarPath,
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

  /// §5: same as AgentChatScreen.onBack — when the room is
  /// embedded in the messenger's main pane (wide layout), the
  /// AppBar back button must clear the selection and show Home
  /// (the messenger's _goHome); Navigator.pop has nothing to pop
  /// there and the button did nothing. Null when pushed as its
  /// own route, where pop works.
  final VoidCallback? onBack;

  const ConferenceDetailScreen({
    super.key,
    required this.room,
    required this.accounts,
    this.onBack,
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
  /// Finding 21: the live account list, re-read from storage on
  /// open — [widget.accounts] is only the snapshot from the
  /// opener. Display names come from here; deleted ids are
  /// dropped from the room.
  late List<AgentAccount> _accounts;
  String? _selectedId;
  String? _turnMemberId;
  final _messageController = TextEditingController();
  final _turnTextController = TextEditingController();
  late final TextEditingController _finalController;
  final _votesDraft = <String, String?>{};
  // D13 "send to all": the last message broadcast to every member,
  // and the moment it was sent — replies are collected only after it.
  String? _pendingConferenceMessage;
  DateTime? _collectSince;

  /// §2: auto-send progress — the member currently being sent to
  /// ("در حال ارسال به X..."), shown as a banner above the
  /// composer while the sequential send runs. Null = idle.
  String? _autoSendProgress;

  /// §2: last auto-send results (memberId -> sent?). Shown in the
  /// summary dialog after the run; failed members can be opened
  /// from there to send manually.
  Map<String, bool>? _autoSendResults;

  @override
  void initState() {
    super.initState();
    room = widget.room;
    _accounts = widget.accounts;
    _finalController =
        TextEditingController(text: room.finalConclusion ?? '');
    // Finding 17: restore the persisted broadcast state.
    _pendingConferenceMessage = room.pendingMessage;
    _collectSince = room.collectSinceIso == null
        ? null
        : DateTime.tryParse(room.collectSinceIso!);
    final members = _members();
    if (members.isNotEmpty) {
      _selectedId = members.first.id;
      _turnMemberId = members.first.id;
    }
    _votesDraft.addAll(room.votes);
    // Finding 21: re-read accounts fresh and drop deleted ids.
    _reloadMembers();
  }

  /// Finding 21: on open, re-read accounts from ApiClient,
  /// rebuild the member list from [room.memberIds] (fresh display
  /// names), drop deleted ids, and store only memberIds in the
  /// room.
  Future<void> _reloadMembers() async {
    List<AgentAccount> fresh;
    try {
      fresh = await api.listAccounts();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final freshIds = fresh.map((a) => a.id).toSet();
    final kept =
        room.memberIds.where((id) => freshIds.contains(id)).toList();
    setState(() => _accounts = fresh);
    if (kept.length != room.memberIds.length) {
      room = room.copyWith(memberIds: kept);
      await api.saveConference(room);
      if (!mounted) return;
      setState(() {
        if (_selectedId != null && !kept.contains(_selectedId)) {
          _selectedId = kept.isEmpty ? null : kept.first;
        }
        if (_turnMemberId != null && !kept.contains(_turnMemberId)) {
          _turnMemberId = kept.isEmpty ? null : kept.first;
        }
      });
    }
  }

  @override
  void dispose() {
    _messageController.dispose();
    _turnTextController.dispose();
    _finalController.dispose();
    super.dispose();
  }

  AgentAccount? _account(String id) {
    for (final a in _accounts) {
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
    // Finding 17: persist the in-memory broadcast state whenever
    // it is set, so a reopened room keeps collecting replies to
    // the same message.
    if (_pendingConferenceMessage != null || _collectSince != null) {
      room = room.copyWith(
        pendingMessage:
            _pendingConferenceMessage ?? room.pendingMessage,
        collectSinceIso:
            _collectSince?.toIso8601String() ?? room.collectSinceIso,
      );
    }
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

  /// Finding 20: one member may not silently hold two roles.
  /// When the chosen member already holds another role, ask
  /// whether to move them ("جابه‌جا کردن") or cancel. Picking
  /// roles never jumps to voting — the user taps the explicit
  /// "رفتن به رای‌گیری" button (see _rolesSection) when ready.
  Future<void> _pickRole(String role, String? memberId) async {
    if (memberId != null) {
      final member = _account(memberId);
      final held = <String>[];
      if (room.executorId == memberId && role != 'executor') {
        held.add('مجری');
      }
      if (room.supervisorId == memberId && role != 'supervisor') {
        held.add('ناظر');
      }
      if (room.chiefId == memberId && role != 'chief') {
        held.add('ریس');
      }
      if (held.isNotEmpty) {
        final name = member?.displayName ?? 'این عضو';
        final move = await showDialog<bool>(
          context: context,
          builder: (ctx) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text(
                  '$name قبلاً «${held.join(' و ')}» است — نقش قبلی برداشته شود؟'),
              content: const Text(
                  'یک عضو نمی‌تواند هم‌زمان دو نقش داشته باشد. با «جابه‌جا کردن»، نقش قبلی برداشته و نقش جدید داده می‌شود.'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('لغو'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('جابه‌جا کردن'),
                ),
              ],
            ),
          ),
        );
        if (move != true) return;
        // Moving clears the other role(s) first.
        if (room.executorId == memberId && role != 'executor') {
          room = room.copyWith(clearExecutor: true);
        }
        if (room.supervisorId == memberId && role != 'supervisor') {
          room = room.copyWith(clearSupervisor: true);
        }
        if (room.chiefId == memberId && role != 'chief') {
          room = room.copyWith(clearChief: true);
        }
      }
    }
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
      if (!mounted) return;
      // §5 (same as the back button above): when embedded in the
      // messenger pane there is no route to pop — popping here
      // would pop the messenger route itself. Go Home via the
      // callback instead; only pop when pushed as its own route.
      // There is no local _load in this screen: the room list
      // lives in the messenger, which rebuilds from Home.
      if (widget.onBack != null) {
        widget.onBack!();
      } else {
        Navigator.pop(context);
      }
    }
  }

  /// Rename the room: same dialog shape as the messenger's
  /// _renameDepartment, saved via the existing copyWith + _saveRoom.
  /// The room photo is edited here too ([EditableAvatar]) and
  /// saved on the room (ConferenceRoom.avatarPath), so it
  /// survives restarts.
  Future<void> _renameRoom() async {
    final nameController = TextEditingController(text: room.title);
    String? avatarPath = room.avatarPath;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('تغییر نام کنفرانس'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                EditableAvatar(
                  avatarPath: avatarPath,
                  name: nameController.text.trim().isEmpty
                      ? room.title
                      : nameController.text.trim(),
                  onChanged: (p) =>
                      setDialogState(() => avatarPath = p),
                  radius: 28,
                  brandColor: 0xFFD4AF37,
                  prefix: 'conference-avatar',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  decoration:
                      const InputDecoration(labelText: 'نام کنفرانس'),
                ),
              ],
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
    if (name.isEmpty) return;
    room = room.copyWith(
      title: name,
      avatarPath: avatarPath,
      clearAvatarPath: avatarPath == null,
    );
    await _saveRoom();
  }

  /// Remove one member from the room (confirm dialog). Reuses the
  /// existing room model: memberIds minus the member, saved with
  /// _saveRoom. Roles the member held are cleared, their votes
  /// (given and received) are dropped, and the selection falls
  /// back to the first remaining member. The last member cannot
  /// be removed — delete the whole room instead. Turns stay as
  /// history; the member's account itself is untouched.
  Future<void> _removeMember(AgentAccount m) async {
    if (room.memberIds.length <= 1) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'آخرین عضو را نمی‌توان حذف کرد — برای بستن کنفرانس، خود کنفرانس را حذف کنید.')),
        );
      }
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('حذف «${m.displayName}» از کنفرانس؟'),
          content: const Text(
              'این عضو از کنفرانس حذف می‌شود؛ نقش‌ها و رای‌های او هم برداشته می‌شود. حساب او حذف نمی‌شود و پیام‌های ثبت‌شده‌اش باقی می‌ماند.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('حذف عضو'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final kept =
        room.memberIds.where((id) => id != m.id).toList();
    final votes = Map<String, String>.from(room.votes)
      ..removeWhere((voter, candidate) =>
          voter == m.id || candidate == m.id);
    _votesDraft.remove(m.id);
    room = room.copyWith(
      memberIds: kept,
      votes: votes,
      clearExecutor: room.executorId == m.id,
      clearSupervisor: room.supervisorId == m.id,
      clearChief: room.chiefId == m.id,
    );
    if (!await _saveRoom()) return;
    if (!mounted) return;
    setState(() {
      if (_selectedId == m.id) {
        _selectedId = kept.isEmpty ? null : kept.first;
      }
      if (_turnMemberId == m.id) {
        _turnMemberId = kept.isEmpty ? null : kept.first;
      }
    });
  }

  /// A new message for everyone: it becomes a user turn in the current
  /// round, and the round number goes up so members can react in the
  /// new round.
  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    final turn = DiscussionTurn(
      id: newId('turn'),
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
    if (!await _saveRoom()) {
      // Save failed (_saveRoom already showed the error): take
      // the turn back off the screen so a message that will not
      // survive closing the page is not shown as sent (D30).
      room = room.copyWith(
        turns: room.turns.where((t) => t.id != turn.id).toList(),
        currentRound: room.currentRound - 1,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('پیام ذخیره نشد. دوباره تلاش کنید.')),
        );
        setState(() {});
      }
      return;
    }
    // D13: the message was saved — start collecting replies to it.
    _pendingConferenceMessage = text;
    _collectSince = DateTime.now();
    if (mounted) setState(() {});
    // §2: when the toggle is ON, send the message to every
    // member's site automatically (sequential, visible, one at a
    // time). When OFF, only the manual per-member workspace flow
    // (the "فضای کاری" buttons in the replies card) runs.
    var autoSend = true;
    try {
      autoSend = (await AppSettingsStore().load()).autoSendToMembers;
    } catch (_) {
      autoSend = true;
    }
    if (autoSend && mounted) {
      unawaited(_autoSendToAllMembers(text));
    }
  }

  /// §2 — auto-send to all members (user override 2026-11-30
  /// 19:11). User-initiated ONLY: this runs because the user
  /// tapped send in this conference room. Sequential and visible:
  /// one member at a time, its workspace opens, the message is
  /// pre-filled, and after a short human-like delay the site's
  /// own Send button is clicked. After all members, a summary
  /// shows per-member sent/failed — a failed member's workspace
  /// can be opened from the summary to send manually. NO
  /// background auto-send, NO CAPTCHA/MFA bypass, NO auto-send in
  /// the single-agent chat (this method lives only in the
  /// conference room).
  Future<void> _autoSendToAllMembers(String text) async {
    final members = _members();
    if (members.isEmpty) return;
    final results = <String, bool>{};
    for (final m in members) {
      if (!mounted) break;
      setState(() => _autoSendProgress = 'در حال ارسال به ${m.displayName}...');
      final ok = await _autoSendToMember(m, text);
      results[m.id] = ok;
      if (mounted) setState(() => _autoSendResults = Map.of(results));
    }
    if (!mounted) return;
    setState(() => _autoSendProgress = null);
    final failed =
        members.where((m) => results[m.id] != true).toList();
    final sentCount = members.length - failed.length;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('ارسال خودکار به اعضا'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('به $sentCount از ${members.length} عضو ارسال شد.'
                    '${failed.isEmpty ? '' : ' برای بقیه ارسال انجام نشد — فضای کاریشان را باز کنید و دستی بفرستید.'}'),
                const SizedBox(height: 12),
                for (final m in members)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          results[m.id] == true
                              ? Icons.check_circle
                              : Icons.error,
                          color: results[m.id] == true
                              ? Colors.green
                              : Colors.red,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(m.displayName)),
                        Text(
                          results[m.id] == true
                              ? 'ارسال شد'
                              : 'ارسال نشد',
                          style: TextStyle(
                            color: results[m.id] == true
                                ? Colors.green
                                : Colors.red,
                          ),
                        ),
                        if (results[m.id] != true) ...[
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ProfileBrowserScreen(
                                    account: m,
                                    initialMessage: text,
                                  ),
                                ),
                              );
                              if (mounted) {
                                await _autoRegisterFromThread(m.id);
                                setState(() {});
                              }
                            },
                            child: const Text('فضای کاری'),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('باشه'),
            ),
          ],
        ),
      ),
    );
  }

  /// §2: send [text] to one member's site. Opens the member's
  /// workspace with autoSend: the browser pre-fills, waits, clicks
  /// the site's Send button, and pops with 'auto-sent' /
  /// 'auto-failed'. Returns true only on 'auto-sent'. Any
  /// exception, login wall, or missing send button = false (the
  /// member is reported as failed, never retried forever).
  Future<bool> _autoSendToMember(AgentAccount m, String text) async {
    try {
      final result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ProfileBrowserScreen(
            account: m,
            initialMessage: text,
            autoSend: true,
          ),
        ),
      );
      return result == 'auto-sent';
    } catch (_) {
      return false;
    }
  }

  /// §1: after returning from a member's workspace, turn the
  /// reply the browser auto-saved into the member's thread (§1
  /// capture) into a conference turn — so it appears in the room
  /// and can be discussed. Returns true when a turn was added.
  /// Silent when there is no new agent reply (e.g. the member has
  /// not answered yet, or the reply was already registered).
  /// The manual "ثبت پاسخ عضو" paste flow stays as backup.
  Future<bool> _autoRegisterFromThread(String memberId) async {
    try {
      final last = await ThreadStore().lastMessage(memberId);
      if (last == null || last.role != 'agent') return false;
      final text = last.text.trim();
      if (text.isEmpty) return false;
      // Never register the same reply twice.
      if (room.turns.any((t) =>
          t.accountId == memberId && t.text.trim() == text)) {
        return false;
      }
      // Only replies captured after the last broadcast count.
      if (_collectSince != null &&
          last.createdAt.isBefore(_collectSince!)) {
        return false;
      }
      final turn = DiscussionTurn(
        id: newId('turn'),
        accountId: memberId,
        round: room.currentRound,
        text: text,
        createdAt: DateTime.now(),
      );
      room = room.copyWith(turns: [...room.turns, turn]);
      return await _saveRoom();
    } catch (_) {
      return false;
    }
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
      id: newId('turn'),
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
    // Finding 19: validate BEFORE saving — a vote for a candidate
    // with no turn must not be silently dropped, and success must
    // not be claimed for a vote that was never saved.
    final noTurn = <String>[];
    for (final e in _votesDraft.entries) {
      final candidate = e.value == null ? null : _account(e.value!);
      if (candidate != null && _turnsOf(candidate.id).isEmpty) {
        noTurn.add(candidate.displayName);
      }
    }
    if (noTurn.isNotEmpty) {
      final firstMissing = _votesDraft.entries
          .firstWhere((e) =>
              e.value != null && _turnsOf(e.value!).isEmpty)
          .value!;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'برای ${noTurn.join('، ')} نوبت ثبت نشده — رای ذخیره نشد'),
            action: SnackBarAction(
              label: 'ثبت نوبت',
              onPressed: () {
                // Pre-select the candidate in the register-turn
                // section so the user can paste their reply.
                setState(() => _turnMemberId = firstMissing);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text(
                          'عضو انتخاب شد — پاسخ را پایین با «ثبت پاسخ» ثبت کنید.')),
                );
              },
            ),
          ),
        );
      }
      return;
    }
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

  /// "OPEN CONTROL ROOM →" (and the ⋯ menu's control-room item):
  /// open the member's workspace and, on return, register the
  /// reply the browser auto-saved into the member's thread (§1)
  /// as a conference turn — the same pattern as the per-member
  /// "فضای کاری" button and _startExecution. The old button was
  /// fire-and-forget (no await, no register, no refresh), so the
  /// reply never appeared in the room.
  Future<void> _openControlRoom(AgentAccount m) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => ProfileBrowserScreen(
                account: m,
                initialMessage: _pendingConferenceMessage,
              )),
    );
    if (!mounted) return;
    await _autoRegisterFromThread(m.id);
    if (mounted) setState(() {});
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
          builder: (_) => ProfileBrowserScreen(
                account: executor,
                initialMessage: text,
              )),
    );
    // SHARED C: the browser pops once with a result, so this
    // caller survives — refresh the room from storage on return
    // (the stage may have changed while the workspace was open).
    if (!mounted) return;
    // §1: the executor's reply (if any) was auto-saved into its
    // thread on return — register it as a turn.
    await _autoRegisterFromThread(executor.id);
    if (!mounted) return;
    try {
      final rooms = await api.listConferences();
      for (final r in rooms) {
        if (r.id == room.id) {
          setState(() => room = r);
          break;
        }
      }
    } catch (_) {}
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
            // §5: embedded in the messenger pane, pop has nothing
            // to pop — go Home via the callback instead.
            onPressed: () {
              if (widget.onBack != null) {
                widget.onBack!();
              } else {
                Navigator.pop(context);
              }
            },
          ),
          title: Text(room.title),
          actions: [
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              tooltip: 'گزینه‌ها',
              onSelected: (value) async {
                switch (value) {
                  case 'rename':
                    await _renameRoom();
                    break;
                  case 'control':
                    final target =
                        selected ?? (members.isEmpty ? null : members.first);
                    if (target != null) await _openControlRoom(target);
                    break;
                  case 'delete':
                    await _deleteRoom();
                    break;
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'rename',
                  child: Text('تغییر نام کنفرانس'),
                ),
                PopupMenuItem(
                  value: 'control',
                  enabled: members.isNotEmpty,
                  child: const Text('باز کردن اتاق کنترل'),
                ),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('حذف کنفرانس'),
                ),
              ],
            ),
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
              // §4 + finding 16: the old 600px breakpoint with a
              // fixed 300px panel squeezed the messages column
              // into (pane − 300)px — on a phone/tablet pane that
              // left only a thin clipped strip of text at the far
              // right edge, while the AGENTS list took the rest.
              // Below 900px the panels stack with a TabBar and
              // the messages (گفت‌وگو) tab opens FIRST, full
              // width, so the thread is visible immediately.
              // Wide (desktop) keeps the side-by-side Row, but
              // in the app's RTL direction — the old forced-LTR
              // Row put the fixed panel first on the LEFT and
              // pushed the messages column to the far RIGHT,
              // against the RTL reading order; now the agents
              // panel sits on the RIGHT (start side, like the
              // messenger sidebar) and the messages take the
              // remaining width on the LEFT.
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 900) {
                    return DefaultTabController(
                      initialIndex: 1,
                      length: 5,
                      child: Column(
                        children: [
                          const TabBar(
                            tabs: [
                              Tab(text: 'اعضا'),
                              Tab(text: 'گفت‌وگو'),
                              Tab(text: 'رای‌ها'),
                              Tab(text: 'نقش‌ها'),
                              Tab(text: 'اجرا'),
                            ],
                          ),
                          Expanded(
                            child: TabBarView(
                              children: [
                                _buildLeftPanel(members,
                                    width: double.infinity),
                                Directionality(
                                  textDirection: TextDirection.rtl,
                                  child: ListView(
                                    padding: const EdgeInsets.all(16),
                                    children: _discussionChildren(selected,
                                        includeVoting: false),
                                  ),
                                ),
                                Directionality(
                                  textDirection: TextDirection.rtl,
                                  child: ListView(
                                    padding: const EdgeInsets.all(16),
                                    children: _votesTabChildren(),
                                  ),
                                ),
                                Directionality(
                                  textDirection: TextDirection.rtl,
                                  child: ListView(
                                    padding: const EdgeInsets.all(16),
                                    children: [_rolesSection()],
                                  ),
                                ),
                                Directionality(
                                  textDirection: TextDirection.rtl,
                                  child: ListView(
                                    padding: const EdgeInsets.all(16),
                                    children: _executionChildren(
                                        includeRoles: false),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  // RTL Row (ambient direction): the agents list
                  // sits on the RIGHT, the messages panel takes
                  // the remaining width on the LEFT. Persian text
                  // inside each panel stays RTL (see
                  // _buildLeftPanel and _buildRightPanel).
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildLeftPanel(members, dividerOnLeft: true),
                      Expanded(child: _buildRightPanel(selected)),
                    ],
                  );
                },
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
          Row(
            children: [
              // Room avatar: the saved photo, else the first
              // letter of the title on gold. Tap = rename dialog,
              // where the photo is edited (EditableAvatar).
              Tooltip(
                message: 'ویرایش نام و عکس کنفرانس',
                child: GestureDetector(
                  onTap: _renameRoom,
                  child: CouncilAvatar(
                    avatarPath: room.avatarPath,
                    name: room.title,
                    radius: 22,
                    brandColor: 0xFFD4AF37,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(room.title,
                    style: const TextStyle(
                        fontSize: 24, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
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

  Widget _buildLeftPanel(List<AgentAccount> members,
      {double width = 300, bool dividerOnLeft = false}) {
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: _surface.withOpacity(0.5),
        // §4: in the wide RTL Row the panel sits on the RIGHT,
        // so its divider faces the messages on its LEFT; in the
        // narrow full-width tab the divider stays on the right.
        border: dividerOnLeft
            ? Border(left: BorderSide(color: _gold.withOpacity(0.25)))
            : Border(right: BorderSide(color: _gold.withOpacity(0.25))),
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
            ServiceAvatar.forAccount(m, radius: 20),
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
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              tooltip: 'حذف از کنفرانس',
              onPressed: () => _removeMember(m),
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
        children: _rightPanelChildren(selected),
      ),
    );
  }

  /// All right-panel sections in order (finding 16): the narrow
  /// TabBar layout reuses the same two halves.
  List<Widget> _rightPanelChildren(AgentAccount? selected) {
    return [
      ..._discussionChildren(selected),
      ..._executionChildren(),
    ];
  }

  /// Selected agent + thread + voting half of the right panel.
  /// In the narrow layout the votes live in their own "رای‌ها"
  /// tab instead ([includeVoting] false) — the wide layout keeps
  /// everything side-by-side (default true).
  List<Widget> _discussionChildren(AgentAccount? selected,
      {bool includeVoting = true}) {
    return [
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
      _repliesCard(),
      const SizedBox(height: 16),
      _registerTurnSection(),
      if (includeVoting) ...[
        const SizedBox(height: 16),
        _votingSection(),
      ],
    ];
  }

  /// Roles + conclusion + execution half of the right panel.
  /// In the narrow layout the roles live in their own "نقش‌ها"
  /// tab instead ([includeRoles] false) — the wide layout keeps
  /// everything side-by-side (default true).
  List<Widget> _executionChildren({bool includeRoles = true}) {
    return [
      if (includeRoles) ...[
        const SizedBox(height: 16),
        _rolesSection(),
      ],
      const SizedBox(height: 16),
      _conclusionSection(),
      const SizedBox(height: 16),
      _executionSection(),
      const SizedBox(height: 16),
      const Text(
        'توضیح: هر عضو پیام را در فضای کاری خودش (مرورگر داخلی با پروفایل جداگانه خودش) تحلیل می‌کند و نتیجه‌اش اینجا جمع می‌شود؛ سرویس‌ها API مستقیمی برای گفت‌وگوی ایجنت‌ها با هم ندارند. وقتی وارد فضای کاری عضوی می‌شوید یا از آن برمی‌گردید، پاسخش به‌صورت خودکار ذخیره می‌شود؛ «ثبت پاسخ عضو» پایین فقط برای وقتی است که بخواهید دستی بچسبانید. در کنفرانس، پیام شما (با روشن بودن «ارسال خودکار به اعضا» در تنظیمات) به‌صورت خودکار در سایت هر عضو ارسال می‌شود؛ هیچ پاسخی به‌صورت خودکار ساخته نمی‌شود.',
        style: TextStyle(color: Colors.grey),
      ),
    ];
  }

  /// The narrow "رای‌ها" tab: the existing voting section plus
  /// the existing votes tally card — re-parented, not rebuilt.
  List<Widget> _votesTabChildren() {
    return [
      _votingSection(),
      if (room.votes.isNotEmpty) ...[
        const SizedBox(height: 16),
        _votesSummaryCard(),
      ],
    ];
  }

  Widget _selectedAgentCard(AgentAccount m) {
    final roles = _rolesOf(m.id);
    final turns = _turnsOf(m.id).length;
    final votes = _votesFor(m.id);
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
              ServiceAvatar.forAccount(m, radius: 32),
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
              onPressed: () => _openControlRoom(m),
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
              'هنوز پاسخی ثبت نشده است. وقتی وارد فضای کاری عضوی می‌شوید یا از آن برمی‌گردید، پاسخش به‌صورت خودکار ثبت می‌شود؛ اگر نشد، با «ثبت پاسخ عضو» پایین دستی بچسبانید.',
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

  /// D13 "send to all": a member counts as replied once it has a
  /// turn created after the last broadcast message was sent.
  bool _hasRepliedSince(AgentAccount m) {
    final since = _collectSince;
    if (since == null) return false;
    return room.turns
        .any((t) => t.accountId == m.id && t.createdAt.isAfter(since));
  }

  /// D13 checklist: which members have answered the last broadcast
  /// message, with a one-tap workspace button for each member still
  /// waiting. The workspace opens WITH the message pre-filled; the
  /// user still taps the site's own Send button, and on return the
  /// reply they copied is pre-filled into the register-turn field
  /// below. No auto-send, no auto-read.
  Widget _repliesCard() {
    final members = _members();
    final pending = _pendingConferenceMessage;
    if (pending == null || pending.isEmpty || members.isEmpty) {
      return const SizedBox.shrink();
    }
    final repliedCount = members.where(_hasRepliedSince).length;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _gold.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('پاسخ اعضا',
                  style:
                      TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const Spacer(),
              Text('$repliedCount از ${members.length}',
                  style: const TextStyle(color: _gold)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'پیام: $pending',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.grey),
          ),
          const SizedBox(height: 8),
          for (final m in members)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    _hasRepliedSince(m)
                        ? Icons.check_circle
                        : Icons.hourglass_empty,
                    color:
                        _hasRepliedSince(m) ? Colors.green : Colors.grey,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      m.displayName,
                      style: TextStyle(
                        color: _hasRepliedSince(m) ? Colors.green : null,
                      ),
                    ),
                  ),
                  if (!_hasRepliedSince(m))
                    OutlinedButton(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ProfileBrowserScreen(
                              account: m,
                              initialMessage: pending,
                            ),
                          ),
                        );
                        if (!mounted) return;
                        // §1: the browser already auto-saved the
                        // member's reply into its thread on return
                        // — register it as a turn so it appears in
                        // the room. When that worked, the clipboard
                        // fallback below is skipped (the reply is
                        // already in); otherwise the user still
                        // pastes it by hand.
                        if (await _autoRegisterFromThread(m.id)) {
                          if (mounted) setState(() {});
                          return;
                        }
                        // The user copied the member's reply from
                        // its workspace: pre-fill it for one-tap
                        // registering below.
                        final clip = await Clipboard.getData(
                            Clipboard.kTextPlain);
                        final pasted = clip?.text?.trim() ?? '';
                        _turnMemberId = m.id;
                        if (pasted.isNotEmpty) {
                          // Finding 18: never overwrite text the
                          // user already typed — ask first.
                          final current =
                              _turnTextController.text.trim();
                          if (current.isEmpty) {
                            _turnTextController.text = pasted;
                          } else if (current != pasted) {
                            final replace = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => Directionality(
                                textDirection: TextDirection.rtl,
                                child: AlertDialog(
                                  title: const Text(
                                      'متن تایپ‌شده جایگزین شود؟'),
                                  content: const Text(
                                      'در کادر ثبت پاسخ متنی نوشته‌اید. متن کپی‌شده از فضای کاری جایگزین آن شود؟'),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx, false),
                                      child: const Text(
                                          'نگه داشتن متن من'),
                                    ),
                                    ElevatedButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx, true),
                                      child:
                                          const Text('جایگزین کردن'),
                                    ),
                                  ],
                                ),
                              ),
                            );
                            if (replace == true) {
                              _turnTextController.text = pasted;
                            }
                          }
                        }
                        setState(() {});
                      },
                      child: const Text('فضای کاری'),
                    )
                  else
                    const Text('✓ پاسخ داد',
                        style: TextStyle(color: Colors.green)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _composerSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // §2: progress while the sequential auto-send runs.
        if (_autoSendProgress != null)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _gold.withOpacity(0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _gold.withOpacity(0.4)),
            ),
            child: Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(_autoSendProgress!)),
              ],
            ),
          ),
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
          'پاسخ عضو معمولاً وقتی وارد فضای کاری‌اش می‌شوید یا از آن برمی‌گردید به‌صورت خودکار ثبت می‌شود؛ اگر نشد، متن را اینجا بچسبانید.',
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
    final allRolesSet = room.executorId != null &&
        room.supervisorId != null &&
        room.chiefId != null;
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
        // Finding 20: the ONLY way into voting — an explicit tap,
        // never an automatic jump when the third role is picked.
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: room.stage == 'discussion' && allRolesSet
              ? _startVoting
              : null,
          child: const Text('رفتن به رای‌گیری'),
        ),
        if (room.stage == 'discussion' && !allRolesSet)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'برای رای‌گیری، هر سه نقش (مجری، ناظر، ریس) را انتخاب کنید.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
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
