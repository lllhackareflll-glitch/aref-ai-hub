import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/extension_service.dart';
import '../services/safe_decode.dart';

/// User extensions: small JavaScript snippets the user adds by hand,
/// toggles on/off, and deletes. Enabled ones run in the in-app WebView
/// on every page load.
///
/// Real Chrome extensions only run in desktop Chrome, so the screen
/// says so plainly and offers an "open in Chrome" button for the
/// computer, where the user's real extensions live.
class ExtensionsScreen extends StatefulWidget {
  const ExtensionsScreen({super.key});
  @override
  State<ExtensionsScreen> createState() => _ExtensionsScreenState();
}

class _ExtensionsScreenState extends State<ExtensionsScreen> {
  final store = ExtensionStore();
  List<UserExtension> extensions = [];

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
              'افزونه‌های واقعی کروم فقط داخل خود مرورگر کروم (روی کامپیوتر) کار می‌کنند و نمی‌توان آن‌ها را داخل مرورگر اپ بارگذاری کرد. اینجا می‌توانید افزونه‌های خودتان را به‌صورت کد جاوااسکریپت اضافه کنید تا در مرورگر داخلی اپ روی هر صفحه اجرا شوند؛ و برای افزونه‌های واقعی، صفحه را در کروم کامپیوتر باز کنید.',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => launchUrl(
                Uri.parse('https://chromewebstore.google.com/'),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('باز کردن فروشگاه افزونه‌های کروم'),
            ),
            if (defaultTargetPlatform == TargetPlatform.android) ...[
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => launchUrl(
                  Uri.parse(
                      'https://play.google.com/store/apps/details?id=com.kiwibrowser.browser'),
                  mode: LaunchMode.externalApplication,
                ),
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
