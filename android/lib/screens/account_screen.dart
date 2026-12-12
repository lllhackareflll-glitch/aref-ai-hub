import 'package:flutter/material.dart';

import '../services/account_service.dart';
import '../services/backup_service.dart';
import 'backup_screen.dart';

/// Sign-up / sign-in for the app-level backup account (Item 2, C1).
///
/// Email + password only — no social login. After a successful
/// sign-in on an install with no local data, the server-backup
/// restore offer appears ([BackupService.maybeOfferRestore]):
/// that is the first-login-after-reinstall flow (C4).
class AccountScreen extends StatefulWidget {
  /// Gate mode (1.1.55): shown before entry until the user
  /// registers/logs in with email + password.
  final bool gateMode;
  final VoidCallback? onSignedIn;
  const AccountScreen({super.key, this.gateMode = false, this.onSignedIn});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _accounts = AccountService();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _signupMode = false;
  bool _busy = false;
  bool _signedIn = false;
  String _signedInEmail = '';
  String _error = '';
  String _info = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final signedIn = await _accounts.isSignedIn;
    final email = await _accounts.currentEmail;
    if (!mounted) return;
    setState(() {
      _signedIn = signedIn;
      _signedInEmail = email ?? '';
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (_signupMode && password != _confirm.text) {
      setState(() => _error = 'تکرار رمز با رمز یکی نیست.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _info = '';
    });
    try {
      final signedEmail = _signupMode
          ? await _accounts.signUp(email, password)
          : await _accounts.signIn(email, password);
      if (!mounted) return;
      setState(() {
        _info = _signupMode
            ? 'حساب ساخته شد — $signedEmail'
            : 'وارد شدید — $signedEmail';
      });
      await _refresh();
      if (widget.gateMode) widget.onSignedIn?.call();
      // First login after reinstall: offer the server restore
      // when this install has no local data yet (C4).
      final restore = await BackupService.maybeOfferRestore(context);
      if (restore && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const BackupScreen()),
        );
      }
    } on AccountException catch (e) {
      if (mounted) setState(() => _error = e.persianMessage);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'خطایی رخ داد — دوباره تلاش کنید.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    await _accounts.signOut();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _info = 'خارج شدید.';
    });
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !widget.gateMode,
          title: Text(widget.gateMode
              ? 'ثبت‌نام / ورود با ایمیل'
              : 'حساب پشتیبان'),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'با این حساب، داده‌هایتان (حساب‌ها، یادداشت‌ها، تنظیمات، لایسنس و…) به‌صورت رمزنگاری‌شده در بک‌اند ذخیره می‌شود تا بعد از نصب دوباره برگردد.',
                style: TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 8),
              const Text(
                'رمز شما روی سرور فقط به‌صورت هش‌شده نگه داشته می‌شود و پشتیبان با همین رمز روی گوشی رمزنگاری می‌شود؛ سرور نمی‌تواند آن را بخواند.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
              const SizedBox(height: 16),
              if (_signedIn) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('وارد شده‌اید: $_signedInEmail'),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const BackupScreen()),
                          ),
                          child: const Text('پشتیبان‌گیری و بازیابی'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _busy ? null : _signOut,
                          child: const Text('خروج از حساب'),
                        ),
                      ],
                    ),
                  ),
                ),
              ] else ...[
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('ورود')),
                    ButtonSegment(value: true, label: Text('ثبت‌نام')),
                  ],
                  selected: {_signupMode},
                  onSelectionChanged: (s) => setState(() {
                    _signupMode = s.first;
                    _error = '';
                  }),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'ایمیل',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'رمز (حداقل ۸ حرف)',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_signupMode) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _confirm,
                    obscureText: true,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'تکرار رمز',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy
                      ? 'صبر کنید…'
                      : _signupMode
                          ? 'ساخت حساب'
                          : 'ورود'),
                ),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(_error, style: const TextStyle(color: Colors.red)),
              ],
              if (_info.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(_info, style: const TextStyle(color: Colors.green)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
