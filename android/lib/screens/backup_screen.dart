import 'package:flutter/material.dart';

import '../council/council_backend_client.dart'
    show BackendException, BackendUnavailable;
import '../services/account_service.dart';
import '../services/backup_crypto.dart';
import '../services/backup_service.dart';
import 'account_screen.dart';

/// Cloud backup + restore screen (Item 2, C2–C5).
///
/// The backup password IS the account password: the encryption key
/// is derived from it on the device (PBKDF2-HMAC-SHA256, 210,000
/// iterations, AES-256-GCM). It is never stored and never sent to
/// the server — it is only typed here to derive the key.
///
/// Honest limits (C5), also shown on this screen:
/// - وب‌سرویس‌ها: پشتیبان، ورودی حساب‌ها را برمی‌گرداند، نه
///   نشست‌های زنده وب را — ورود به سایت‌ها (کوکی/نشست مرورگر
///   داخلی) ممکن است منقضی شده باشد و باید دوباره وارد شوید.
/// - عکس‌های بزرگ‌تر از سقف رد می‌شوند و نامشان گفته می‌شود.
/// - سرور رایگان PythonAnywhere فقط ۵۱۲ مگابایت دیسک دارد؛ هر
///   حساب فقط یک پشتیبان (حداکثر ۱۰ مگابایت) دارد.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  final _accounts = AccountService();
  final _backup = BackupService();
  final _password = TextEditingController();
  bool _busy = false;
  bool _signedIn = false;
  String _email = '';
  BackupMeta? _meta;
  String _status = '';
  String _lastSkipped = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final signedIn = await _accounts.isSignedIn;
    final email = await _accounts.currentEmail;
    BackupMeta? meta;
    if (signedIn) {
      try {
        meta = await _accounts.serverBackupMeta();
      } catch (_) {
        meta = null;
      }
    }
    if (!mounted) return;
    setState(() {
      _signedIn = signedIn;
      _email = email ?? '';
      _meta = meta;
    });
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  String _kb(int bytes) => '${(bytes / 1024).toStringAsFixed(0)} کیلوبایت';

  Future<void> _doBackup() async {
    setState(() {
      _busy = true;
      _status = '';
      _lastSkipped = '';
    });
    try {
      final result = await _backup.createBackup(_password.text);
      if (!mounted) return;
      setState(() {
        _status =
            'پشتیبان ذخیره شد (${_kb(result.sizeBytes)}).';
        if (result.skippedFiles.isNotEmpty) {
          _lastSkipped =
              'رد شد (بزرگ‌تر از سقف): ${result.skippedFiles.map((f) => f.name).join('، ')}';
        }
      });
      await _refresh();
    } on BackupException catch (e) {
      if (mounted) setState(() => _status = e.persianMessage);
    } on BackendException catch (e) {
      if (mounted) setState(() => _status = e.persianMessage);
    } on BackendUnavailable catch (e) {
      if (mounted) setState(() => _status = e.persianMessage);
    } catch (_) {
      if (mounted) setState(() => _status = 'پشتیبان‌گیری ناموفق بود.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _doRestore() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('بازیابی پشتیبان'),
          content: const Text(
            'داده‌های فعلی این دستگاه با داده‌های پشتیبان جایگزین می‌شوند. ادامه می‌دهید؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('بازیابی'),
            ),
          ],
        ),
      ),
    );
    if (go != true) return;
    setState(() {
      _busy = true;
      _status = '';
      _lastSkipped = '';
    });
    try {
      final summary = await _backup.restoreFromServer(_password.text);
      if (!mounted) return;
      final c = summary.counts;
      final lines = <String>[
        'حساب‌ها: ${c['accounts'] ?? 0}',
        'یادداشت‌ها: ${c['notes'] ?? 0}',
        'دپارتمان‌ها: ${c['departments'] ?? 0}',
        'کنفرانس‌ها: ${c['conferences'] ?? 0}',
        'جلسه‌های شورا: ${c['councilSessions'] ?? 0}',
        'ایجنت‌های شورا: ${c['councilAgents'] ?? 0}',
        'عکس بازیابی‌شده: ${summary.filesRestored}',
        'لایسنس: ${summary.licenceValid ? 'معتبر' : 'معتبر نیست / روی این دستگاه نیست'}',
        'کد شورا: ${summary.councilCodeValid ? 'معتبر' : 'معتبر نیست / روی این دستگاه نیست'}',
      ];
      setState(() {
        _status =
            'بازیابی شد — برنامه را ببندید و دوباره باز کنید تا همه‌چیز تازه شود.\n${lines.join('\n')}';
        if (summary.skippedFiles.isNotEmpty) {
          _lastSkipped =
              'در زمان پشتیبان‌گیری رد شده بود: ${summary.skippedFiles.join('، ')}';
        }
        if (summary.warnings.isNotEmpty) {
          _status += '\nهشدار: ${summary.warnings.join(' ')}';
        }
      });
    } on BackupCryptoException catch (e) {
      if (mounted) setState(() => _status = e.persianMessage);
    } on BackupException catch (e) {
      if (mounted) setState(() => _status = e.persianMessage);
    } on BackendException catch (e) {
      if (mounted) setState(() => _status = e.persianMessage);
    } on BackendUnavailable catch (e) {
      if (mounted) setState(() => _status = e.persianMessage);
    } catch (_) {
      if (mounted) setState(() => _status = 'بازیابی ناموفق بود.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteServerBackup() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف پشتیبان ابری'),
          content: const Text(
              'پشتیبان ذخیره‌شده روی سرور حذف می‌شود. داده‌های این دستگاه دست نمی‌خورد.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (go != true) return;
    setState(() => _busy = true);
    try {
      await _backup.deleteServerBackup();
      if (mounted) setState(() => _status = 'پشتیبان ابری حذف شد.');
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _status = 'حذف ممکن نشد.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('پشتیبان‌گیری ابری')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_signedIn) ...[
                const Text(
                  'برای پشتیبان‌گیری اول وارد حساب پشتیبان شوید.',
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const AccountScreen()),
                    );
                    await _refresh();
                  },
                  child: const Text('ورود / ثبت‌نام'),
                ),
              ] else ...[
                Text('حساب: $_email'),
                if (_meta != null)
                  Text(
                    'آخرین پشتیبان: ${_kb(_meta!.sizeBytes)} — ${_meta!.updatedAt}',
                    style: const TextStyle(color: Colors.grey),
                  )
                else
                  const Text(
                    'هنوز پشتیبانی ذخیره نشده است.',
                    style: TextStyle(color: Colors.grey),
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: _password,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'رمز حساب (برای رمزنگاری پشتیبان)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'رمز شما فقط روی همین دستگاه برای ساخت کلید رمزنگاری استفاده می‌شود؛ نه ذخیره می‌شود، نه به سرور فرستاده می‌شود. اگر رمز را فراموش کنید، پشتیبان قابل بازیابی نیست.',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _busy ? null : _doBackup,
                        child: const Text('پشتیبان‌گیری'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy ? null : _doRestore,
                        child: const Text('بازیابی'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : _deleteServerBackup,
                  child: const Text('حذف پشتیبان ابری'),
                ),
              ],
              if (_status.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(_status),
              ],
              if (_lastSkipped.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _lastSkipped,
                  style: const TextStyle(color: Colors.orange),
                ),
              ],
              const SizedBox(height: 16),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'محدودیت‌های صادقانه',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      SizedBox(height: 8),
                      Text(
                        '• پشتیبان، ورودی حساب‌ها را برمی‌گرداند، نه نشست زنده وب را: ورود به سایت‌ها (مثل Muse و ChatGPT) ممکن است منقضی شده باشد و باید دوباره وارد شوید؛ این دست ارائه‌دهنده است.\n'
                        '• عکس‌ها و فایل‌های بزرگ‌تر از سقف (در مجموع ۱۰ مگابایت، هر فایل ۲ مگابایت) رد می‌شوند و نامشان همین‌جا گفته می‌شود.\n'
                        '• سرور رایگان فقط ۵۱۲ مگابایت دیسک دارد؛ هر حساب فقط یک پشتیبان دارد و پشتیبان جدید جای قبلی را می‌گیرد.\n'
                        '• لایسنس و کد شورا فقط روی همان دستگاه معتبر می‌مانند.\n'
                        '• بعد از بازیابی، برنامه را ببندید و دوباره باز کنید.',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
