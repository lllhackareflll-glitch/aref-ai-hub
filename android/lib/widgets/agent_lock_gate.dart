import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/agent_lock_service.dart';

/// Wraps one agent's screen: if that agent has a PIN and it has
/// not been entered this session, show a 4-digit PIN pad instead
/// of the content. No PIN set = content shows immediately.
class AgentLockGate extends StatefulWidget {
  final String accountId;
  final String accountName;
  final Widget child;

  const AgentLockGate({
    super.key,
    required this.accountId,
    required this.accountName,
    required this.child,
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

  Future<void> _check() async {
    if (AgentLockService.isUnlocked(widget.accountId)) {
      if (mounted) setState(() => _needsPin = false);
      return;
    }
    final has = await _lock.hasPin(widget.accountId);
    if (mounted) setState(() => _needsPin = has);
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
        body: Center(child: CircularProgressIndicator()),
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
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _checking ? null : _submit,
                  child: const Text('باز کردن قفل'),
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
  await lock.setPin(accountId, result);
  return true;
}
