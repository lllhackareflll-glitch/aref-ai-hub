import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/department_service.dart';
import 'purple_style.dart';

/// Departments settings screen (MausBot-style): the user can see,
/// create, rename, recolour and delete departments — as many as they
/// want, no limit. Tapping a department shows the agents inside it
/// (each can be removed from the department). Deleting a department
/// NEVER deletes its agents — they simply become ungrouped.
///
/// On first open, when no department exists yet, 8 useful default
/// departments are created once (tracked by a secure-storage flag,
/// so deleting all of them later does NOT re-seed them).
class DepartmentsScreen extends StatefulWidget {
  const DepartmentsScreen({super.key});

  @override
  State<DepartmentsScreen> createState() => _DepartmentsScreenState();
}

class _DepartmentsScreenState extends State<DepartmentsScreen> {
  final _departments = DepartmentStore();
  final _api = ApiClient();
  static const _storage = FlutterSecureStorage();
  static const _seededKey = 'turkbot_departments_seeded';

  List<Department> _departmentsList = [];
  List<AgentAccount> _accounts = [];
  bool _loading = true;
  String? _expandedId;

  static const _defaultDepartments = <(String, int)>[
    ('عمومی', 0xFF8B5CF6),
    ('کار', 0xFF0EA5E9),
    ('شخصی', 0xFF059669),
    ('محتوا', 0xFFF97316),
    ('مشتریان', 0xFF14B8A6),
    ('پشتیبانی', 0xFFEC4899),
    ('مالی', 0xFFF59E0B),
    ('توسعه', 0xFF6366F1),
  ];

  static const _colorChoices = <int>[
    0xFF8B5CF6,
    0xFF0EA5E9,
    0xFF059669,
    0xFFF97316,
    0xFF14B8A6,
    0xFFEC4899,
    0xFFF59E0B,
    0xFF6366F1,
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _departments.list(),
        _api.listAccounts(),
      ]);
      var departments = results[0] as List<Department>;
      final accounts = results[1] as List<AgentAccount>;
      // Seed the 8 defaults once, only when nothing exists yet.
      // One bulk write (L19, E22): the old 8 sequential creates
      // cost 16 storage round-trips on first open.
      if (departments.isEmpty) {
        final seeded = await _storage.read(key: _seededKey);
        if (seeded != '1') {
          departments = await _departments.createMany(
            _defaultDepartments
                .map((d) => (d.$1, d.$2))
                .toList(),
          );
          await _storage.write(key: _seededKey, value: '1');
        }
      }
      if (!mounted) return;
      setState(() {
        _departmentsList = departments;
        _accounts = accounts;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('بارگذاری دپارتمان‌ها انجام نشد.')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<AgentAccount> _agentsOf(Department dep) =>
      _accounts.where((a) => a.departmentId == dep.id).toList();

  Future<void> _addDepartment() async {
    final nameController = TextEditingController();
    var color = _colorChoices.first;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('دپارتمان جدید'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'نام دپارتمان',
                    hintText: 'مثلاً بازاریابی',
                  ),
                ),
                const SizedBox(height: 16),
                const Align(
                  alignment: Alignment.centerRight,
                  child: Text('رنگ دپارتمان'),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  children: _colorChoices
                      .map((c) => GestureDetector(
                            onTap: () =>
                                setDialogState(() => color = c),
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Color(c),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: color == c
                                      ? Colors.white
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                            ),
                          ))
                      .toList(),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('لغو'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('ساختن'),
              ),
            ],
          ),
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
    try {
      await _departments.create(name, color: color);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('دپارتمان «$name» ساخته شد.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ساختن دپارتمان انجام نشد.')),
        );
      }
    }
  }

  Future<void> _renameDepartment(Department dep) async {
    final nameController = TextEditingController(text: dep.name);
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تغییر نام دپارتمان'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'نام دپارتمان'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('ذخیره'),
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
    try {
      await _departments.rename(dep.id, name);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تغییر نام انجام نشد.')),
        );
      }
    }
  }

  Future<void> _changeColor(Department dep) async {
    var color = dep.color;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text('رنگ دپارتمان «${dep.name}»'),
            content: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _colorChoices
                  .map((c) => GestureDetector(
                        onTap: () => setDialogState(() => color = c),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: color == c
                                  ? Colors.white
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                      ))
                  .toList(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('لغو'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('ذخیره'),
              ),
            ],
          ),
        ),
      ),
    );
    if (result != true) return;
    try {
      await _departments.setColor(dep.id, color);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تغییر رنگ انجام نشد.')),
        );
      }
    }
  }

  Future<void> _deleteDepartment(Department dep) async {
    final members = _agentsOf(dep);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('حذف دپارتمان «${dep.name}»؟'),
          content: Text(
            members.isEmpty
                ? 'این دپارتمان حذف می‌شود.'
                : 'این دپارتمان حذف می‌شود؛ ${members.length} ایجنت آن بدون دپارتمان می‌شوند و حذف نمی‌شوند.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;
    try {
      // Ungroup its agents first, then delete the department.
      for (final a in members) {
        await _api.updateAccount(a.copyWith(clearDepartment: true));
      }
      await _departments.delete(dep.id);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('دپارتمان «${dep.name}» حذف شد.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('حذف دپارتمان انجام نشد.')),
        );
      }
    }
  }

  Future<void> _removeAgentFromDepartment(AgentAccount account) async {
    try {
      await _api.updateAccount(account.copyWith(clearDepartment: true));
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  '«${account.displayName}» از دپارتمان برداشته شد.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('این کار انجام نشد.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('دپارتمان‌ها'),
          // Explicit back button (top of the page).
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _departmentsList.isEmpty
                  ? _emptyState()
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      itemCount: _departmentsList.length,
                      itemBuilder: (ctx, i) =>
                          _departmentCard(_departmentsList[i]),
                    ),
        ),
        // Add button — bottom of the page (never in the middle).
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: PurpleStyle.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.add),
                label: const Text('افزودن دپارتمان'),
                onPressed: _addDepartment,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.folder_outlined,
                size: 56, color: PurpleStyle.faintText),
            SizedBox(height: 12),
            Text(
              'هنوز دپارتمانی ساخته نشده است.',
              style: TextStyle(
                  color: PurpleStyle.titleText,
                  fontSize: 16,
                  fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
              'با دکمه پایین صفحه، هر چند دپارتمان که لازم دارید بسازید.',
              textAlign: TextAlign.center,
              style: TextStyle(color: PurpleStyle.labelText),
            ),
          ],
        ),
      ),
    );
  }

  Widget _departmentCard(Department dep) {
    final members = _agentsOf(dep);
    final expanded = _expandedId == dep.id;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: PurpleStyle.glass(radius: 16),
      child: Column(
        children: [
          ListTile(
            leading: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: Color(dep.color),
                shape: BoxShape.circle,
              ),
            ),
            title: Text(
              dep.name,
              style: const TextStyle(
                  color: PurpleStyle.titleText, fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              members.isEmpty
                  ? 'بدون ایجنت'
                  : '${members.length} ایجنت',
              style: const TextStyle(color: PurpleStyle.labelText),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert,
                      color: PurpleStyle.labelText),
                  onSelected: (value) {
                    switch (value) {
                      case 'rename':
                        _renameDepartment(dep);
                        break;
                      case 'color':
                        _changeColor(dep);
                        break;
                      case 'delete':
                        _deleteDepartment(dep);
                        break;
                    }
                  },
                  itemBuilder: (ctx) => const [
                    PopupMenuItem(
                        value: 'rename', child: Text('تغییر نام')),
                    PopupMenuItem(
                        value: 'color', child: Text('تغییر رنگ')),
                    PopupMenuItem(
                        value: 'delete', child: Text('حذف دپارتمان')),
                  ],
                ),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  color: PurpleStyle.labelText,
                ),
              ],
            ),
            onTap: () => setState(
                () => _expandedId = expanded ? null : dep.id),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                children: [
                  const Divider(color: PurpleStyle.cardBorder),
                  if (members.isEmpty)
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'ایجنت‌های این دپارتمان را از تنظیمات هر ایجنت انتخاب کنید.',
                          style:
                              TextStyle(color: PurpleStyle.faintText),
                        ),
                      ),
                    )
                  else
                    ...members.map((a) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            a.displayName,
                            style: const TextStyle(
                                color: PurpleStyle.titleText),
                          ),
                          trailing: TextButton(
                            onPressed: () =>
                                _removeAgentFromDepartment(a),
                            child: const Text('برداشتن از دپارتمان'),
                          ),
                        )),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
