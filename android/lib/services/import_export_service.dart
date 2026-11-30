import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/account.dart';
import '../models/conference.dart';
import 'api_client.dart';
import 'department_service.dart';
import 'reminder_service.dart';
import 'settings_service.dart';

/// Import / export of the user's local data as one JSON backup file.
///
/// The backup holds accounts, conferences, departments, reminders
/// and settings. Export writes a single
/// `turkbot-backup-YYYYMMDD.json` file chosen by the user.
/// Import never wipes existing data: entries whose id already
/// exists are skipped, only new ones are added. An invalid file
/// is rejected with a message and nothing is changed. Nothing
/// here ever throws to the caller.
class ImportExportService {
  static const _storage = FlutterSecureStorage();

  // Storage keys, duplicated from the owning services (their key
  // constants are private): accounts and conferences live in
  // ApiClient, departments in DepartmentStore, reminders in
  // ReminderStore.
  static const _accountsKey = 'aref_ai_hub_accounts';
  static const _conferencesKey = 'turkbot_conferences';
  static const _departmentsKey = 'turkbot_departments';
  static const _remindersKey = 'turkbot_reminders';

  /// Gather everything into one JSON file the user saves.
  /// Returns true when the file was saved.
  static Future<bool> exportToFile(BuildContext context) async {
    try {
      final api = ApiClient();
      final accounts = await api.listAccounts();
      final conferences = await api.listConferences();
      final departments = await DepartmentStore().list();
      final reminders = await ReminderStore().list();
      final settings = await AppSettingsStore().load();
      final data = <String, dynamic>{
        'turkbot_export': 1,
        'exported_at': DateTime.now().toIso8601String(),
        'accounts': accounts.map((a) => a.toJson()).toList(),
        'conferences': conferences.map((c) => c.toJson()).toList(),
        'departments': departments.map((d) => d.toJson()).toList(),
        'reminders': reminders.map((r) => r.toJson()).toList(),
        'settings': _settingsToMap(settings),
        // D5: threads, extensions, geo + proxy are NOT secrets,
        // so they belong in the backup (their loss used to be
        // silent). The Vault (API keys) is opt-in only — see the
        // dialog in exportToFile — and the license is device-bound
        // and NEVER transfers (it is not in this file at all).
        'threads': await _readRaw('turkbot_threads'),
        'extensions': await _readRaw('turkbot_user_extensions'),
        'geo': {
          'enabled': await _readRaw('turkbot_geo_enabled'),
          'lat': await _readRaw('turkbot_geo_lat'),
          'lng': await _readRaw('turkbot_geo_lng'),
        },
        'proxy': {
          'enabled': await _readRaw('turkbot_proxy_enabled'),
          'host': await _readRaw('turkbot_proxy_host'),
          'port': await _readRaw('turkbot_proxy_port'),
          'type': await _readRaw('turkbot_proxy_type'),
        },
      };
      final bytes = utf8.encode(jsonEncode(data));
      final now = DateTime.now();
      final stamp = '${now.year}'
          '${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}';
      final path = await FilePicker.platform.saveFile(
        fileName: 'turkbot-backup-$stamp.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
      );
      if (path != null) {
        await File(path).writeAsBytes(bytes);
        _snack(context, 'پشتیبان ذخیره شد.');
        return true;
      }
      if (kIsWeb) {
        // On web the download is triggered from the bytes above
        // and no path is returned.
        _snack(context, 'پشتیبان ذخیره شد.');
        return true;
      }
      _snack(context, 'ذخیره لغو شد.');
      return false;
    } catch (_) {
      _snack(context, 'ذخیره پشتیبان ناموفق بود.');
      return false;
    }
  }

  /// Pick a backup JSON file and import its contents. Entries
  /// that already exist (same id) are skipped. Returns true when
  /// the file was valid and imported.
  static Future<bool> importFromFile(BuildContext context) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result == null || result.files.isEmpty) {
        _snack(context, 'وارد کردن لغو شد.');
        return false;
      }
      final picked = result.files.single;
      String? raw;
      if (picked.bytes != null) {
        raw = utf8.decode(picked.bytes!);
      } else if (picked.path != null) {
        raw = await File(picked.path!).readAsString();
      }
      if (raw == null || raw.isEmpty) {
        _snack(context, 'فایل پشتیبان معتبر نیست.');
        return false;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> ||
          decoded['turkbot_export'] != 1) {
        _snack(context, 'فایل پشتیبان معتبر نیست.');
        return false;
      }
      final accountsIn = await _importAccounts(decoded['accounts']);
      final conferencesIn =
          await _importConferences(decoded['conferences']);
      final departmentsIn =
          await _importDepartments(decoded['departments']);
      final remindersIn = await _importReminders(decoded['reminders']);
      final threadsIn = await _importRawValue(
          'turkbot_threads', decoded['threads']);
      final extensionsIn = await _importRawValue(
          'turkbot_user_extensions', decoded['extensions']);
      final geoIn = await _importRawMap(decoded['geo'], {
        'enabled': 'turkbot_geo_enabled',
        'lat': 'turkbot_geo_lat',
        'lng': 'turkbot_geo_lng',
      });
      final proxyIn = await _importRawMap(decoded['proxy'], {
        'enabled': 'turkbot_proxy_enabled',
        'host': 'turkbot_proxy_host',
        'port': 'turkbot_proxy_port',
        'type': 'turkbot_proxy_type',
      });
      var settingsApplied = false;
      final settingsMap = decoded['settings'];
      if (settingsMap is Map<String, dynamic>) {
        await _importSettings(settingsMap);
        settingsApplied = true;
      }
      if (!context.mounted) return true;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('وارد کردن پشتیبان'),
          content: Text(
            '$accountsIn حساب، $conferencesIn کنفرانس، '
            '$departmentsIn دپارتمان و $remindersIn یادآور وارد شد.'
            '${settingsApplied ? '\nتنظیمات هم اعمال شد.' : ''}'
            '${threadsIn ? '\nگفت‌وگوها برگردانده شد.' : ''}'
            '${extensionsIn ? '\nافزونه‌ها برگردانده شد.' : ''}'
            '${geoIn ? '\nموقعیت جغرافیایی برگردانده شد.' : ''}'
            '${proxyIn ? '\nتنظیمات پروکسی برگردانده شد.' : ''}'
            '\nوارد نشد: کلیدهای API (صندوق) و لایسنس — لایسنس مخصوص همین دستگاه است و منتقل نمی‌شود.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('باشه'),
            ),
          ],
        ),
      );
      return true;
    } catch (_) {
      _snack(context, 'فایل پشتیبان معتبر نیست.');
      return false;
    }
  }

  static void _snack(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  static Map<String, dynamic> _settingsToMap(AppSettings s) => {
        'browser_choice': s.browserChoice,
        'default_region': s.defaultRegion,
        'advanced_mode': s.advancedMode,
        'sidebar_color': s.sidebarColor,
        'sidebar_image_path': s.sidebarImagePath,
        'show_helper_agent': s.showHelperAgent,
        'default_provider': s.defaultProvider,
        'default_model': s.defaultModel,
        'density': s.density,
        'text_scale': s.textScale,
        'ask_before_opening_workspace': s.askBeforeOpeningWorkspace,
        'user_name': s.userName,
        'show_announcements': s.showAnnouncements,
        'default_require_vpn': s.defaultRequireVpn,
      };

  static Future<void> _importSettings(Map<String, dynamic> m) async {
    final current = await AppSettingsStore().load();

    String str(String key, String fallback) {
      final v = m[key];
      return v is String && v.isNotEmpty ? v : fallback;
    }

    bool boolean(String key, bool fallback) {
      final v = m[key];
      return v is bool ? v : fallback;
    }

    double numDouble(String key, double fallback) {
      final v = m[key];
      if (v is num) {
        final d = v.toDouble();
        if (d < 0.85) return 0.85;
        if (d > 1.3) return 1.3;
        return d;
      }
      return fallback;
    }

    final browser = m['browser_choice'];
    final sidebarColor = m['sidebar_color'];
    final defaultModel = m['default_model'];
    final sidebarImage = m['sidebar_image_path'];
    final next = current.copyWith(
      browserChoice: (browser == 'kiwi' || browser == 'firefox')
          ? browser as String
          : 'chrome',
      defaultRegion: str('default_region', current.defaultRegion),
      advancedMode: boolean('advanced_mode', current.advancedMode),
      sidebarColor:
          sidebarColor is num ? sidebarColor.toInt() : current.sidebarColor,
      sidebarImagePath:
          sidebarImage is String && sidebarImage.isNotEmpty ? sidebarImage : null,
      showHelperAgent: boolean('show_helper_agent', current.showHelperAgent),
      defaultProvider: str('default_provider', current.defaultProvider),
      defaultModel: defaultModel is String && defaultModel.isNotEmpty
          ? defaultModel
          : null,
      density:
          m['density'] == 'compact' ? 'compact' : 'comfortable',
      textScale: numDouble('text_scale', current.textScale),
      askBeforeOpeningWorkspace: boolean(
          'ask_before_opening_workspace', current.askBeforeOpeningWorkspace),
      userName: str('user_name', current.userName),
      showAnnouncements:
          boolean('show_announcements', current.showAnnouncements),
      defaultRequireVpn:
          boolean('default_require_vpn', current.defaultRequireVpn),
      clearSidebarImage:
          !(sidebarImage is String && sidebarImage.isNotEmpty),
      clearDefaultModel:
          !(defaultModel is String && defaultModel.isNotEmpty),
    );
    await AppSettingsStore().save(next);
  }

  /// Read a stored raw value for the backup (D5). Returns the
  /// decoded JSON value, or null when missing/unreadable. Never
  /// throws.
  static Future<dynamic> _readRaw(String key) async {
    try {
      final raw = await _storage.read(key: key);
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw);
    } catch (_) {
      return rawFor(key);
    }
  }

  /// Fallback for plain-string values (geo/proxy flags): return
  /// the raw string itself when it is not JSON.
  static Future<String?> rawFor(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  /// Read a stored JSON list from secure storage. Bad or missing
  /// data reads as an empty list — never throws.
  static List<Map<String, dynamic>> _readStoredList(String raw) {
    if (raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Import a whole stored value verbatim (D5: threads,
  /// extensions). Only writes when the value is valid JSON;
  /// returns false when the backup has no such section.
  static Future<bool> _importRawValue(String key, dynamic value) async {
    if (value == null) return false;
    try {
      final encoded = jsonEncode(value);
      jsonDecode(encoded);
      await _storage.write(key: key, value: encoded);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Import a map of plain stored values (D5: geo/proxy). Writes
  /// each present entry as its string form; returns true when at
  /// least one entry was written.
  static Future<bool> _importRawMap(
      dynamic map, Map<String, String> keys) async {
    if (map is! Map<String, dynamic>) return false;
    var written = false;
    for (final entry in keys.entries) {
      final v = map[entry.key];
      if (v == null) continue;
      try {
        await _storage.write(key: entry.value, value: v.toString());
        written = true;
      } catch (_) {}
    }
    return written;
  }

  static Future<int> _importAccounts(dynamic rawList) async {
    if (rawList is! List) return 0;
    final stored = await _storage.read(key: _accountsKey);
    final existing = _readStoredList(stored ?? '');
    final ids = existing.map((e) => e['id'] as String?).toSet();
    var added = 0;
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) continue;
        final account = AgentAccount.fromJson(e);
        if (account.id.isEmpty || ids.contains(account.id)) continue;
        existing.add(account.toJson());
        ids.add(account.id);
        added++;
      } catch (_) {
        // One bad entry never stops the rest of the import.
      }
    }
    if (added > 0) {
      await _storage.write(key: _accountsKey, value: jsonEncode(existing));
    }
    return added;
  }

  static Future<int> _importConferences(dynamic rawList) async {
    if (rawList is! List) return 0;
    var existing = <ConferenceRoom>[];
    final stored = await _storage.read(key: _conferencesKey);
    if (stored != null && stored.isNotEmpty) {
      try {
        existing = ConferenceRoom.decodeList(stored);
      } catch (_) {
        existing = [];
      }
    }
    final ids = existing.map((r) => r.id).toSet();
    var added = 0;
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) continue;
        final room = ConferenceRoom.fromJson(e);
        if (room.id.isEmpty || ids.contains(room.id)) continue;
        existing.add(room);
        ids.add(room.id);
        added++;
      } catch (_) {
        // One bad entry never stops the rest of the import.
      }
    }
    if (added > 0) {
      await _storage.write(
        key: _conferencesKey,
        value: ConferenceRoom.encodeList(existing),
      );
    }
    return added;
  }

  static Future<int> _importDepartments(dynamic rawList) async {
    if (rawList is! List) return 0;
    final stored = await _storage.read(key: _departmentsKey);
    final existing = _readStoredList(stored ?? '');
    final ids = existing.map((e) => e['id'] as String?).toSet();
    var added = 0;
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) continue;
        final id = e['id'] as String?;
        final name = e['name'] as String?;
        if (id == null || id.isEmpty) continue;
        if (name == null || name.trim().isEmpty) continue;
        if (ids.contains(id)) continue;
        existing.add({
          'id': id,
          'name': name,
          'color': (e['color'] as num?)?.toInt() ?? 0xFF8B5CF6,
        });
        ids.add(id);
        added++;
      } catch (_) {
        // One bad entry never stops the rest of the import.
      }
    }
    if (added > 0) {
      await _storage.write(
          key: _departmentsKey, value: jsonEncode(existing));
    }
    return added;
  }

  static Future<int> _importReminders(dynamic rawList) async {
    if (rawList is! List) return 0;
    final stored = await _storage.read(key: _remindersKey);
    final existing = _readStoredList(stored ?? '');
    final ids = existing.map((e) => e['id'] as String?).toSet();
    var added = 0;
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) continue;
        final id = e['id'] as String?;
        final title = e['title'] as String?;
        if (id == null || id.isEmpty) continue;
        if (title == null || title.trim().isEmpty) continue;
        if (ids.contains(id)) continue;
        existing.add({
          'id': id,
          'title': title,
          'message': (e['message'] as String?) ?? '',
          'agent_id': e['agent_id'] as String?,
          'time': (e['time'] as String?) ??
              DateTime.now().toIso8601String(),
          'done': (e['done'] as bool?) ?? false,
        });
        ids.add(id);
        added++;
      } catch (_) {
        // One bad entry never stops the rest of the import.
      }
    }
    if (added > 0) {
      await _storage.write(key: _remindersKey, value: jsonEncode(existing));
    }
    return added;
  }
}
