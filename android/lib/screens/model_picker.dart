import 'package:flutter/material.dart';
import '../widgets/loading_page.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/provider_urls.dart';
import '../services/thread_service.dart';
import '../services/vault_service.dart';
import 'settings_screen.dart';

/// Internal sheet results: model names and 'Auto' are returned to
/// the caller; these two sentinels mean "navigate instead".
const _navAi = '__nav_ai__';
const _navVault = '__nav_vault__';

/// Model picker (MausBot-style): a modal bottom sheet, RTL.
///
/// Scope tabs sit at the TOP («فقط همین گفت‌وگو» /
/// «پیش‌فرض ایجنت»), then a «پیشنهادی» section (Auto first, then
/// the first model of each provider the user has a connected
/// account for), then the full provider list. Footer rows at the
/// BOTTOM link to the providers list and to adding an API key.
///
/// The choice is APPLIED here: scope 'thread' writes the
/// per-thread override (ThreadStore), scope 'agent' writes the
/// agent's default model (ApiClient). Returns the chosen model
/// name, 'Auto' when the user picks automatic/default, or null
/// when cancelled (or when a footer link was followed).
Future<String?> showModelPicker(
  BuildContext context, {
  required AgentAccount account,
}) async {
  final result = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1A0B2E),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetContext) => Directionality(
      textDirection: TextDirection.rtl,
      child: _ModelPickerSheet(account: account),
    ),
  );
  if (result == _navAi) {
    if (context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const SettingsScreen(initialSection: 'ai'),
        ),
      );
    }
    return null;
  }
  if (result == _navVault) {
    if (context.mounted) {
      await showAddApiKeyDialog(context);
    }
    return null;
  }
  return result;
}

/// Add an API key to the Vault. Used by the model picker footer
/// and by the ModelGo setup flow. Returns true when a key was
/// saved. The key is stored encrypted by VaultStore; the app does
/// not use stored keys — agents are web workspaces — and the
/// dialog says so.
Future<bool> showAddApiKeyDialog(
  BuildContext context, {
  String initialName = '',
}) async {
  final nameController = TextEditingController(text: initialName);
  final keyController = TextEditingController();
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('افزودن کلید API'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'نام (مثلاً ModelGo)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: keyController,
              textDirection: TextDirection.ltr,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'کلید API',
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(
                error!,
                style: const TextStyle(color: Colors.red),
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              'کلید رمزنگاری‌شده در صندوق ذخیره می‌شود و فعلاً توسط برنامه استفاده نمی‌شود — ایجنت‌ها فضای کاری وب هستند.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = nameController.text.trim();
              final key = keyController.text.trim();
              if (name.isEmpty || key.isEmpty) {
                setDialogState(() => error = 'نام و کلید را وارد کنید.');
                return;
              }
              await VaultStore().add(name, key);
              if (dialogContext.mounted) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('ذخیره'),
          ),
        ],
      ),
    ),
  );
  nameController.dispose();
  keyController.dispose();
  if (ok == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('کلید در صندوق ذخیره شد.')),
    );
  }
  return ok == true;
}

class _ModelPickerSheet extends StatefulWidget {
  final AgentAccount account;
  const _ModelPickerSheet({required this.account});

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  String _scope = 'agent'; // 'thread' | 'agent'
  String? _selected; // null = Auto
  String? _threadModel;
  List<AgentAccount> _accounts = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final accounts = await ApiClient().listAccounts();
      final threadModel =
          await ThreadStore().threadModel(widget.account.id);
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _threadModel = threadModel;
        _scope = threadModel != null ? 'thread' : 'agent';
        _selected = _scope == 'thread' ? threadModel : widget.account.model;
      });
    } finally {
      // The sheet must never stay a spinner forever if a load
      // throws (e.g. a storage read).
      if (mounted) setState(() => _loaded = true);
    }
  }

  /// First model of each provider the user has a connected
  /// account for, in catalog order, without duplicates.
  List<String> get _suggestedModels {
    final seen = <String>{};
    final out = <String>[];
    final connectedSlugs = _accounts
        .where((a) => a.status == 'connected')
        .map((a) => a.providerSlug)
        .toSet();
    for (final p in aiProviders) {
      if (!connectedSlugs.contains(p.slug)) continue;
      if (p.models.isEmpty) continue;
      final first = p.models.first;
      if (seen.add(first)) out.add(first);
    }
    return out;
  }

  Future<void> _apply(String? model) async {
    final isAuto = model == null;
    final label = model ?? 'خودکار';
    try {
      if (_scope == 'thread') {
        await ThreadStore().setThreadModel(widget.account.id, model);
      } else {
        await ApiClient().updateAccount(
          widget.account.copyWith(model: model, clearModel: isAuto),
        );
      }
    } catch (_) {
      // The write failed: stay on the sheet and say so instead
      // of popping as if the model had been applied.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('تنظیم مدل انجام نشد. دوباره تلاش کنید.')),
        );
      }
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_scope == 'thread'
              ? 'مدل این گفت‌وگو روی $label تنظیم شد'
              : 'مدل ایجنت روی $label تنظیم شد'),
        ),
      );
      Navigator.of(context).pop(model ?? 'Auto');
    }
  }

  void _changeScope(String scope) {
    setState(() {
      _scope = scope;
      _selected = scope == 'thread' ? _threadModel : widget.account.model;
    });
  }

  Widget _modelRow(String title, String? value, {String? subtitle}) {
    final selected = _selected == value;
    return ListTile(
      title: Text(
        title,
        style: const TextStyle(color: Colors.white),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
      trailing: selected
          ? const Icon(Icons.check, color: Color(0xFFA78BFA))
          : null,
      onTap: () => _apply(value),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: const TextStyle(
          color: Color(0xFFA78BFA),
          fontSize: 13,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'انتخاب مدل — ${widget.account.displayName}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'مدل فعلی: ${widget.account.model ?? 'خودکار'}',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
          const SizedBox(height: 12),
          // Scope tabs at the TOP.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment<String>(
                  value: 'thread',
                  label: Text('فقط همین گفت‌وگو'),
                ),
                ButtonSegment<String>(
                  value: 'agent',
                  label: Text('پیش‌فرض ایجنت'),
                ),
              ],
              selected: {_scope},
              onSelectionChanged: (s) => _changeScope(s.first),
              style: ButtonStyle(
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? Colors.white
                      : Colors.white70,
                ),
                backgroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? const Color(0xFF8B5CF6)
                      : Colors.white.withOpacity(0.06),
                ),
              ),
            ),
          ),
          Expanded(
            child: !_loaded
                ? const Center(child: TurkLoading())
                : ListView(
                    children: [
                      _sectionHeader('پیشنهادی'),
                      _modelRow(
                        'خودکار (مدل پیش‌فرض ایجنت)',
                        null,
                        subtitle: widget.account.model == null
                            ? 'مدل پیش‌فرض ارائه‌دهنده'
                            : widget.account.model,
                      ),
                      for (final m in _suggestedModels) _modelRow(m, m),
                      for (final p in aiProviders) ...[
                        _sectionHeader(p.label),
                        if (p.models.isEmpty)
                          _modelRow('پیش‌فرض', null)
                        else
                          for (final m in p.models) _modelRow(m, m),
                      ],
                    ],
                  ),
          ),
          const Divider(color: Colors.white12, height: 1),
          // Footer rows at the BOTTOM.
          ListTile(
            leading:
                const Icon(Icons.smart_toy, color: Color(0xFFA78BFA)),
            title: const Text(
              'ارائه‌دهنده‌ها و حساب‌ها',
              style: TextStyle(color: Colors.white),
            ),
            trailing: const Icon(
              Icons.chevron_left,
              color: Colors.white54,
            ),
            onTap: () => Navigator.of(context).pop(_navAi),
          ),
          ListTile(
            leading: const Icon(Icons.vpn_key, color: Color(0xFFA78BFA)),
            title: const Text(
              'افزودن کلید API',
              style: TextStyle(color: Colors.white),
            ),
            trailing: const Icon(
              Icons.chevron_left,
              color: Colors.white54,
            ),
            onTap: () => Navigator.of(context).pop(_navVault),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
