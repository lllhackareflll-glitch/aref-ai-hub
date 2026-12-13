import 'package:flutter/material.dart';
import 'loading_page.dart';
import 'package:flutter/services.dart';

import '../services/agent_lock_service.dart';
import '../services/biometric_service.dart';

/// Wraps one agent's screen: if that agent has a PIN and it has
/// not been entered this session, show a 4-digit PIN pad instead
/// of the content. No PIN set = content shows immediately.
class AgentLockGate extends StatefulWidget {
  final String accountId;
  final String accountName;
  final Widget child;

  /// Called once content is unlocked (no PIN / PIN ok).
  /// 1.1.69 direct-entry skip must wait for this — never
  /// bypass the PIN.
  final VoidCallback? onUnlocked;

  const AgentLockGate({
    super.key,
    required this.accountId,
    required this.accountName,
    required this.child,
    this.onUnlocked,
  });

  @override
  State<AgentLockGate> createState() => _AgentLockGateState();
}

class _AgentLockGateState extends State<AgentLockGate> {
  final _lock = AgentLockService();
  final _controller = TextEditingController();
  bool? _needsPin;
  String? _error;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  bool _notifiedUnlocked = false;
  void _notifyUnlocked() {
    if (_notifiedUnlocked) return;
    _notifiedUnlocked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onUnlocked?.call();
    });
  }

  Future<void> _check() async {
    if (AgentLockService.isUnlocked(widget.accountId)) {
      if (mounted) setState(() => _needsPin = false);
      _notifyUnlocked();
      return;
    }
    final has = await _lock.hasPin(widget.accountId);
    if (mounted) setState(() => _needsPin = has);
    if (!has) {
      _notifyUnlocked();
    } else if (await BiometricService.isAvailable()) {
      // 1.1.71: fingerprint first, automatically on entry.
      final ok = await BiometricService.authenticate();
      if (ok && mounted) {
        AgentLockService.markUnlocked(widget.accountId);
        setState(() => _needsPin = false);
        _notifyUnlocked();
      }
    }
  }

  Future<void> _submit() async {
    final pin = _controller.text.trim();
    if (!AgentLockService.isValidPin(pin)) {
      setState(() => _error = 'رمز باید ۴ رقم باشد');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final ok = await _lock.verify(widget.accountId, pin);
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (ok) {
        _needsPin = false;
        _notifyUnlocked();
      } else {
        _error = 'رمز اشتباه است';
        _controller.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_needsPin == null) {
      return const Scaffold(
        body: Center(child: TurkLoading()),
      );
    }
    if (_needsPin == false) return widget.child;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock, size: 48),
                const SizedBox(height: 12),
                Text(
                  widget.accountName,
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text('برای ورود رمز ۴ رقمی را وارد کن'),
                const SizedBox(height: 16),
                TextField(
                  controller: _controller,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  decoration: InputDecoration(
                    labelText: 'رمز ۴ رقمی',
                    errorText: _error,
                    counterText: '',
                  ),
                  onSubmitted: (_) => _submit(),
                  onChanged: (v) {
                    if (v.length == 4 && !_checking) _submit();
                  },
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _checking
                      ? null
                      : () async {
                          final ok = await showLockRecoveryDialog(
                            context,
                            lockId: widget.accountId,
                            lockName: widget.accountName,
                          );
                          if (ok && mounted) {
                            setState(() => _needsPin = false);
                            _notifyUnlocked();
                          }
                        },
                  child: const Text('رمز را فراموش کرده‌ام'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dialog to set / change / remove one agent's PIN. Returns true
/// when something changed.
Future<bool> showAgentPinDialog(
  BuildContext context, {
  required String accountId,
  required String accountName,
}) async {
  final lock = AgentLockService();
  final hasPin = await lock.hasPin(accountId);
  if (!context.mounted) return false;
  final controller = TextEditingController();
  final questionController = TextEditingController();
  final answerController = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('قفل $accountName'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(hasPin
              ? 'برای این ایجنت رمز فعال است. رمز جدید بگذار یا قفل را بردار.'
              : 'یک رمز ۴ رقمی برای این ایجنت بگذار تا هر بار برای ورود خواسته شود.'),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 4,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'رمز ۴ رقمی',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          const Text(
              'سؤال امنیتی برای بازیابی رمز فراموش‌شده:'),
          const SizedBox(height: 8),
          TextField(
            controller: questionController,
            decoration: const InputDecoration(
              labelText: 'سؤال امنیتی',
              hintText: 'مثلاً: شهر تولدم کجاست؟',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: answerController,
            decoration: const InputDecoration(
              labelText: 'جواب سؤال امنیتی',
            ),
          ),
        ],
      ),
      actions: [
        if (hasPin)
          TextButton(
            onPressed: () => Navigator.pop(context, 'remove'),
            child: const Text('برداشتن قفل'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, controller.text.trim()),
          child: const Text('ثبت رمز'),
        ),
      ],
    ),
  );
  if (result == null) return false;
  if (result == 'remove') {
    await lock.removePin(accountId);
    return true;
  }
  if (!AgentLockService.isValidPin(result)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('رمز باید دقیقاً ۴ رقم باشد')),
      );
    }
    return false;
  }
  if (questionController.text.trim().isEmpty ||
      answerController.text.trim().isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'سؤال امنیتی و جوابش را هم کامل کن')),
      );
    }
    return false;
  }
  await lock.setPinWithRecovery(
    accountId,
    result,
    question: questionController.text,
    answer: answerController.text,
  );
  return true;
}

/// Forgotten-PIN recovery for any lock (agent/app/section):
/// shows the security question; a correct answer immediately
/// sets the new PIN. Returns true when recovered+unlocked.
Future<bool> showLockRecoveryDialog(
  BuildContext context, {
  required String lockId,
  required String lockName,
}) async {
  final lock = AgentLockService();
  final question = await lock.recoveryQuestion(lockId);
  if (!context.mounted) return false;
  if (question == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text(
              'برای این قفل سؤال امنیتی ثبت نشده است')),
    );
    return false;
  }
  final answerController = TextEditingController();
  final pinController = TextEditingController();
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('بازیابی رمز $lockName'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(question),
          const SizedBox(height: 12),
          TextField(
            controller: answerController,
            decoration: const InputDecoration(
              labelText: 'جواب سؤال امنیتی',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: pinController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 4,
            textAlign: TextAlign.center,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly
            ],
            decoration: const InputDecoration(
              labelText: 'رمز جدید ۴ رقمی',
              counterText: '',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: () async {
            final ok = await lock.recoverWithAnswer(
              lockId,
              answerController.text,
              pinController.text.trim(),
            );
            if (context.mounted) Navigator.pop(context, ok);
          },
          child: const Text('بازیابی'),
        ),
      ],
    ),
  );
  if (result != true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('جواب سؤال امنیتی درست نبود')),
    );
  }
  return result == true;
}

/// Ask for a section/app PIN before opening it. True when
/// there is no PIN, it was already unlocked this session, the
/// PIN was entered correctly, or recovery succeeded.
Future<bool> promptLockUnlock(
  BuildContext context, {
  required String lockId,
  required String lockName,
}) async {
  final lock = AgentLockService();
  if (AgentLockService.isUnlocked(lockId)) return true;
  if (!await lock.hasPin(lockId)) return true;
  // 1.1.71: fingerprint automatically first when enabled.
  if (await BiometricService.isAvailable() &&
      await BiometricService.authenticate()) {
    AgentLockService.markUnlocked(lockId);
    return true;
  }
  if (!context.mounted) return false;
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(lockName),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('برای ورود رمز ۴ رقمی این بخش را وارد کن'),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 4,
            textAlign: TextAlign.center,
            autofocus: true,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly
            ],
            decoration: const InputDecoration(
              labelText: 'رمز ۴ رقمی',
              counterText: '',
            ),
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
            onChanged: (v) {
              if (v.length == 4) Navigator.pop(context, v.trim());
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, '__recover__'),
          child: const Text('رمز را فراموش کرده‌ام'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('انصراف'),
        ),
      ],
    ),
  );
  if (result == null) return false;
  if (result == '__recover__') {
    if (!context.mounted) return false;
    return showLockRecoveryDialog(context,
        lockId: lockId, lockName: lockName);
  }
  final ok = await lock.verify(lockId, result);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('رمز اشتباه است')),
    );
  }
  return ok;
}
