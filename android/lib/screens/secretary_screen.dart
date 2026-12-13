import 'package:flutter/material.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/secretary_service.dart';
import '../widgets/official_login_notice.dart';

/// «منشی» section (1.1.70): per-web secretary on/off +
/// instructions/tone. When enabled for a web, incoming
/// messages there are auto-answered per these settings —
/// incoming only, never the user's own sent messages, and
/// money/code/password messages are held without a reply.
class SecretaryScreen extends StatefulWidget {
  const SecretaryScreen({super.key});
  @override
  State<SecretaryScreen> createState() => _SecretaryScreenState();
}

class _SecretaryScreenState extends State<SecretaryScreen> {
  List<AgentAccount> _accounts = [];
  Map<String, SecretarySettings> _settings = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final accounts = await ApiClient().listAccounts();
    final settings = await SecretaryService.loadAll();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _settings = settings;
      _loading = false;
    });
  }

  Future<void> _edit(AgentAccount a) async {
    final cur = _settings[a.id] ?? const SecretarySettings();
    final instructions =
        TextEditingController(text: cur.instructions);
    final tone = TextEditingController(text: cur.tone);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('منشی ${a.displayName}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const OfficialLoginNotice(),
              TextField(
                controller: instructions,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'دستورهای منشی',
                  hintText:
                      'مثلاً: بگو در جلسه‌ام و بعداً جواب می‌دهم؛ قیمت‌ها را نگو.',
                ),
              ),
              TextField(
                controller: tone,
                decoration: const InputDecoration(
                    labelText: 'لحن پاسخ',
                    hintText: 'صمیمی و مؤدبانه'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('ذخیره')),
        ],
      ),
    );
    if (ok != true) return;
    final next = cur.copyWith(
        instructions: instructions.text.trim(),
        tone: tone.text.trim().isEmpty
            ? 'صمیمی و مؤدبانه'
            : tone.text.trim());
    await SecretaryService.save(a.id, next);
    if (mounted) setState(() => _settings[a.id] = next);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('منشی')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const OfficialLoginNotice(),
                  const Text(
                    'منشی هر وب را روشن کن تا پیام‌های ورودی همان وب طبق '
                    'دستور و لحن خودت خودکار پاسخ داده شوند. فقط پیام '
                    'ورودی؛ پیام ارسالی خودت هرگز پاسخ نمی‌گیرد. پیام‌های '
                    'پولی/کد/رمز نگه داشته می‌شوند و پاسخ خودکار نمی‌گیرند.',
                  ),
                  const SizedBox(height: 12),
                  if (_accounts.isEmpty)
                    const Text('هنوز وب/حسابی اضافه نشده است.'),
                  for (final a in _accounts)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.support_agent),
                        title: Text(a.displayName.trim().isEmpty
                            ? a.providerSlug
                            : a.displayName),
                        subtitle: Text(
                            (_settings[a.id]?.enabled ?? false)
                                ? 'منشی فعال است — برای دستور/لحن بزن'
                                : 'منشی خاموش است'),
                        trailing: Switch(
                          value: _settings[a.id]?.enabled ?? false,
                          onChanged: (v) async {
                            final next = (_settings[a.id] ??
                                    const SecretarySettings())
                                .copyWith(enabled: v);
                            await SecretaryService.save(a.id, next);
                            if (mounted) {
                              setState(() => _settings[a.id] = next);
                            }
                          },
                        ),
                        onTap: () => _edit(a),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
