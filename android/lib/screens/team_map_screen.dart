import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/account.dart';
import '../models/conference.dart';
import '../services/api_client.dart';
import '../services/department_service.dart';
import '../services/provider_urls.dart';
import 'agent_chat_screen.dart';
import 'conference_screen.dart';
import 'purple_style.dart';

/// Team map (MausBot-style): one hierarchical map of departments,
/// their agents, and the conference groups — all from real local
/// data (DepartmentStore + accounts + conferences). There is no
/// team server: this map shows only what exists on this device.
class TeamMapScreen extends StatefulWidget {
  const TeamMapScreen({super.key});

  @override
  State<TeamMapScreen> createState() => _TeamMapScreenState();
}

class _TeamMapScreenState extends State<TeamMapScreen> {
  final _api = ApiClient();
  final _departments = DepartmentStore();

  List<Department> _departmentsList = [];
  List<AgentAccount> _accounts = [];
  List<ConferenceRoom> _conferences = [];
  bool _loading = true;

  static const _deptColors = [
    0xFF8B5CF6,
    0xFF34D399,
    0xFF60A5FA,
    0xFFF59E0B,
    0xFF14B8A6,
    0xFFF472B6,
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<Department> departments = [];
    List<AgentAccount> accounts = [];
    List<ConferenceRoom> conferences = [];
    try {
      // Parallel (L18): 3 sequential awaits used to stack up,
      // and a hang left the spinner on (only the final setState
      // cleared _loading). Each branch keeps its own try/catch.
      await Future.wait([
        () async {
          try {
            departments = await _departments.list();
          } catch (_) {}
        }(),
        () async {
          try {
            accounts = await _api.listAccounts();
          } catch (_) {}
        }(),
        () async {
          try {
            conferences = await _api.listConferences();
          } catch (_) {}
        }(),
      ]);
    } finally {
      if (mounted) {
        setState(() {
          _departmentsList = departments;
          // Hidden agents stay hidden: they do not show in any roster.
          _accounts = accounts.where((a) => !a.hidden).toList();
          _conferences = conferences;
          _loading = false;
        });
      }
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  static String _statusLabel(AgentAccount a) {
    switch (a.status) {
      case 'connected':
        return 'فعال';
      case 'expired':
        return 'آفلاین';
      case 'paused':
        return 'مشغول';
      default:
        return 'بیکار';
    }
  }

  static String _stageLabel(ConferenceRoom r) {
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

  List<AgentAccount> _agentsOf(String departmentId) =>
      _accounts.where((a) => a.departmentId == departmentId).toList();

  List<AgentAccount> get _ungrouped => _accounts
      .where((a) =>
          a.departmentId == null ||
          !_departmentsList.any((d) => d.id == a.departmentId))
      .toList();

  Future<void> _addDepartment() async {
    final nameController = TextEditingController();
    var color = _deptColors.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('افزودن دپارتمان'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'نام دپارتمان',
                  ),
                  onSubmitted: (_) => Navigator.pop(context, true),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final c in _deptColors)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: GestureDetector(
                          onTap: () =>
                              setDialogState(() => color = c),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                              border: color == c
                                  ? Border.all(
                                      color: Colors.white, width: 2)
                                  : null,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('ساختن'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) {
      _snack('نام دپارتمان را وارد کنید.');
      return;
    }
    await _departments.create(name, color: color);
    await _load();
    _snack('دپارتمان «$name» ساخته شد.');
  }

  Future<void> _renameDepartment(Department d) async {
    final controller = TextEditingController(text: d.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تغییر نام دپارتمان'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'نام دپارتمان'),
            onSubmitted: (_) => Navigator.pop(context, true),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final name = controller.text.trim();
    if (name.isEmpty) return;
    await _departments.rename(d.id, name);
    await _load();
  }

  Future<void> _setVpnForDepartment(Department d) async {
    final members = _agentsOf(d.id);
    if (members.isEmpty) {
      _snack('این دپارتمان ایجنتی ندارد.');
      return;
    }
    var value = members.every((a) => a.requireVpn);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('قفل فیلترشکن برای همه'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'برای ${members.length} ایجنت دپارتمان «${d.name}»:',
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('فقط با فیلترشکن باز شود'),
                  subtitle: const Text(
                    'وقتی روشن است، مرورگر این ایجنت‌ها بدون فیلترشکن فعال باز نمی‌شود.',
                  ),
                  value: value,
                  onChanged: (v) => setDialogState(() => value = v),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('اعمال'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    for (final a in members) {
      await _api.updateAccount(a.copyWith(requireVpn: value));
    }
    await _load();
    _snack(value
        ? 'قفل فیلترشکن برای همه ایجنت‌های دپارتمان روشن شد.'
        : 'قفل فیلترشکن برای همه ایجنت‌های دپارتمان خاموش شد.');
  }

  Future<void> _markAllRead(Department d) async {
    final members =
        _agentsOf(d.id).where((a) => a.unread).toList();
    if (members.isEmpty) {
      _snack('مورد خوانده‌نشده‌ای در این دپارتمان نیست.');
      return;
    }
    for (final a in members) {
      await _api.updateAccount(a.copyWith(unread: false));
    }
    await _load();
    _snack('همه ایجنت‌های دپارتمان خوانده‌شده علامت خوردند.');
  }

  Future<void> _exportDepartment(Department d) async {
    final members = _agentsOf(d.id);
    final data = {
      'turkbot_department': 1,
      'department': d.toJson(),
      'accounts': members.map((a) => a.toJson()).toList(),
    };
    final bytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(data),
    );
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'صادر کردن دپارتمان',
      fileName: 'department-${d.id}.json',
      bytes: bytes,
    );
    if (path != null) {
      _snack('دپارتمان صادر شد.');
    }
  }

  Future<void> _deleteDepartment(Department d) async {
    final members = _agentsOf(d.id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('حذف دپارتمان «${d.name}»؟'),
          content: Text(
            members.isEmpty
                ? 'دپارتمان حذف می‌شود.'
                : 'دپارتمان حذف می‌شود؛ ${members.length} ایجنت آن حذف نمی‌شوند و به «بدون دپارتمان» می‌روند.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _departments.delete(d.id);
    for (final a in members) {
      await _api.updateAccount(a.copyWith(clearDepartment: true));
    }
    await _load();
    _snack('دپارتمان حذف شد.');
  }

  Future<void> _onDepartmentMenu(String value, Department d) async {
    switch (value) {
      case 'rename':
        await _renameDepartment(d);
        break;
      case 'vpn':
        await _setVpnForDepartment(d);
        break;
      case 'read':
        await _markAllRead(d);
        break;
      case 'export':
        await _exportDepartment(d);
        break;
      case 'delete':
        await _deleteDepartment(d);
        break;
    }
  }

  Widget _agentRow(AgentAccount a) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: PurpleStyle.glass(radius: 14),
      child: ListTile(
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
        title: Row(
          children: [
            Expanded(
              child: Text(
                a.displayName,
                style: const TextStyle(
                  color: PurpleStyle.titleText,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (a.unread)
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: PurpleStyle.warnAmber,
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ),
        subtitle: Text(
          '${providerLabels[a.providerSlug] ?? a.providerSlug} • ${_statusLabel(a)}',
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
        trailing: const Icon(
          Icons.chevron_left,
          color: PurpleStyle.labelText,
        ),
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AgentChatScreen(
                account: a,
                onAccountChanged: _load,
              ),
            ),
          );
          await _load();
        },
      ),
    );
  }

  Widget _departmentCard(Department d) {
    final members = _agentsOf(d.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          decoration: PurpleStyle.glass(),
          child: ListTile(
            leading: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: Color(d.color),
                shape: BoxShape.circle,
              ),
            ),
            title: Text(
              d.name,
              style: const TextStyle(
                color: PurpleStyle.titleText,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            subtitle: Text(
              '${members.length} ایجنت',
              style: const TextStyle(color: PurpleStyle.labelText),
            ),
            trailing: PopupMenuButton<String>(
              icon: const Icon(
                Icons.more_vert,
                color: PurpleStyle.labelText,
              ),
              tooltip: 'بیشتر',
              onSelected: (value) => _onDepartmentMenu(value, d),
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'rename',
                  child: Text('تغییر نام'),
                ),
                PopupMenuItem(
                  value: 'vpn',
                  child: Text('قفل فیلترشکن برای همه'),
                ),
                PopupMenuItem(
                  value: 'read',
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
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Column(
            children: [
              if (members.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      'این دپارتمان هنوز ایجنتی ندارد.',
                      style: TextStyle(color: PurpleStyle.labelText),
                    ),
                  ),
                )
              else
                for (final a in members) _agentRow(a),
            ],
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _groupHeader(String title, int count) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                color: PurpleStyle.titleText,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Text(
            '$count',
            style: const TextStyle(color: PurpleStyle.labelText),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: PurpleStyle.bgTop,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('نقشه تیم'),
          actions: [
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'افزودن دپارتمان',
              onPressed: _addDepartment,
            ),
          ],
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    const Text(
                      'همه دپارتمان‌ها، ایجنت‌ها و گروه‌های روی این دستگاه — بدون سرور تیمی.',
                      style: TextStyle(
                        color: PurpleStyle.labelText,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_departmentsList.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 32, horizontal: 20),
                        decoration: PurpleStyle.glass(),
                        child: const Center(
                          child: Text(
                            'هنوز دپارتمانی ساخته نشده است.',
                            style:
                                TextStyle(color: PurpleStyle.labelText),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else
                      for (final d in _departmentsList)
                        _departmentCard(d),
                    _groupHeader('بدون دپارتمان', _ungrouped.length),
                    if (_ungrouped.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: Text(
                          'ایجنت بدون دپارتمانی نیست.',
                          style: TextStyle(color: PurpleStyle.labelText),
                        ),
                      )
                    else
                      for (final a in _ungrouped) _agentRow(a),
                    const SizedBox(height: 8),
                    _groupHeader('گروه‌ها', _conferences.length),
                    if (_conferences.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: Text(
                          'هنوز گروهی (کنفرانسی) ساخته نشده است.',
                          style: TextStyle(color: PurpleStyle.labelText),
                        ),
                      )
                    else
                      for (final r in _conferences)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: PurpleStyle.glass(radius: 14),
                          child: ListTile(
                            leading: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: PurpleStyle.accent
                                    .withOpacity(0.25),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.groups_outlined,
                                color: PurpleStyle.lavender,
                              ),
                            ),
                            title: Text(
                              r.title,
                              style: const TextStyle(
                                color: PurpleStyle.titleText,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: Text(
                              '${_stageLabel(r)} • ${r.memberIds.length} عضو',
                              style: const TextStyle(
                                  color: PurpleStyle.labelText),
                            ),
                            trailing: const Icon(
                              Icons.chevron_left,
                              color: PurpleStyle.labelText,
                            ),
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ConferenceDetailScreen(
                                    room: r,
                                    accounts: _accounts,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    if (_accounts.isEmpty) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 24, horizontal: 20),
                        decoration: PurpleStyle.glass(),
                        child: const Text(
                          'هنوز ایجنتی اضافه نشده است.\nاز منوی + در ستون کناری یک ایجنت اضافه کنید.',
                          style: TextStyle(color: PurpleStyle.labelText),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                    PurpleStyle.developerCredit(),
                  ],
                ),
        ),
      ),
    );
  }
}
