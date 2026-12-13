import 'package:flutter/material.dart';
import 'loading_page.dart';

import '../screens/account_screen.dart';
import '../services/account_service.dart';

/// Email + password registration/login gate (1.1.55, user
/// order): every user registers with email + password before
/// entry and logs in with it when needed — both platforms.
/// Once signed in the session persists, so this only shows on
/// first entry / after sign-out.
class EmailAuthGate extends StatefulWidget {
  final Widget child;
  const EmailAuthGate({super.key, required this.child});

  @override
  State<EmailAuthGate> createState() => _EmailAuthGateState();
}

class _EmailAuthGateState extends State<EmailAuthGate> {
  bool? _signedIn;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    var signedIn = false;
    try {
      signedIn = await AccountService().isSignedIn;
    } catch (_) {}
    if (mounted) setState(() => _signedIn = signedIn);
  }

  @override
  Widget build(BuildContext context) {
    if (_signedIn == null) {
      return const Scaffold(
        body: Center(child: TurkLoading()),
      );
    }
    if (_signedIn!) return widget.child;
    return AccountScreen(
      gateMode: true,
      onSignedIn: () {
        if (mounted) setState(() => _signedIn = true);
      },
    );
  }
}
