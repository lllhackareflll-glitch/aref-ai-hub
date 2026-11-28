import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../models/account.dart';
import 'workspace_screen.dart';

/// Mission Control dashboard — Persian RTL, dark glass + gold.
/// Accounts start EMPTY: no hardcoded sample accounts are real accounts.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final api = ApiClient();
  List<AgentAccount> accounts = [];
  bool showGuide = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      accounts = await api.listAccounts();
    } catch (_) {
      accounts = []; // backend unreachable: show empty state, not fake data
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('AREF AI HUB — مرکز فرماندهی'),
          actions: [
            IconButton(
              icon: const Icon(Icons.help_outline),
              tooltip: 'راهنما',
              onPressed: () => setState(() => showGuide = !showGuide),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (showGuide)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'راهنما: ۱) یک حساب اضافه کنید ۲) روی آن بزنید تا فضای کاری '
                    'واقعی سرویس باز شود ۳) در همان صفحه وارد شوید ۴) دستور را '
                    'در همان حساب بدهید. Muse Meta API عمومی ندارد؛ ورود دستی است.',
                  ),
                ),
              ),
            const Text('حساب‌ها', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            if (accounts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('هنوز حسابی اضافه نشده است.'),
              ),
            for (final a in accounts)
              ListTile(
                title: Text(a.displayName),
                subtitle: Text('${a.providerSlug} • ${a.status} • ${a.region}'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => WorkspaceScreen(account: a)),
                ),
              ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            await api.createAccount('muse', 'Muse ${accounts.length + 1}');
            _load();
          },
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}
