import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../models/account.dart';
import '../models/conference.dart';
import 'safe_decode.dart';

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
  /// Last-good backups (D2): written before every accounts /
  /// conferences write, read when the main blob is corrupt.
  static const _accountsBackupKey = 'aref_ai_hub_accounts.bak';
  static const _conferencesBackupKey = 'turkbot_conferences.bak';
  /// The emulator-only default base URL. When it is in use, no
  /// backend is configured on a real device — never spend 3s
  /// trying to reach it (L20/D4).
  static const _defaultBaseUrl = 'http://10.0.2.2:8000';

  ApiClient({this.baseUrl = _defaultBaseUrl});

  Future<List<AgentAccount>> listAccounts() async {
    // Local FIRST (L20): on a real device there is no backend at
    // the emulator default, so return local accounts immediately
    // instead of paying 3s on every load. Only when a backend URL
    // is explicitly configured do we attempt it — and then we
    // MERGE (D4: backend wins on id conflict) instead of letting
    // the backend list make local accounts vanish.
    final local = await _listLocalAccounts();
    if (baseUrl == _defaultBaseUrl) return local;
    try {
      // 3s budget: a stalled backend must not hold up the list.
      final r = await http
          .get(Uri.parse('$baseUrl/accounts'))
          .timeout(const Duration(seconds: 3));
      if (r.statusCode == 200) {
        final list = jsonDecode(r.body) as List;
        final byId = <String, AgentAccount>{
          for (final a in local) a.id: a,
        };
        for (final e in list) {
          try {
            if (e is Map) {
              final account =
                  AgentAccount.fromJson(Map<String, dynamic>.from(e));
              byId[account.id] = account;
            }
          } catch (_) {
            // One malformed backend entry must not kill the list.
          }
        }
        return byId.values.toList();
      }
    } catch (_) {
      // No backend: fall through to local accounts.
    }
    return local;
  }

  Future<AgentAccount> createAccount(String provider, String name,
      {String? websiteUrl,
      String? region,
      String browser = 'auto',
      bool requireVpn = false}) async {
    // No backend configured (emulator default): skip the 3s
    // dead-backend attempt entirely (L20).
    if (baseUrl != _defaultBaseUrl) {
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
    }
    return _createLocalAccount(provider, name,
        websiteUrl: websiteUrl,
        region: region,
        browser: browser,
        requireVpn: requireVpn);
  }

  /// Local-only update. Returns false (instead of silently doing
  /// nothing — D4) when no account with this id exists.
  Future<bool> updateAccount(AgentAccount account) async {
    final accounts = await _listLocalAccounts();
    final i = accounts.indexWhere((a) => a.id == account.id);
    if (i < 0) return false;
    accounts[i] = account;
    await _writeAccounts(accounts);
    return true;
  }

  /// Create-or-update by id: replaces the stored account with the
  /// same id, or appends it when it is missing. Used when a mark
  /// (e.g. "I logged in") must never be silently lost because the
  /// stored list and the in-memory object drifted apart — the user
  /// reported "وارد شدم اما ثبت نمیشه" (I logged in but it does
  /// not register): updateAccount returned false and the refresh
  /// that followed reverted the status to needs_login.
  Future<void> upsertAccount(AgentAccount account) async {
    final accounts = await _listLocalAccounts();
    final i = accounts.indexWhere((a) => a.id == account.id);
    if (i >= 0) {
      accounts[i] = account;
    } else {
      accounts.add(account);
    }
    await _writeAccounts(accounts);
  }

  Future<void> deleteAccount(String id) async {
    // No backend configured (emulator default): skip the 3s
    // dead-backend attempt entirely (L20).
    if (baseUrl != _defaultBaseUrl) {
      try {
        // 3s budget: a stalled backend must not hold up the local
        // delete (the local delete below still runs on any failure).
        await http
            .delete(Uri.parse('$baseUrl/accounts/$id'))
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        // No backend: local delete below still runs.
      }
    }
    final accounts = await _listLocalAccounts();
    accounts.removeWhere((a) => a.id == id);
    await _writeAccounts(accounts);
  }

  /// Atomic-ish write: keep the previous raw blob under the .bak
  /// key first, so a kill mid-write (or a corrupt read) can still
  /// be recovered instead of wiping the collection (D2).
  Future<void> _writeAccounts(List<AgentAccount> accounts) async {
    final previous = await _storage.read(key: _accountsKey);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _accountsBackupKey, value: previous);
    }
    await _storage.write(
      key: _accountsKey,
      value: jsonEncode(accounts.map((a) => a.toJson()).toList()),
    );
  }

  Future<void> _writeConferences(List<ConferenceRoom> rooms) async {
    final previous = await _storage.read(key: _conferencesKey);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _conferencesBackupKey, value: previous);
    }
    await _storage.write(
      key: _conferencesKey,
      value: ConferenceRoom.encodeList(rooms),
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
      // Whole blob unreadable: try the last-good backup (D2)
      // before giving up with [] (which the next write would
      // save over the file, deleting every account).
      try {
        final backup = await _storage.read(key: _accountsBackupKey);
        if (backup != null && backup.isNotEmpty) {
          final list = jsonDecode(backup) as List;
          final out = <AgentAccount>[];
          for (final e in list) {
            try {
              if (e is Map) {
                out.add(AgentAccount.fromJson(Map<String, dynamic>.from(e)));
              }
            } catch (_) {}
          }
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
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
      id: newId('local'),
      providerSlug: provider,
      displayName: name,
      status: 'needs_login',
      region: region ?? 'US-TX',
      websiteUrl: websiteUrl,
      browser: browser,
      requireVpn: requireVpn,
    );
    accounts.add(account);
    await _writeAccounts(accounts);
    return account;
  }

  // Conferences live on the device, same as accounts: no backend needed.

  Future<List<ConferenceRoom>> listConferences() async {
    final raw = await _storage.read(key: _conferencesKey);
    if (raw == null || raw.isEmpty) return [];
    final rooms = ConferenceRoom.decodeList(raw);
    // Empty decode of a non-empty blob means corruption (a real
    // empty list is stored as '[]'): try the last-good backup.
    if (rooms.isEmpty && raw.trim() != '[]') {
      final backup = await _storage.read(key: _conferencesBackupKey);
      if (backup != null && backup.isNotEmpty) {
        return ConferenceRoom.decodeList(backup);
      }
    }
    return rooms;
  }

  Future<void> saveConference(ConferenceRoom room) async {
    final rooms = await listConferences();
    final i = rooms.indexWhere((r) => r.id == room.id);
    if (i >= 0) {
      rooms[i] = room;
    } else {
      rooms.add(room);
    }
    await _writeConferences(rooms);
  }

  Future<void> deleteConference(String id) async {
    final rooms = await listConferences();
    rooms.removeWhere((r) => r.id == id);
    await _writeConferences(rooms);
  }
}
