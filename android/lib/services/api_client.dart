import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../models/account.dart';
import '../models/conference.dart';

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
  static const _conferencesKey = 'turkbot_conferences';

  ApiClient({this.baseUrl = 'http://10.0.2.2:8000'});

  Future<List<AgentAccount>> listAccounts() async {
    try {
      // 3s budget: the backend is local-or-absent. A stalled
      // connection must fall back to local accounts fast instead of
      // hanging every screen that lists accounts during its load.
      final r = await http
          .get(Uri.parse('$baseUrl/accounts'))
          .timeout(const Duration(seconds: 3));
      if (r.statusCode == 200) {
        final list = jsonDecode(r.body) as List;
        final out = <AgentAccount>[];
        for (final e in list) {
          try {
            if (e is Map) {
              out.add(
                  AgentAccount.fromJson(Map<String, dynamic>.from(e)));
            }
          } catch (_) {
            // One malformed backend entry must not kill the list.
          }
        }
        return out;
      }
    } catch (_) {
      // No backend: fall through to local accounts.
    }
    return _listLocalAccounts();
  }

  Future<AgentAccount> createAccount(String provider, String name,
      {String? websiteUrl,
      String? region,
      String browser = 'auto',
      bool requireVpn = false}) async {
    try {
      final r = await http
          .post(
            Uri.parse('$baseUrl/accounts'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'provider_slug': provider,
              'display_name': name,
              if (websiteUrl != null) 'website_url': websiteUrl,
              if (region != null) 'region': region,
              'require_vpn': requireVpn,
            }),
          )
          .timeout(const Duration(seconds: 3));
      if (r.statusCode == 201) {
        return AgentAccount.fromJson(jsonDecode(r.body));
      }
    } catch (_) {
      // No backend: fall through to local save.
    }
    return _createLocalAccount(provider, name,
        websiteUrl: websiteUrl,
        region: region,
        browser: browser,
        requireVpn: requireVpn);
  }

  Future<void> updateAccount(AgentAccount account) async {
    final accounts = await _listLocalAccounts();
    final i = accounts.indexWhere((a) => a.id == account.id);
    if (i >= 0) {
      accounts[i] = account;
      await _storage.write(
        key: _accountsKey,
        value: jsonEncode(accounts.map((a) => a.toJson()).toList()),
      );
    }
  }

  Future<void> deleteAccount(String id) async {
    try {
      // 3s budget: a stalled backend must not hold up the local
      // delete (the local delete below still runs on any failure).
      await http
          .delete(Uri.parse('$baseUrl/accounts/$id'))
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // No backend: local delete below still runs.
    }
    final accounts = await _listLocalAccounts();
    accounts.removeWhere((a) => a.id == id);
    await _storage.write(
      key: _accountsKey,
      value: jsonEncode(accounts.map((a) => a.toJson()).toList()),
    );
  }

  Future<List<AgentAccount>> _listLocalAccounts() async {
    final raw = await _storage.read(key: _accountsKey);
    if (raw == null || raw.isEmpty) return [];
    // A corrupt stored list (or one bad entry) must not poison
    // listAccounts() for every caller: skip bad entries, and
    // return [] if the whole list is unreadable.
    try {
      final list = jsonDecode(raw) as List;
      final out = <AgentAccount>[];
      for (final e in list) {
        try {
          if (e is Map) {
            out.add(AgentAccount.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt stored account is skipped, not fatal.
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  Future<AgentAccount> _createLocalAccount(
      String provider, String name,
      {String? websiteUrl,
      String? region,
      String browser = 'auto',
      bool requireVpn = false}) async {
    final accounts = await _listLocalAccounts();
    final account = AgentAccount(
      id: 'local-${DateTime.now().millisecondsSinceEpoch}',
      providerSlug: provider,
      displayName: name,
      status: 'needs_login',
      region: region ?? 'US-TX',
      websiteUrl: websiteUrl,
      browser: browser,
      requireVpn: requireVpn,
    );
    accounts.add(account);
    await _storage.write(
      key: _accountsKey,
      value: jsonEncode(accounts.map((a) => a.toJson()).toList()),
    );
    return account;
  }

  // Conferences live on the device, same as accounts: no backend needed.

  Future<List<ConferenceRoom>> listConferences() async {
    final raw = await _storage.read(key: _conferencesKey);
    if (raw == null || raw.isEmpty) return [];
    return ConferenceRoom.decodeList(raw);
  }

  Future<void> saveConference(ConferenceRoom room) async {
    final rooms = await listConferences();
    final i = rooms.indexWhere((r) => r.id == room.id);
    if (i >= 0) {
      rooms[i] = room;
    } else {
      rooms.add(room);
    }
    await _storage.write(
      key: _conferencesKey,
      value: ConferenceRoom.encodeList(rooms),
    );
  }

  Future<void> deleteConference(String id) async {
    final rooms = await listConferences();
    rooms.removeWhere((r) => r.id == id);
    await _storage.write(
      key: _conferencesKey,
      value: ConferenceRoom.encodeList(rooms),
    );
  }
}
