import 'package:flutter/material.dart';
import '../widgets/loading_page.dart';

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
  List<SecretaryApiProvider> _apis = [];
  Map<String, String> _outcomes = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final accounts = await ApiClient().listAccounts();
    final settings = await SecretaryService.loadAll();
    final apis = await SecretaryService.loadUserApis();
    final outcomes = await SecretaryService.outcomes();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _settings = settings;
      _apis = apis;
      _outcomes = outcomes;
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

  Future<void> _addApi() async {
    final name = TextEditingController();
    final base = TextEditingController();
    final model = TextEditingController();
    final key = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('افزودن API منشی'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name,
                decoration: const InputDecoration(labelText: 'نام')),
            TextField(controller: base,
                decoration: const InputDecoration(
                    labelText: 'آدرس پایه (Base URL)',
                    hintText: 'https://api.example.com/v1')),
            TextField(controller: model,
                decoration: const InputDecoration(labelText: 'مدل')),
            TextField(controller: key, obscureText: true,
                decoration: const InputDecoration(
                    labelText: 'کلید API (اگر لازم است)')),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('افزودن و فعال‌کردن')),
        ],
      ),
    );
    if (ok != true) return;
    if (base.text.trim().isEmpty || model.text.trim().isEmpty) return;
    _apis.add(SecretaryApiProvider(
      name: name.text.trim().isEmpty ? 'API من' : name.text.trim(),
      baseUrl: base.text.trim(),
      model: model.text.trim(),
      apiKey: key.text.trim(),
    ));
    await SecretaryService.saveUserApis(_apis);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('منشی')),
        body: _loading
            ? const Center(child: TurkLoading())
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
                            !SecretaryService.isSupported(
                                    a.providerSlug)
                                ? 'منشی برای این وب پشتیبانی نمی‌شود'
                                : '${(_settings[a.id]?.enabled ?? false) ? 'منشی فعال است — برای دستور/لحن بزن' : 'منشی خاموش است'}${_outcomes[a.id] != null ? '\nآخرین وضعیت: ${SecretaryService.humanOutcome(_outcomes[a.id]!)}' : ''}'),
                        trailing: Switch(
                          value: SecretaryService.isSupported(
                                  a.providerSlug) &&
                              (_settings[a.id]?.enabled ?? false),
                          onChanged: !SecretaryService.isSupported(
                                  a.providerSlug)
                              ? null
                              : (v) async {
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
                  const SizedBox(height: 24),
                  const Text('APIهای منشی',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16)),
                  const Text(
                      'پیش‌فرض منشی از APIهای رایگان بدون کلید استفاده '
                      'می‌کند (Pollinations، JarvisClaw، Free.ai) با '
                      'زنجیره پشتیبان. می‌توانی هر تعداد API خودت را '
                      'دستی اضافه کنی؛ فعال‌ها اول زنجیره قرار می‌گیرند. '
                      'کلیدها فقط روی همین دستگاه و امن ذخیره می‌شوند.'),
                  for (var i = 0; i < _apis.length; i++)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.key),
                        title: Text(_apis[i].name),
                        subtitle: Text(
                            '${_apis[i].baseUrl} • ${_apis[i].model}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Switch(
                              value: _apis[i].enabled,
                              onChanged: (v) async {
                                _apis[i] =
                                    _apis[i].copyWith(enabled: v);
                                await SecretaryService.saveUserApis(
                                    _apis);
                                if (mounted) setState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete),
                              tooltip: 'حذف API',
                              onPressed: () async {
                                _apis.removeAt(i);
                                await SecretaryService.saveUserApis(
                                    _apis);
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ElevatedButton.icon(
                    onPressed: _addApi,
                    icon: const Icon(Icons.add),
                    label: const Text('افزودن API دستی'),
                  ),
                ],
              ),
      ),
    );
  }
}
