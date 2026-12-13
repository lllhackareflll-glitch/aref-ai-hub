import 'package:flutter/material.dart';
import 'loading_page.dart';
import 'package:flutter/services.dart';

import '../services/agent_lock_service.dart';
import '../services/biometric_service.dart';

/// Whole-app password gate (TurkBot 1.1.54, Android+Windows):
/// - First run (no app password yet): the user MUST create the
///   app password + a security question/answer before entering.
/// - Later launches: the app password is required.
/// - Forgotten password: answer the security question correctly
///   and immediately set a new password («بازیابی»).
class AppLockGate extends StatefulWidget {
  final Widget child;
  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

enum _Mode { loading, create, unlock, recover }

class _AppLockGateState extends State<AppLockGate> {
  final _lock = AgentLockService();
  _Mode _mode = _Mode.loading;
  String? _error;
  bool _busy = false;
  String? _question;
  bool _biometricAvailable = false;

  final _pin = TextEditingController();
  final _pin2 = TextEditingController();
  final _q = TextEditingController();
  final _a = TextEditingController();

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _pin.dispose();
    _pin2.dispose();
    _q.dispose();
    _a.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (AgentLockService.isUnlocked(AgentLockService.appLockId)) {
      if (mounted) setState(() => _mode = _Mode.unlock);
      return;
    }
    final has = await _lock.hasAppPassword();
    if (!has && await _lock.appPasswordSkipped()) {
      AgentLockService.markUnlocked(AgentLockService.appLockId);
      if (mounted) setState(() {});
      return;
    }
    if (!mounted) return;
    setState(() => _mode = has ? _Mode.unlock : _Mode.create);
    if (has) {
      final available = await BiometricService.isAvailable();
      if (mounted) {
        setState(() => _biometricAvailable = available);
        // 1.1.71: fingerprint prompt comes up AUTOMATICALLY
        // on entry when the device has it enabled.
        if (available) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_entered) _unlockWithBiometric();
          });
        }
      }
    }
  }

  Future<void> _unlockWithBiometric() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await BiometricService.authenticate();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        AgentLockService.markUnlocked(AgentLockService.appLockId);
      } else {
        _error = 'اثر انگشت تأیید نشد؛ رمز را وارد کن';
      }
    });
  }

  bool get _entered =>
      AgentLockService.isUnlocked(AgentLockService.appLockId);

  Future<void> _create() async {
    final pin = _pin.text.trim();
    if (!AgentLockService.isValidPin(pin)) {
      setState(() => _error = 'رمز برنامه باید ۴ رقم باشد');
      return;
    }
    if (pin != _pin2.text.trim()) {
      setState(() => _error = 'تکرار رمز با رمز یکی نیست');
      return;
    }
    if (_q.text.trim().isEmpty || _a.text.trim().isEmpty) {
      setState(
          () => _error = 'سؤال امنیتی و جوابش را کامل کن');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _lock.createAppPassword(pin,
          question: _q.text, answer: _a.text);
      if (mounted) setState(() => _busy = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'ثبت رمز انجام نشد؛ دوباره تلاش کن';
        });
      }
    }
  }

  Future<void> _unlock() async {
    final pin = _pin.text.trim();
    if (!AgentLockService.isValidPin(pin)) {
      setState(() => _error = 'رمز باید ۴ رقم باشد');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok =
        await _lock.verify(AgentLockService.appLockId, pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _error = 'رمز اشتباه است';
        _pin.clear();
      }
    });
  }

  Future<void> _openRecover() async {
    final q =
        await _lock.recoveryQuestion(AgentLockService.appLockId);
    if (!mounted) return;
    if (q == null) {
      setState(() =>
          _error = 'برای این رمز سؤال امنیتی ثبت نشده است');
      return;
    }
    setState(() {
      _question = q;
      _mode = _Mode.recover;
      _error = null;
      _pin.clear();
      _pin2.clear();
      _a.clear();
    });
  }

  Future<void> _recover() async {
    final pin = _pin.text.trim();
    if (!AgentLockService.isValidPin(pin)) {
      setState(() => _error = 'رمز جدید باید ۴ رقم باشد');
      return;
    }
    if (pin != _pin2.text.trim()) {
      setState(() => _error = 'تکرار رمز جدید با آن یکی نیست');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await _lock.recoverWithAnswer(
        AgentLockService.appLockId, _a.text, pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _error = 'جواب سؤال امنیتی درست نیست';
      }
    });
  }

  Widget _pinField(TextEditingController c, String label,
      {VoidCallback? onSubmit}) {
    return TextField(
      controller: c,
      keyboardType: TextInputType.number,
      obscureText: true,
      maxLength: 4,
      textAlign: TextAlign.center,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: label,
        counterText: '',
      ),
      onSubmitted: (_) => onSubmit?.call(),
      onChanged: (v) {
        // 1.1.71: 4 digits entered = unlock immediately,
        // no OK/ورود tap (unlock mode only).
        if (v.length == 4 && _mode == _Mode.unlock && !_busy) {
          _unlock();
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_entered) return widget.child;
    if (_mode == _Mode.loading) {
      return const Scaffold(
        body: Center(child: TurkLoading()),
      );
    }
    final creating = _mode == _Mode.create;
    final recovering = _mode == _Mode.recover;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.lock, size: 56),
                  const SizedBox(height: 12),
                  Text(
                    creating
                        ? 'ساخت رمز برنامه'
                        : recovering
                            ? 'بازیابی رمز برنامه'
                            : 'TurkBot قفل است',
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    creating
                        ? 'اگر می‌خواهی، رمز برنامه بساز؛ هر بار که برنامه را باز کنی همین رمز خواسته می‌شود. نمی‌خواهی؟ «رد شدن» را بزن — بعداً از تنظیمات هم می‌توانی رمز بگذاری.'
                        : recovering
                            ? 'به سؤال امنیتی جواب بده تا همان لحظه رمز جدید بگذاری.'
                            : 'برای ورود رمز برنامه را وارد کن',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  if (recovering) ...[
                    Text(_question ?? '',
                        textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _a,
                      decoration: const InputDecoration(
                        labelText: 'جواب سؤال امنیتی',
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _pinField(
                      _pin,
                      creating
                          ? 'رمز ۴ رقمی برنامه'
                          : recovering
                              ? 'رمز جدید ۴ رقمی'
                              : 'رمز برنامه',
                      onSubmit: creating
                          ? _create
                          : recovering
                              ? _recover
                              : _unlock),
                  if (creating || recovering) ...[
                    const SizedBox(height: 12),
                    _pinField(_pin2, 'تکرار رمز'),
                  ],
                  if (creating) ...[
                    const SizedBox(height: 16),
                    const Text(
                        'سؤال امنیتی برای وقتی رمز را فراموش کردی:'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _q,
                      decoration: const InputDecoration(
                        labelText: 'سؤال امنیتی',
                        hintText: 'مثلاً: شهر تولدم کجاست؟',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _a,
                      decoration: const InputDecoration(
                        labelText: 'جواب سؤال امنیتی',
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: const TextStyle(color: Colors.red),
                        textAlign: TextAlign.center),
                  ],
                  const SizedBox(height: 16),
                  if (creating || recovering)
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : creating
                              ? _create
                              : _recover,
                      child: Text(creating
                          ? 'ثبت رمز و ورود'
                          : 'بازیابی و ورود با رمز جدید'),
                    ),
                  if (creating) ...[
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              await _lock.skipAppPassword();
                              if (mounted) setState(() {});
                            },
                      child: const Text('رد شدن'),
                    ),
                  ],
                  if (!creating && !recovering && _biometricAvailable) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _unlockWithBiometric,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('ورود با اثر انگشت'),
                    ),
                  ],
                  if (!creating && !recovering)
                    TextButton(
                      onPressed: _busy ? null : _openRecover,
                      child: const Text('رمز را فراموش کرده‌ام'),
                    ),
                  if (recovering)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _mode = _Mode.unlock;
                                _error = null;
                              }),
                      child: const Text('برگشت به ورود با رمز'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
