import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../services/browser_launcher.dart';
import '../models/account.dart';
import 'conference_screen.dart';
import 'workspace_screen.dart';

/// Mission Control dashboard — Persian RTL, dark glass + gold.
/// Accounts start EMPTY: no hardcoded sample accounts are real accounts.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final api = ApiClient();
  List<AgentAccount> accounts = [];
  bool showGuide = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      accounts = await api.listAccounts();
    } catch (_) {
      accounts = []; // backend unreachable: show empty state, not fake data
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('TurkBot — مرکز فرماندهی'),
          actions: [
            IconButton(
              icon: const Icon(Icons.groups),
              tooltip: 'کنفرانس‌ها',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const ConferenceListScreen()),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.help_outline),
              tooltip: 'راهنما',
              onPressed: () => setState(() => showGuide = !showGuide),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (showGuide)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'راهنما: ۱) یک حساب اضافه کنید ۲) روی آن بزنید تا فضای کاری '
                    'واقعی سرویس باز شود ۳) در همان صفحه وارد شوید ۴) دستور را '
                    'در همان حساب بدهید. Muse Meta API عمومی ندارد؛ ورود دستی است.',
                  ),
                ),
              ),
            const Text('حساب‌ها', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            if (accounts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('هنوز حسابی اضافه نشده است.'),
              ),
            for (final a in accounts)
              ListTile(
                title: Text(a.displayName),
                subtitle: Text('${a.providerSlug} • ${a.status} • ${a.region}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.web),
                      tooltip: 'مرورگر داخلی',
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => WorkspaceScreen(account: a)),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete),
                      tooltip: 'حذف حساب',
                      onPressed: () => _deleteAccount(a),
                    ),
                  ],
                ),
                onTap: () => openProvider(context, a),
              ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _showAddAccountDialog,
          tooltip: 'افزودن حساب',
          child: const Icon(Icons.add),
        ),
      ),
    );
  }

  Future<void> _deleteAccount(AgentAccount account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف حساب'),
        content: Text('حساب «${account.displayName}» حذف شود؟'),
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
      await api.deleteAccount(account.id);
      _load();
    }
  }

  Future<void> _showAddAccountDialog() async {
    const providers = {
      'muse': 'Muse Meta',
      'grok': 'Grok',
      'chatgpt': 'ChatGPT',
      'generic': 'سایر (ایجنت دلخواه)',
    };
    String provider = 'muse';
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('افزودن حساب'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: provider,
                    decoration: const InputDecoration(labelText: 'سرویس'),
                    items: providers.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ))
                        .toList(),
                    onChanged: (v) =>
                        setDialogState(() => provider = v ?? 'muse'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'نام حساب',
                      hintText: 'مثلاً Muse شخصی',
                    ),
                  ),
                  if (provider == 'generic') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlController,
                      decoration: const InputDecoration(
                        labelText: 'آدرس ایجنت',
                        hintText: 'https://example.com',
                      ),
                      textDirection: TextDirection.ltr,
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
                onPressed: () => Navigator.pop(context, true),
                child: const Text('افزودن'),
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
          const SnackBar(content: Text('نام حساب را وارد کنید.')),
        );
      }
      return;
    }
    String? websiteUrl;
    if (provider == 'generic') {
      websiteUrl = urlController.text.trim();
      if (!websiteUrl.startsWith('http://') &&
          !websiteUrl.startsWith('https://')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('آدرس ایجنت باید با http:// یا https:// شروع شود.')),
          );
        }
        return;
      }
    }
    try {
      await api.createAccount(provider, name, websiteUrl: websiteUrl);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حساب «$name» اضافه شد.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('افزودن حساب ناموفق بود: $e')),
        );
      }
    }
  }
}
