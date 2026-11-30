import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../models/account.dart';
import '../services/extension_service.dart';
import '../services/safe_decode.dart';
import 'profile_browser_screen.dart';

/// User extensions: small JavaScript snippets the user adds by hand,
/// toggles on/off, and deletes. Enabled ones run in the in-app WebView
/// on every page load.
///
/// The Chrome Web Store and the Kiwi store page open INSIDE the app
/// (in the in-app browser), not in an external browser. Real Chrome
/// extensions still only install into real Chrome (computer) or Kiwi
/// (phone) — a WebView cannot install them — so the store's own
/// "Add to Chrome" button needs Chrome/Kiwi; the app's own
/// extensions (JavaScript snippets below) are the ones that install
/// and run inside the app.
class ExtensionsScreen extends StatefulWidget {
  const ExtensionsScreen({super.key});
  @override
  State<ExtensionsScreen> createState() => _ExtensionsScreenState();
}

class _ExtensionsScreenState extends State<ExtensionsScreen> {
  final store = ExtensionStore();
  List<UserExtension> extensions = [];

  /// Transient generic accounts that drive the in-app browser for
  /// the store pages — never saved, only used to open the URL in
  /// ProfileBrowserScreen with its own isolated profile.
  static const _storeAccount = AgentAccount(
    id: 'webstore',
    providerSlug: 'generic',
    displayName: 'فروشگاه افزونه‌های کروم',
    websiteUrl: 'https://chromewebstore.google.com/',
  );
  static const _kiwiAccount = AgentAccount(
    id: 'kiwi-store',
    providerSlug: 'generic',
    displayName: 'مرورگر کیوی',
    websiteUrl:
        'https://play.google.com/store/apps/details?id=com.kiwibrowser.browser',
  );

  void _openInApp(AgentAccount account) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileBrowserScreen(account: account),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    extensions = await store.load();
    if (mounted) setState(() {});
  }

  /// Returns false when the save throws (D3): the UI must never
  /// show the new state as if it stuck.
  Future<bool> _persist() async {
    try {
      await store.save(extensions);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره افزونه‌ها انجام نشد: $e')),
        );
      }
      return false;
    }
    setState(() {});
    return true;
  }

  Future<void> _addOrEdit({UserExtension? existing}) async {
    final nameController = TextEditingController(text: existing?.name ?? '');
    final codeController = TextEditingController(text: existing?.code ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(existing == null ? 'افزونه جدید' : 'ویرایش افزونه'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'نام افزونه',
                    hintText: 'مثلاً تغییر رنگ صفحه',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeController,
                  decoration: const InputDecoration(
                    labelText: 'کد جاوااسکریپت',
                    hintText: "document.body.style.background = '#111';",
                  ),
                  maxLines: 8,
                  textDirection: TextDirection.ltr,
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
    );
    if (ok != true) return;
    final name = nameController.text.trim();
    final code = codeController.text.trim();
    if (name.isEmpty || code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام و کد افزونه را وارد کنید.')),
      );
      return;
    }
    if (existing == null) {
      extensions.add(UserExtension(
        id: newId('ext'),
        name: name,
        code: code,
      ));
    } else {
      final i = extensions.indexWhere((e) => e.id == existing.id);
      if (i >= 0) extensions[i] = existing.copyWith(name: name, code: code);
    }
    await _persist();
  }

  Future<void> _delete(UserExtension ext) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف افزونه'),
        content: Text('افزونه «${ext.name}» حذف شود؟'),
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
      extensions.removeWhere((e) => e.id == ext.id);
      await _persist();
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
          title: const Text('افزونه‌ها'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'فروشگاه افزونه‌ها داخل خود اپ باز می‌شود. دکمه «افزودن به کروم» در فروشگاه فقط داخل کروم واقعی (روی کامپیوتر) یا کیوی (روی گوشی) افزونه را نصب می‌کند، چون مرورگر داخلی اپ نمی‌تواند افزونه واقعی کروم را بارگذاری کند. افزونه‌های خودتان را اینجا به‌صورت کد جاوااسکریپت اضافه کنید تا در مرورگر داخلی اپ روی هر صفحه اجرا شوند.',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => _openInApp(_storeAccount),
              child: const Text('باز کردن فروشگاه افزونه‌های کروم (داخل اپ)'),
            ),
            if (defaultTargetPlatform == TargetPlatform.android) ...[
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => _openInApp(_kiwiAccount),
                child: const Text('نصب مرورگر کیوی (برای افزونه روی گوشی)'),
              ),
            ],
            const SizedBox(height: 16),
            if (extensions.isEmpty)
              const Text('هنوز افزونه‌ای اضافه نشده است.'),
            for (final ext in extensions)
              ListTile(
                title: Text(ext.name),
                subtitle: Text(
                  ext.code,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: ext.enabled,
                      onChanged: (v) async {
                        if (v) {
                          // First-enable warning (D7): this code
                          // runs with full DOM access on every page
                          // it is scoped to, including logged-in
                          // pages — only enable code you wrote or
                          // trust. Login pages are always excluded.
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (context) => Directionality(
                              textDirection: TextDirection.rtl,
                              child: AlertDialog(
                                title: const Text('فعال کردن افزونه؟'),
                                content: const Text(
                                  'این کد با دسترسی کامل به صفحه اجرا می‌شود و می‌تواند محتوای صفحه را بخواند. فقط کدی را فعال کنید که خودتان نوشته‌اید یا به آن اعتماد دارید. در صفحه‌های ورود هرگز اجرا نمی‌شود.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, false),
                                    child: const Text('لغو'),
                                  ),
                                  ElevatedButton(
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: const Text('فعال کردن'),
                                  ),
                                ],
                              ),
                            ),
                          );
                          if (ok != true) return;
                        }
                        final i =
                            extensions.indexWhere((e) => e.id == ext.id);
                        if (i >= 0) {
                          extensions[i] = ext.copyWith(enabled: v);
                          await _persist();
                        }
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit),
                      tooltip: 'ویرایش',
                      onPressed: () => _addOrEdit(existing: ext),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete),
                      tooltip: 'حذف',
                      onPressed: () => _delete(ext),
                    ),
                  ],
                ),
              ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () => _addOrEdit(),
          tooltip: 'افزونه جدید',
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}
