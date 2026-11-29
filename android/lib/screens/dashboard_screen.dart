import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../services/profile_browser_service.dart';
import '../services/settings_service.dart';
import '../models/account.dart';
import 'conference_screen.dart';
import 'extensions_screen.dart';
import 'geo_settings_screen.dart';
import 'permissions_screen.dart';
import 'profile_browser_screen.dart';
import 'settings_screen.dart';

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

  static const _providerLabels = {
    'muse': 'Muse Meta',
    'grok': 'Grok',
    'chatgpt': 'ChatGPT',
    'generic': 'سایر',
  };

  /// Label of the EXTERNAL browser chosen for this account (used
  /// only by the explicit "open externally" action). The main browser
  /// is always the account's own isolated in-app profile.
  static const _browserLabels = {
    'auto': 'خودکار',
    'chrome': 'کروم (خارجی)',
    'kiwi': 'کیوی (خارجی)',
    'firefox': 'فایرفاکس (خارجی)',
    'webview': 'قدیمی',
  };

  /// Accounts grouped by provider, alphabetical inside each group,
  /// so a long list does not look piled up.
  Map<String, List<AgentAccount>> _groupedAccounts() {
    const order = ['muse', 'grok', 'chatgpt', 'generic'];
    final groups = <String, List<AgentAccount>>{};
    for (final a in accounts) {
      groups.putIfAbsent(a.providerSlug, () => []).add(a);
    }
    for (final list in groups.values) {
      list.sort((x, y) => x.displayName.compareTo(y.displayName));
    }
    final ordered = <String, List<AgentAccount>>{};
    for (final slug in order) {
      if (groups.containsKey(slug)) ordered[slug] = groups.remove(slug)!;
    }
    ordered.addAll(groups);
    return ordered;
  }

  Widget _accountTile(AgentAccount a) {
    return ListTile(
      title: Text(a.displayName),
      subtitle: Text(
          '${a.providerSlug} • ${a.status} • ${a.region} • ${_browserLabels[a.browser] ?? a.browser}'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.edit),
            tooltip: 'ویرایش نام',
            onPressed: () => _editAccount(a),
          ),
          IconButton(
            icon: const Icon(Icons.delete),
            tooltip: 'حذف حساب',
            onPressed: () => _deleteAccount(a),
          ),
        ],
      ),
      // Tap opens the account in the app's own browser, in this
      // account's isolated profile — never in a shared browser.
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ProfileBrowserScreen(account: a)),
      ),
    );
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
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              tooltip: 'بیشتر',
              onSelected: (value) {
                if (value == 'settings') {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const SettingsScreen()),
                  );
                } else if (value == 'permissions') {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const PermissionsScreen()),
                  );
                } else if (value == 'extensions') {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const ExtensionsScreen()),
                  );
                } else if (value == 'geo') {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const GeoSettingsScreen()),
                  );
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'settings',
                  child: Text('تنظیمات'),
                ),
                PopupMenuItem(
                  value: 'permissions',
                  child: Text('مجوزهای دستگاه'),
                ),
                PopupMenuItem(
                  value: 'extensions',
                  child: Text('افزونه‌ها'),
                ),
                PopupMenuItem(
                  value: 'geo',
                  child: Text('موقعیت جغرافیایی'),
                ),
              ],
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
                    'راهنما: ۱) با دکمه + یک حساب اضافه کنید ۲) روی حساب بزنید تا در مرورگر داخلی با پروفایل جداگانه خودش باز شود — هر حساب ورود خودش را دارد و با حساب‌های دیگر قاطی نمی‌شود ۳) دکمه خانه شما را مستقیم به میز مدیریت برمی‌گرداند ۴) در مرورگر هر حساب، از منوی «بیشتر» می‌توانید داده‌های فقط همان حساب را پاک کنید. Muse Meta API عمومی ندارد؛ ورود دستی است.',
                  ),
                ),
              ),
            const Text('حساب‌ها', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            if (accounts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('هنوز حسابی اضافه نشده است.'),
              ),
            for (final group in _groupedAccounts().entries) ...[
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 4),
                child: Text(
                  _providerLabels[group.key] ?? group.key,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFD4AF37),
                  ),
                ),
              ),
              for (final a in group.value) _accountTile(a),
            ],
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

  Future<void> _editAccount(AgentAccount account) async {
    final nameController = TextEditingController(text: account.displayName);
    final urlController =
        TextEditingController(text: account.websiteUrl ?? '');
    const browsers = {
      'auto': 'خودکار (تنظیمات)',
      'chrome': 'کروم (خارجی)',
      'kiwi': 'کیوی (خارجی، افزونه‌دار)',
      'firefox': 'فایرفاکس (خارجی)',
    };
    String browser = account.browser;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
          title: const Text('ویرایش حساب'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'نام حساب'),
                ),
                if (account.providerSlug == 'generic') ...[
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
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: browsers.containsKey(browser) ? browser : 'auto',
                  decoration: const InputDecoration(
                      labelText: 'مرورگر خارجی (برای دکمه باز کردن خارجی)'),
                  items: browsers.entries
                      .map((e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(e.value),
                          ))
                      .toList(),
                  onChanged: (v) =>
                      setDialogState(() => browser = v ?? 'auto'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'مرورگر اصلی داخل خود اپ است و هر حساب پروفایل جداگانه خودش را دارد؛ این گزینه فقط برای دکمه «باز کردن خارجی» است.',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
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
              child: const Text('ذخیره'),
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
    String? websiteUrl = account.websiteUrl;
    if (account.providerSlug == 'generic') {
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
    final updated = AgentAccount(
      id: account.id,
      providerSlug: account.providerSlug,
      displayName: name,
      status: account.status,
      region: account.region,
      lastActivityAt: account.lastActivityAt,
      websiteUrl: websiteUrl,
      browser: browser,
    );
    await api.updateAccount(updated);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام حساب ویرایش شد.')),
      );
    }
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
      // Also delete this account's browser profile store, so its
      // login and website data do not stay on the device. Other
      // accounts' profiles are untouched. If the profile is still
      // loaded somewhere, Android reports it as busy and the store
      // stays — the message says so instead of claiming success.
      final profile =
          await ProfileBrowserService.deleteProfile(account.profileName);
      _load();
      if (mounted && !profile.deleted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'حساب حذف شد؛ داده‌های مرورگرش کامل پاک نشد (${profile.status}) و بعد از بستن کامل مرورگر باید دوباره پاک شود.')),
        );
      }
    }
  }

  Future<void> _showAddAccountDialog() async {
    const providers = {
      'muse': 'Muse Meta',
      'grok': 'Grok',
      'chatgpt': 'ChatGPT',
      'generic': 'سایر (ایجنت دلخواه)',
    };
    const browsers = {
      'auto': 'خودکار (تنظیمات)',
      'chrome': 'کروم (خارجی)',
      'kiwi': 'کیوی (خارجی، افزونه‌دار)',
      'firefox': 'فایرفاکس (خارجی)',
    };
    String provider = 'muse';
    String browser = 'auto';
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
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: browser,
                    decoration: const InputDecoration(
                        labelText: 'مرورگر خارجی (برای دکمه باز کردن خارجی)'),
                    items: browsers.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ))
                        .toList(),
                    onChanged: (v) =>
                        setDialogState(() => browser = v ?? 'auto'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'هر حساب در مرورگر داخلی پروفایل جداگانه خودش را دارد و ورودش با حساب‌های دیگر قاطی نمی‌شود.',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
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
      final settings = await AppSettingsStore().load();
      await api.createAccount(provider, name,
          websiteUrl: websiteUrl,
          region: settings.defaultRegion,
          browser: browser);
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
