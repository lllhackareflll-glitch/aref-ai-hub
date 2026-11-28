import 'package:flutter/material.dart';
import '../models/account.dart';

/// Account list — tap an account to open its own workspace.
class AccountsScreen extends StatelessWidget {
  final List<AgentAccount> accounts;
  final void Function(AgentAccount) onOpen;
  const AccountsScreen({super.key, required this.accounts, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: ListView(
        children: [
          for (final a in accounts)
            ListTile(
              title: Text(a.displayName),
              subtitle: Text('${a.providerSlug} • ${a.status}'),
              onTap: () => onOpen(a),
            ),
        ],
      ),
    );
  }
}
