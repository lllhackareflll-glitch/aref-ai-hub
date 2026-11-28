import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/account.dart';
import '../models/conference.dart';
import '../services/api_client.dart';
import 'workspace_screen.dart';

/// Conference rooms: several connected AI accounts analyse ONE brief
/// from the user. Each member's conclusion is collected in the room,
/// and one member is picked as the executor that actually runs the work.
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

  Future<void> _createRoom() async {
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
    await api.saveConference(room);
    await _load();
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
                          '${r.memberIds.length} عضو • ${r.status == 'decided' ? 'مجری انتخاب شد' : r.status == 'done' ? 'انجام شد' : 'در حال تحلیل'}'),
                      trailing: const Icon(Icons.chevron_left),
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

  Future<void> _save() async {
    final conclusions = <String, String>{};
    for (final e in _conclusionControllers.entries) {
      final text = e.value.text.trim();
      if (text.isNotEmpty) conclusions[e.key] = text;
    }
    room = room.copyWith(conclusions: conclusions);
    await api.saveConference(room);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ذخیره شد.')),
      );
      setState(() {});
    }
  }

  Future<void> _pickExecutor(String id) async {
    room = room.copyWith(executorId: id, status: 'decided');
    await api.saveConference(room);
    setState(() {});
  }

  void _openExecutor() {
    final executor = room.executorId == null
        ? null
        : _account(room.executorId!);
    if (executor == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WorkspaceScreen(account: executor)),
    );
  }

  void _openMember(String id) {
    final account = _account(id);
    if (account == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WorkspaceScreen(account: account)),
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
              icon: const Icon(Icons.save),
              tooltip: 'ذخیره نتیجه‌ها',
              onPressed: _save,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('پیام شما (برای همه اعضا):',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text(room.brief),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('کپی پیام'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: room.brief));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('پیام کپی شد.')),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text('اعضا — روی هر عضو بزنید تا فضای کاری‌اش باز شود و پیام را آنجا بدهید. نتیجه هر کدام را اینجا بنویسید:',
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
                          trailing: Radio<String>(
                            value: id,
                            groupValue: room.executorId,
                            onChanged: (v) {
                              if (v != null) _pickExecutor(v);
                            },
                          ),
                          onTap: () => _openMember(id),
                        ),
                        TextField(
                          controller: _conclusionControllers[id],
                          decoration: const InputDecoration(
                            labelText: 'نتیجه تحلیل این عضو',
                            hintText: 'خلاصه نتیجه را اینجا بنویسید…',
                          ),
                          maxLines: 3,
                        ),
                        if (room.executorId == id)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text('مجری انتخاب‌شده ✓',
                                style: TextStyle(
                                    color: Color(0xFFD4AF37),
                                    fontWeight: FontWeight.bold)),
                          ),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _save,
              child: const Text('ذخیره نتیجه‌ها'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: executor == null ? null : _openExecutor,
              child: Text(executor == null
                  ? 'اول یک مجری انتخاب کنید'
                  : 'باز کردن فضای کاری مجری (${executor.displayName})'),
            ),
            const SizedBox(height: 8),
            const Text(
              'توضیح: هر سرویس API عمومی برای گفت‌وگوی مستقیم ایجنت‌ها ندارد؛ پس هر عضو پیام را در فضای کاری خودش تحلیل می‌کند، نتیجه‌اش اینجا جمع می‌شود و مجری کار را اجرا می‌کند.',
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}
