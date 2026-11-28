import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../models/account.dart';

/// Backend client. Base URL is configurable; the app never embeds secrets.
///
/// On a real phone there is usually no backend server running, and the
/// default base URL (http://10.0.2.2:8000) only works inside an Android
/// emulator. So every call first tries the backend and, on ANY failure,
/// falls back to accounts stored locally on the device (encrypted
/// storage). That way adding an account always works, with or without
/// a server — previously the + button did nothing at all when the
/// backend was unreachable, because the exception escaped silently.
class ApiClient {
  final String baseUrl;
  static const _storage = FlutterSecureStorage();
  static const _accountsKey = 'aref_ai_hub_accounts';

  ApiClient({this.baseUrl = 'http://10.0.2.2:8000'});

  Future<List<AgentAccount>> listAccounts() async {
    try {
      final r = await http.get(Uri.parse('$baseUrl/accounts'));
      if (r.statusCode == 200) {
        final list = jsonDecode(r.body) as List;
        return list.map((e) => AgentAccount.fromJson(e)).toList();
      }
    } catch (_) {
      // No backend: fall through to local accounts.
    }
    return _listLocalAccounts();
  }

  Future<AgentAccount> createAccount(String provider, String name) async {
    try {
      final r = await http.post(
        Uri.parse('$baseUrl/accounts'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'provider_slug': provider, 'display_name': name}),
      );
      if (r.statusCode == 201) {
        return AgentAccount.fromJson(jsonDecode(r.body));
      }
    } catch (_) {
      // No backend: fall through to local save.
    }
    return _createLocalAccount(provider, name);
  }

  Future<List<AgentAccount>> _listLocalAccounts() async {
    final raw = await _storage.read(key: _accountsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => AgentAccount.fromJson(e)).toList();
  }

  Future<AgentAccount> _createLocalAccount(
      String provider, String name) async {
    final accounts = await _listLocalAccounts();
    final account = AgentAccount(
      id: 'local-${DateTime.now().millisecondsSinceEpoch}',
      providerSlug: provider,
      displayName: name,
      status: 'needs_login',
    );
    accounts.add(account);
    await _storage.write(
      key: _accountsKey,
      value: jsonEncode(accounts.map((a) => a.toJson()).toList()),
    );
    return account;
  }
}
