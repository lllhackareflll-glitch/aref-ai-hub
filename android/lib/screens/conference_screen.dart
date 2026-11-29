import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/api_client.dart';
import 'profile_browser_screen.dart';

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
    rooms = await api.listConferences();
    accounts = await api.listAccounts();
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
    // Reload accounts fresh: a stale list would wrongly block creation
    // right after the user added an account.
    try {
      accounts = await api.listAccounts();
    } catch (_) {}
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اول از دکمه + یک حساب اضافه کنید.')),
      );
      return;
    }
    final titleController = TextEditingController();
    final briefController = TextEditingController();
    final selected = <String>{};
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
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text('اعضا (حداقل ۲ حساب):'),
                  ),
                  for (final a in accounts)
                    CheckboxListTile(
                      title: Text(a.displayName),
                      subtitle: Text(a.providerSlug),
                      value: selected.contains(a.id),
                      onChanged: (v) => setDialogState(() {
                        if (v == true) {
                          selected.add(a.id);
                        } else {
                          selected.remove(a.id);
                        }
                      }),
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
                child: const Text('ساختن'),
              ),
            ],
          ),
        ),
      ),
    );
    if (created != true) return;
    if (titleController.text.trim().isEmpty ||
        briefController.text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('موضوع و پیام را وارد کنید.')),
        );
      }
      return;
    }
    if (selected.length < 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('حداقل ۲ حساب انتخاب کنید.')),
        );
      }
      return;
    }
    final room = ConferenceRoom(
      id: 'conf-${DateTime.now().millisecondsSinceEpoch}',
      title: titleController.text.trim(),
      brief: briefController.text.trim(),
      memberIds: selected.toList(),
    );
    try {
      await api.saveConference(room);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ساخت کنفرانس ناموفق بود: $e')),
        );
      }
      return;
    }
    await _load();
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
            ? const Center(
                child: Text('هنوز کنفرانسی ساخته نشده است.'),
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
  final api = ApiClient();
  late ConferenceRoom room;
  final _conclusionControllers = <String, TextEditingController>{};

  @override
  void initState() {
    super.initState();
    room = widget.room;
    for (final id in room.memberIds) {
      _conclusionControllers[id] = TextEditingController(
        text: room.conclusions[id] ?? '',
      );
    }
  }

  @override
  void dispose() {
    for (final c in _conclusionControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  AgentAccount? _account(String id) {
    for (final a in widget.accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  int get _concludedCount =>
      room.conclusions.values.where((c) => c.trim().isNotEmpty).length;

  Future<void> _saveConclusions() async {
    final conclusions = <String, String>{};
    for (final e in _conclusionControllers.entries) {
      final text = e.value.text.trim();
      if (text.isNotEmpty) conclusions[e.key] = text;
    }
    try {
      room = room.copyWith(conclusions: conclusions);
      await api.saveConference(room);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره نشد: $e')),
        );
      }
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نتیجه‌ها ذخیره شد.')),
      );
      setState(() {});
    }
  }

  Future<void> _saveRoles() async {
    final stage = room.executorId != null ? 'running' : 'voting';
    try {
      room = room.copyWith(stage: stage, status: stage == 'running' ? 'decided' : room.status);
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
      if (room.executorId != null &&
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
    final executor =
        room.executorId == null ? null : _account(room.executorId!);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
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
            IconButton(
              icon: const Icon(Icons.save),
              tooltip: 'ذخیره نتیجه‌ها',
              onPressed: _saveConclusions,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // The brief, as the first chat message.
            _ChatBubble(
              sender: 'شما',
              text: room.brief,
              isUser: true,
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              icon: const Icon(Icons.copy),
              label: const Text('کپی پیام برای همه اعضا'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: room.brief));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('پیام کپی شد.')),
                );
              },
            ),
            const SizedBox(height: 8),
            // Discussion: each member's conclusion as its own message.
            if (room.conclusions.isNotEmpty) ...[
              const Text('گفت‌وگو — نتیجه هر عضو:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              for (final e in room.conclusions.entries)
                if (_account(e.key) != null)
                  _ChatBubble(
                    sender: _account(e.key)!.displayName,
                    text: e.value,
                    isUser: false,
                  ),
              const SizedBox(height: 8),
            ],
            const Text(
                'روی هر عضو بزنید تا در مرورگر داخلی با پروفایل جداگانه خودش باز شود و پیام را آنجا بدهید؛ نتیجه‌اش را اینجا بنویسید:',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final id in room.memberIds)
              if (_account(id) != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_account(id)!.displayName),
                          subtitle: Text(_account(id)!.providerSlug),
                          trailing: const Icon(Icons.open_in_browser),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => ProfileBrowserScreen(
                                    account: _account(id)!)),
                          ),
                        ),
                        TextField(
                          controller: _conclusionControllers[id],
                          decoration: const InputDecoration(
                            labelText: 'نتیجه تحلیل این عضو',
                            hintText: 'خلاصه نتیجه را اینجا بنویسید…',
                          ),
                          maxLines: 3,
                        ),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: _saveConclusions,
              child: const Text('ذخیره نتیجه‌ها'),
            ),
            const SizedBox(height: 16),
            // Voting: roles after the discussion.
            const Text('رای‌گیری نقش‌ها:',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            _memberDropdown('مجری — کار را عملی می‌کند',
                room.executorId, 'executor'),
            const SizedBox(height: 8),
            _memberDropdown(
                'ناظر — بر اجرا نظارت می‌کند', room.supervisorId, 'supervisor'),
            const SizedBox(height: 8),
            _memberDropdown(
                'ریس — حرف آخر را می‌زند', room.chiefId, 'chief'),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: _saveRoles,
              child: const Text('ثبت رای‌ها'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: executor == null
                  ? null
                  : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                ProfileBrowserScreen(account: executor)),
                      ),
              child: Text(executor == null
                  ? 'اول مجری را انتخاب کنید'
                  : 'شروع اجرا با مجری (${executor.displayName})'),
            ),
            const SizedBox(height: 8),
            Text(
              'وضعیت: $_concludedCount از ${room.memberIds.length} عضو نتیجه داده‌اند.',
              style: const TextStyle(color: Colors.grey),
            ),
            const Text(
              'توضیح: هر عضو پیام را در فضای کاری خودش (مرورگر داخلی با پروفایل جداگانه خودش) تحلیل می‌کند و نتیجه‌اش اینجا جمع می‌شود؛ سرویس‌ها API مستقیمی برای گفت‌وگوی ایجنت‌ها با هم ندارند.',
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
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
