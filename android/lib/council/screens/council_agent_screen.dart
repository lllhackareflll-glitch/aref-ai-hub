import 'package:flutter/material.dart';

import '../../services/safe_decode.dart';
import '../avatar_service.dart';
import '../council_store.dart';
import '../models/council_agent.dart';
import '../provider_manager.dart';
import '../widgets/council_avatar.dart';

const Map<String, String> _roleLabels = {
  'manager': 'مدیر کل',
  'chief': 'رئیس شورا',
  'supervisor': 'ناظر ارشد',
  'researcher': 'پژوهشگر',
  'analyst': 'تحلیلگر',
  'specialist': 'عضو متخصص',
};

const Color _gold = Color(0xFFD4AF37);
const Color _bg = Color(0xFF05070F);
const Color _surface = Color(0xFF0E1526);

/// Create / edit a council agent: name, role, model, system prompt
/// and profile photo. Returns true from [Navigator.pop] when saved.
class CouncilAgentScreen extends StatefulWidget {
  final CouncilAgent? agent;

  const CouncilAgentScreen({super.key, this.agent});

  @override
  State<CouncilAgentScreen> createState() => _CouncilAgentScreenState();
}

class _CouncilAgentScreenState extends State<CouncilAgentScreen> {
  final CouncilStore _store = CouncilStore();
  late final TextEditingController _nameController;
  late final TextEditingController _promptController;

  late String _role;
  late String _model;
  String? _avatarPath;
  String? _oldAvatarPath;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final a = widget.agent;
    _nameController = TextEditingController(text: a?.name ?? '');
    _promptController = TextEditingController(text: a?.systemPrompt ?? '');
    _role = a?.role ?? 'specialist';
    _model = a?.model ?? ProviderManager.defaultModel;
    if (!ProviderManager.availableModels.contains(_model)) {
      _model = ProviderManager.defaultModel;
    }
    _avatarPath = a?.avatarPath;
    _oldAvatarPath = a?.avatarPath;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _promptController.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _pickAvatar() async {
    try {
      final path = await AvatarService.pickAndSaveAvatar();
      if (path == null) return;
      if (!mounted) return;
      setState(() => _avatarPath = path);
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _removeAvatar() {
    setState(() => _avatarPath = null);
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    final prompt = _promptController.text.trim();
    if (name.isEmpty) {
      _snack('نام ایجنت خالی است.');
      return;
    }
    if (prompt.isEmpty) {
      _snack('دستور نقش (system prompt) خالی است.');
      return;
    }
    setState(() => _saving = true);
    try {
      final agents = await _store.loadAgents();
      final existing = widget.agent;
      CouncilAgent saved;
      if (existing != null) {
        saved = existing.copyWith(
          name: name,
          role: _role,
          model: _model,
          systemPrompt: prompt,
          avatarPath: _avatarPath,
          clearAvatarPath: _avatarPath == null,
        );
        final updated =
            agents.map((a) => a.id == existing.id ? saved : a).toList();
        if (!updated.any((a) => a.id == existing.id)) updated.add(saved);
        await _store.saveAgents(updated);
      } else {
        saved = CouncilAgent(
          id: newId('council-agent'),
          name: name,
          role: _role,
          model: _model,
          systemPrompt: prompt,
          avatarPath: _avatarPath,
          createdAt: DateTime.now(),
        );
        await _store.saveAgents([...agents, saved]);
      }
      // Clean up the replaced photo file, if any.
      if (_oldAvatarPath != null && _oldAvatarPath != _avatarPath) {
        await AvatarService.deleteAvatarFile(_oldAvatarPath!);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      _snack('ذخیره ایجنت ناموفق بود.');
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.agent == null;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: Text(
          isNew ? 'ایجنت جدید' : 'ویرایش ایجنت',
          style:
              const TextStyle(color: _gold, fontWeight: FontWeight.bold),
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          Center(
            child: Column(
              children: [
                CouncilAvatar(
                  avatarPath: _avatarPath,
                  avatarColor: widget.agent?.avatarColor,
                  name: _nameController.text.trim().isEmpty
                      ? '؟'
                      : _nameController.text.trim(),
                  radius: 36,
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.photo, color: _gold),
                      label: const Text('انتخاب عکس',
                          style: TextStyle(color: _gold)),
                      onPressed: _pickAvatar,
                    ),
                    if (_avatarPath != null)
                      TextButton.icon(
                        icon: const Icon(Icons.delete,
                            color: Colors.redAccent),
                        label: const Text('حذف عکس',
                            style: TextStyle(color: Colors.redAccent)),
                        onPressed: _removeAvatar,
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _label('نام ایجنت'),
          TextField(
            controller: _nameController,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: 'مثلاً پژوهشگر ارشد',
              hintStyle: TextStyle(color: Colors.white38),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          _label('نقش'),
          DropdownButtonFormField<String>(
            value: _role,
            dropdownColor: _surface,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(border: OutlineInputBorder()),
            items: _roleLabels.entries
                .map((e) => DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value),
                    ))
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _role = v);
            },
          ),
          const SizedBox(height: 16),
          _label('مدل'),
          DropdownButtonFormField<String>(
            value: _model,
            dropdownColor: _surface,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(border: OutlineInputBorder()),
            items: ProviderManager.availableModels
                .map((m) => DropdownMenuItem(
                      value: m,
                      child: Text(m),
                    ))
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _model = v);
            },
          ),
          const SizedBox(height: 16),
          _label('دستور نقش (system prompt)'),
          TextField(
            controller: _promptController,
            maxLines: 8,
            minLines: 4,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: 'این ایجنت در شورا چه کاری انجام می‌دهد؟',
              hintStyle: TextStyle(color: Colors.white38),
              border: OutlineInputBorder(),
            ),
          ),
          if (widget.agent != null) ...[
            const SizedBox(height: 16),
            Text(
              'توکن مصرفی: ${widget.agent!.tokenUsage} • هزینه: \$${widget.agent!.costUsd.toStringAsFixed(4)}',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: _gold,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.black),
                    )
                  : const Text('ذخیره ایجنت',
                      style: TextStyle(color: Colors.black)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text,
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.bold)),
    );
  }
}
