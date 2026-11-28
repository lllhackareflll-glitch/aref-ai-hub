import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../services/geo_spoof_service.dart';
import '../services/settings_service.dart';
import 'geo_settings_screen.dart';

/// The menu's settings screen: default browser, default region,
/// geo-spoof shortcut, delete-all-accounts, reset, about.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _settingsStore = AppSettingsStore();
  final _api = ApiClient();
  AppSettings settings = const AppSettings();
  final _regionController = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    settings = await _settingsStore.load();
    _regionController.text = settings.defaultRegion;
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _regionController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final region = _regionController.text.trim();
    if (region.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('منطقه را وارد کنید.')),
      );
      return;
    }
    settings = settings.copyWith(defaultRegion: region);
    await _settingsStore.save(settings);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تنظیمات ذخیره شد.')),
      );
      setState(() {});
    }
  }

  Future<void> _deleteAllAccounts() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف همه حساب‌ها'),
        content: const Text('همه حساب‌های اضافه‌شده حذف شوند؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف همه'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final accounts = await _api.listAccounts();
    for (final a in accounts) {
      await _api.deleteAccount(a.id);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('همه حساب‌ها حذف شدند.')),
      );
    }
  }

  Future<void> _resetSettings() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('بازنشانی تنظیمات'),
        content: const Text(
            'مرورگر پیش‌فرض، منطقه و موقعیت جغرافیایی به حالت اولیه برگردند؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('بازنشانی'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    settings = const AppSettings();
    await _settingsStore.save(settings);
    await GeoSpoofStore().save(const GeoSpoofSettings());
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تنظیمات بازنشانی شد.')),
      );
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
          title: const Text('تنظیمات'),
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('مرورگر پیش‌فرض:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const Text(
                    'یک مرورگر فقط یک ورود را نگه می‌دارد؛ برای اینکه هر حساب ورود خودش را داشته باشد (کلون شود)، در ویرایش هر حساب مرورگر خودش را انتخاب کنید — روی کامپیوتر هر حساب پروفایل کروم خودش را می‌گیرد.',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                  RadioListTile<String>(
                    title: const Text('کروم'),
                    subtitle: const Text(
                        'روی گوشی تب کروم داخل اپ، روی کامپیوتر مرورگر سیستم (معمولاً کروم). راحت‌ترین راه؛ صفحه‌ها بدون دردسر باز می‌شوند.'),
                    value: 'chrome',
                    groupValue: settings.browserChoice,
                    onChanged: (v) async {
                      if (v == null) return;
                      settings = settings.copyWith(browserChoice: v);
                      await _settingsStore.save(settings);
                      setState(() {});
                    },
                  ),
                  RadioListTile<String>(
                    title: const Text('مرورگر داخلی'),
                    subtitle: const Text(
                        'صفحه داخل خود اپ باز می‌شود؛ بعضی سرویس‌ها آن را مسدود می‌کنند.'),
                    value: 'webview',
                    groupValue: settings.browserChoice,
                    onChanged: (v) async {
                      if (v == null) return;
                      settings = settings.copyWith(browserChoice: v);
                      await _settingsStore.save(settings);
                      setState(() {});
                    },
                  ),
                  if (defaultTargetPlatform == TargetPlatform.android)
                    RadioListTile<String>(
                      title: const Text('کیوی (افزونه‌دار)'),
                      subtitle: const Text(
                          'مرورگر کیوی روی گوشی افزونه‌های واقعی کروم را نصب می‌کند. کروم گوشی خودش افزونه نمی‌گیرد. اگر کیوی نصب نباشد، با کروم باز می‌شود.'),
                      value: 'kiwi',
                      groupValue: settings.browserChoice,
                      onChanged: (v) async {
                        if (v == null) return;
                        settings = settings.copyWith(browserChoice: v);
                        await _settingsStore.save(settings);
                        setState(() {});
                      },
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _regionController,
                    decoration: const InputDecoration(
                      labelText: 'منطقه پیش‌فرض حساب‌های جدید',
                      hintText: 'US-TX',
                    ),
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: _save,
                    child: const Text('ذخیره تنظیمات'),
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    title: const Text('موقعیت جغرافیایی (Geo Spoof)'),
                    subtitle: const Text('جعل موقعیت در مرورگر داخلی'),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const GeoSettingsScreen()),
                    ),
                  ),
                  const Divider(),
                  ListTile(
                    title: const Text('حذف همه حساب‌ها'),
                    trailing: ElevatedButton(
                      onPressed: _deleteAllAccounts,
                      child: const Text('حذف همه'),
                    ),
                  ),
                  ListTile(
                    title: const Text('بازنشانی تنظیمات'),
                    trailing: ElevatedButton(
                      onPressed: _resetSettings,
                      child: const Text('بازنشانی'),
                    ),
                  ),
                  const Divider(),
                  const ListTile(
                    title: Text('درباره'),
                    subtitle: Text('TurkBot نسخه 0.1.0 — مرکز چندحسابه هوش مصنوعی'),
                  ),
                ],
              ),
      ),
    );
  }
}
