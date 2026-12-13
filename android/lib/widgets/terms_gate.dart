import 'package:flutter/material.dart';
import 'loading_page.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Terms/rules acceptance (TurkBot 1.1.54): on the phone the
/// rules are accepted inside the app on first run — the same
/// «قبول قوانین» checkbox the Windows installer shows. The
/// continue button stays disabled until the checkbox is ticked.
/// Acceptance is stored per terms version, so a future rules
/// change can ask again.
class TermsGate extends StatefulWidget {
  final Widget child;
  const TermsGate({super.key, required this.child});

  static const termsVersion = '1.1.54';
  static const storageKey = 'turkbot_terms_accepted_$termsVersion';

  static const termsText = '''
قوانین استفاده از TurkBot

۱. این برنامه برای استفاده شخصی کاربر است و مسئولیت حساب‌ها، رمزها و اطلاعاتی که داخل برنامه وارد می‌کنید با خود شماست.
۲. رمز برنامه و رمز هر بخش را در جای امن نگه دارید. بازیابی رمز فقط با جواب درست سؤال امنیتی‌ای که خودتان تعیین کرده‌اید انجام می‌شود.
۳. استفاده از برنامه برای کارهای غیرقانونی، دسترسی بدون اجازه به حساب دیگران، یا آسیب رساندن به دیگران ممنوع است.
۴. سرویس‌های متصل (مثل تلگرام، واتساپ و سرویس‌های هوش مصنوعی) قوانین خودشان را دارند و استفاده از آن‌ها تابع قوانین همان سرویس‌هاست.
۵. برای کارکرد درست اعلان‌ها و ورود به حساب‌ها، برنامه ممکن است به اینترنت و مجوز اعلان نیاز داشته باشد.
۶. با ادامه، این قوانین را می‌پذیرید.

TurkBot 1.1.54''';

  @override
  State<TermsGate> createState() => _TermsGateState();
}

class _TermsGateState extends State<TermsGate> {
  static const _storage = FlutterSecureStorage();
  bool? _accepted; // null = still checking
  bool _checked = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    bool accepted = false;
    try {
      accepted = await _storage.read(key: TermsGate.storageKey) == 'true';
    } catch (_) {
      // Storage failure: show the terms again rather than
      // silently skipping acceptance.
      accepted = false;
    }
    if (mounted) setState(() => _accepted = accepted);
  }

  Future<void> _continue() async {
    if (!_checked || _busy) return;
    setState(() => _busy = true);
    try {
      await _storage.write(key: TermsGate.storageKey, value: 'true');
    } catch (_) {
      // Even if persisting fails, let the user in this session;
      // the terms will simply be shown again next launch.
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _accepted = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accepted = _accepted;
    if (accepted == null) {
      return const Scaffold(
        body: Center(child: TurkLoading()),
      );
    }
    if (accepted) return widget.child;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.gavel, size: 48),
              const SizedBox(height: 12),
              Text(
                'قوانین استفاده از TurkBot',
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade700),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const SingleChildScrollView(
                    child: Text(TermsGate.termsText),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                value: _checked,
                onChanged: (v) =>
                    setState(() => _checked = v ?? false),
                title: const Text('قبول قوانین'),
                subtitle:
                    const Text('قوانین بالا را خواندم و قبول دارم'),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _checked && !_busy ? _continue : null,
                child: const Text('ادامه'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
