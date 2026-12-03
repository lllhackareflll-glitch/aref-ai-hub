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
import 'device_id_service.dart';
import 'notification_service.dart';
import 'reminder_service.dart';
import 'safe_decode.dart';
import 'settings_service.dart';

/// Result of importing one section (finding 59): how many
/// entries landed, how many were skipped, and why — so the
/// summary dialog can report partial success instead of a bare
/// bool.
class ImportResult {
  final int imported;
  final int skipped;
  final List<String> reasons;
  const ImportResult({
    this.imported = 0,
    this.skipped = 0,
    this.reasons = const [],
  });

  ImportResult operator +(ImportResult other) => ImportResult(
        imported: imported + other.imported,
        skipped: skipped + other.skipped,
        reasons: [...reasons, ...other.reasons],
      );
}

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
  // Vault + licence keys (finding 57/58): only ever written into
  // a backup when the user explicitly opts in, and only ever read
  // back when the user checks the box (licence: only when the
  // file's device id matches this device).
  static const _vaultKey = 'turkbot_vault';
  static const _licenseKey = 'turkbot_license_key';

  /// `updatedAt` of a stored entry map, when the entry carries
  /// one (finding 57b). Entries written by this app version do
  /// not carry one yet — then the merge keeps the local entry.
  static DateTime? _updatedAt(Map<String, dynamic> e) {
    final raw = e['updated_at'] ?? e['updatedAt'];
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }

  /// Merge decision for one id collision (finding 57b): the
  /// imported entry wins ONLY when it carries a later updatedAt
  /// than the local one. Otherwise the local entry stays — a
  /// newer local entry is never overwritten by an older import.
  static bool _importedIsNewer(
      Map<String, dynamic> local, Map<String, dynamic> incoming) {
    final localAt = _updatedAt(local);
    final inAt = _updatedAt(incoming);
    if (inAt == null) return false;
    if (localAt == null) return true;
    return inAt.isAfter(localAt);
  }

  /// Gather everything into one JSON file the user saves.
  /// Returns true when the file was saved.
  ///
  /// Finding 58: the vault (API keys) + licence are included
  /// ONLY when the user explicitly checks the opt-in box
  /// (default UNCHECKED). When unchecked the action is labelled
  /// "پشتیبان (بدون کیف پول و لایسنس)".
  static Future<bool> exportToFile(BuildContext context) async {
    try {
      bool includeSensitive = false;
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('پشتیبان‌گیری'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'حساب‌ها، کنفرانس‌ها، دپارتمان‌ها، یادآورها، گفت‌وگوها و تنظیمات ذخیره می‌شوند.',
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    title: const Text(
                        'شامل اطلاعات حساس — فقط روی دستگاه خودتان نگه دارید'),
                    subtitle: const Text(
                        'کلیدهای API صندوق و لایسنس. لایسنس فقط روی همین دستگاه کار می‌کند.'),
                    value: includeSensitive,
                    onChanged: (v) => setDialogState(
                        () => includeSensitive = v ?? false),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('لغو'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(includeSensitive
                      ? 'پشتیبان (با اطلاعات حساس)'
                      : 'پشتیبان (بدون کیف پول و لایسنس)'),
                ),
              ],
            ),
          ),
        ),
      );
      if (go != true) return false;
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
        // dialog above — and the license is device-bound and NEVER
        // transfers to another device (its device id is stored
        // alongside, so import can check it).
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
      if (includeSensitive) {
        data['device_id'] = await DeviceIdService.getDeviceId();
        data['vault'] = await _readRaw(_vaultKey);
        data['license'] = await _storage.read(key: _licenseKey);
      }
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
        await _notifyBackup(true);
        return true;
      }
      if (kIsWeb) {
        // On web the download is triggered from the bytes above
        // and no path is returned.
        _snack(context, 'پشتیبان ذخیره شد.');
        await _notifyBackup(true);
        return true;
      }
      _snack(context, 'ذخیره لغو شد.');
      return false;
    } catch (_) {
      _snack(context, 'ذخیره پشتیبان ناموفق بود.');
      await _notifyBackup(false);
      return false;
    }
  }

  /// Item 5: backup done / failed as an in-app notification
  /// (accountId 'backup', so it stays until read — it is not a
  /// 1-minute system entry) + its Android OS mirror. A
  /// user-cancelled save is NOT a failure and does not notify.
  /// Never throws.
  static Future<void> _notifyBackup(bool ok) async {
    try {
      await NotificationService().add(
        AppNotification(
          id: newId('backup-notif'),
          accountId: 'backup',
          accountName: 'پشتیبان',
          body: ok
              ? 'پشتیبان‌گیری کامل شد — فایل پشتیبان ذخیره شد.'
              : 'پشتیبان‌گیری ناموفق بود — دوباره تلاش کنید.',
          createdAt: DateTime.now(),
        ),
        targetType: 'backup',
      );
    } catch (_) {}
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
      // Finding 57a: choose WHAT to import and HOW, before
      // anything is written. Vault + licence are excluded by
      // default (finding 57c) — the licence is imported only
      // when checked AND the file's device id matches this
      // device.
      final hasVault = decoded['vault'] != null;
      final hasLicense = decoded['license'] is String &&
          (decoded['license'] as String).isNotEmpty;
      final options = await _showImportOptions(
        context,
        hasVault: hasVault,
        hasLicense: hasLicense,
      );
      if (options == null) return false;
      final replace = options.mergeOrReplace == 'replace';
      ImportResult total = const ImportResult();
      var settingsApplied = false;
      if (options.importAccounts) {
        total += await _importAccounts(decoded['accounts'],
            replace: replace);
      }
      if (options.importConferences) {
        total += await _importConferences(decoded['conferences'],
            replace: replace);
      }
      if (options.importDepartments) {
        total += await _importDepartments(decoded['departments'],
            replace: replace);
      }
      if (options.importReminders) {
        total += await _importReminders(decoded['reminders'],
            replace: replace);
      }
      // Threads / extensions / geo / proxy are not secrets and
      // follow the accounts choice (they belong to the accounts).
      if (options.importAccounts) {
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
        var extra = 0;
        if (threadsIn) extra++;
        if (extensionsIn) extra++;
        if (geoIn) extra++;
        if (proxyIn) extra++;
        total += ImportResult(imported: extra);
      }
      if (options.importSettings) {
        final settingsMap = decoded['settings'];
        if (settingsMap is Map<String, dynamic>) {
          await _importSettings(settingsMap);
          settingsApplied = true;
          total += const ImportResult(imported: 1);
        }
      }
      // Finding 57c: vault + licence are never imported silently.
      var vaultImported = false;
      var licenseNote = '';
      if (options.importVault && hasVault) {
        vaultImported = await _importRawValue(_vaultKey, decoded['vault']);
        if (vaultImported) {
          total += const ImportResult(imported: 1);
        }
      }
      if (options.importLicense && hasLicense) {
        final fileDeviceId = (decoded['device_id'] ?? '').toString();
        final thisDeviceId = await DeviceIdService.getDeviceId();
        if (fileDeviceId.isNotEmpty && fileDeviceId == thisDeviceId) {
          await _storage.write(
              key: _licenseKey,
              value: decoded['license'] as String);
          total += const ImportResult(imported: 1);
          licenseNote = '\nلایسنس وارد شد (مخصوص همین دستگاه).';
        } else {
          total += const ImportResult(
            skipped: 1,
            reasons: ['لایسنس برای دستگاه دیگری صادر شده — وارد نشد'],
          );
          licenseNote =
              '\nلایسنس وارد نشد: برای دستگاه دیگری صادر شده است.';
        }
      }
      if (!context.mounted) return total.imported > 0;
      // Finding 59: summary dialog with imported/skipped counts
      // and per-entry reasons; partial success is reported, and
      // 0 imports is a failure.
      final reasons = total.reasons.take(5).toList();
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('وارد کردن پشتیبان'),
          content: Text(
            '${total.imported} وارد شد، ${total.skipped} رد شد'
            '${total.skipped > 0 ? ' (خراب یا تکراری)' : ''}.'
            '${settingsApplied ? '\nتنظیمات هم اعمال شد.' : ''}'
            '${vaultImported ? '\nصندوق (کلیدهای API) وارد شد.' : ''}'
            '$licenseNote'
            '${reasons.isNotEmpty ? '\n${reasons.join('\n')}' : ''}'
            '${(!vaultImported && licenseNote.isEmpty) ? '\nوارد نشد: کلیدهای API (صندوق) و لایسنس — مگر اینکه خودتان تیکشان را زده باشید؛ لایسنس مخصوص همین دستگاه است و منتقل نمی‌شود.' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('باشه'),
            ),
          ],
        ),
      );
      return total.imported > 0;
    } catch (_) {
      _snack(context, 'فایل پشتیبان معتبر نیست.');
      return false;
    }
  }

  /// Finding 57a: what to import + merge-vs-replace, chosen up
  /// front. Vault + licence are unchecked by default and labelled
  /// as sensitive.
  static Future<_ImportOptions?> _showImportOptions(
    BuildContext context, {
    required bool hasVault,
    required bool hasLicense,
  }) async {
    var accounts = true;
    var conferences = true;
    var departments = true;
    var reminders = true;
    var settings = true;
    var mergeOrReplace = 'merge';
    var vault = false;
    var license = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('وارد کردن پشتیبان'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CheckboxListTile(
                    title: const Text('حساب‌ها'),
                    value: accounts,
                    onChanged: (v) => setDialogState(
                        () => accounts = v ?? false),
                  ),
                  CheckboxListTile(
                    title: const Text('کنفرانس‌ها'),
                    value: conferences,
                    onChanged: (v) => setDialogState(
                        () => conferences = v ?? false),
                  ),
                  CheckboxListTile(
                    title: const Text('دپارتمان‌ها'),
                    value: departments,
                    onChanged: (v) => setDialogState(
                        () => departments = v ?? false),
                  ),
                  CheckboxListTile(
                    title: const Text('یادآورها'),
                    value: reminders,
                    onChanged: (v) => setDialogState(
                        () => reminders = v ?? false),
                  ),
                  CheckboxListTile(
                    title: const Text('تنظیمات'),
                    value: settings,
                    onChanged: (v) => setDialogState(
                        () => settings = v ?? false),
                  ),
                  const Divider(),
                  RadioListTile<String>(
                    title: const Text(
                        'ادغام — موارد تکراری با نسخه جدیدتر جایگزین می‌شوند'),
                    value: 'merge',
                    groupValue: mergeOrReplace,
                    onChanged: (v) => setDialogState(
                        () => mergeOrReplace = v ?? 'merge'),
                  ),
                  RadioListTile<String>(
                    title: const Text(
                        'جایگزینی — داده‌های فعلی این بخش‌ها پاک و با فایل جایگزین می‌شود'),
                    value: 'replace',
                    groupValue: mergeOrReplace,
                    onChanged: (v) => setDialogState(
                        () => mergeOrReplace = v ?? 'merge'),
                  ),
                  const Divider(),
                  const Text(
                    'صندوق و لایسنس به‌صورت پیش‌فرض وارد نمی‌شوند. لایسنس فقط وقتی وارد می‌شود که تیکش را بزنید و فایل مخصوص همین دستگاه باشد.',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                  CheckboxListTile(
                    title: Text(hasVault
                        ? 'صندوق (کلیدهای API)'
                        : 'صندوق (کلیدهای API) — در فایل نیست'),
                    value: vault,
                    onChanged: hasVault
                        ? (v) => setDialogState(
                            () => vault = v ?? false)
                        : null,
                  ),
                  CheckboxListTile(
                    title: Text(hasLicense
                        ? 'لایسنس (فقط همین دستگاه)'
                        : 'لایسنس — در فایل نیست'),
                    value: license,
                    onChanged: hasLicense
                        ? (v) => setDialogState(
                            () => license = v ?? false)
                        : null,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('لغو'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('وارد کردن'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return null;
    return _ImportOptions(
      importAccounts: accounts,
      importConferences: conferences,
      importDepartments: departments,
      importReminders: reminders,
      importSettings: settings,
      mergeOrReplace: mergeOrReplace,
      importVault: vault,
      importLicense: license,
    );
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
        'auto_send_to_members': s.autoSendToMembers,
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
      autoSendToMembers:
          boolean('auto_send_to_members', current.autoSendToMembers),
      clearSidebarImage:
          !(sidebarImage is String && sidebarImage.isNotEmpty),
      clearDefaultModel:
          !(defaultModel is String && defaultModel.isNotEmpty),
    );
    final ok = await AppSettingsStore().save(next);
    if (!ok) throw Exception('ذخیره تنظیمات انجام نشد');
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

  static Future<ImportResult> _importAccounts(dynamic rawList,
      {bool replace = false}) async {
    if (rawList is! List) return const ImportResult();
    var stored = await _storage.read(key: _accountsKey);
    var existing = replace ? <Map<String, dynamic>>[] : _readStoredList(stored ?? '');
    var imported = 0;
    var skipped = 0;
    final reasons = <String>[];
    final indexById = <String, int>{};
    for (var i = 0; i < existing.length; i++) {
      final id = existing[i]['id'] as String?;
      if (id != null) indexById[id] = i;
    }
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) {
          skipped++;
          reasons.add('یک ورودی خراب رد شد (حساب).');
          continue;
        }
        final account = AgentAccount.fromJson(e);
        if (account.id.isEmpty) {
          skipped++;
          reasons.add('حساب بدون شناسه رد شد.');
          continue;
        }
        final at = indexById[account.id];
        if (at != null) {
          // Merge by id (finding 57b): replace only when the
          // imported entry is newer; never overwrite a newer
          // local entry with an older import.
          if (_importedIsNewer(existing[at], e)) {
            existing[at] = account.toJson();
            imported++;
          } else {
            skipped++;
          }
          continue;
        }
        existing.add(account.toJson());
        indexById[account.id] = existing.length - 1;
        imported++;
      } catch (_) {
        skipped++;
        reasons.add('یک ورودی خراب رد شد (حساب).');
      }
    }
    if (imported > 0 || replace) {
      await _storage.write(key: _accountsKey, value: jsonEncode(existing));
    }
    return ImportResult(
      imported: imported,
      skipped: skipped,
      reasons: reasons.take(3).toList(),
    );
  }

  static Future<ImportResult> _importConferences(dynamic rawList,
      {bool replace = false}) async {
    if (rawList is! List) return const ImportResult();
    var existing = <ConferenceRoom>[];
    if (!replace) {
      final stored = await _storage.read(key: _conferencesKey);
      if (stored != null && stored.isNotEmpty) {
        try {
          existing = ConferenceRoom.decodeList(stored);
        } catch (_) {
          existing = [];
        }
      }
    }
    var imported = 0;
    var skipped = 0;
    final reasons = <String>[];
    final indexById = <String, int>{};
    for (var i = 0; i < existing.length; i++) {
      indexById[existing[i].id] = i;
    }
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) {
          skipped++;
          reasons.add('یک ورودی خراب رد شد (کنفرانس).');
          continue;
        }
        final room = ConferenceRoom.fromJson(e);
        if (room.id.isEmpty) {
          skipped++;
          reasons.add('کنفرانس بدون شناسه رد شد.');
          continue;
        }
        final at = indexById[room.id];
        if (at != null) {
          final localMap = existing[at].toJson();
          if (_importedIsNewer(localMap, e)) {
            existing[at] = room;
            imported++;
          } else {
            skipped++;
          }
          continue;
        }
        existing.add(room);
        indexById[room.id] = existing.length - 1;
        imported++;
      } catch (_) {
        skipped++;
        reasons.add('یک ورودی خراب رد شد (کنفرانس).');
      }
    }
    if (imported > 0 || replace) {
      await _storage.write(
        key: _conferencesKey,
        value: ConferenceRoom.encodeList(existing),
      );
    }
    return ImportResult(
      imported: imported,
      skipped: skipped,
      reasons: reasons.take(3).toList(),
    );
  }

  static Future<ImportResult> _importDepartments(dynamic rawList,
      {bool replace = false}) async {
    if (rawList is! List) return const ImportResult();
    final stored = await _storage.read(key: _departmentsKey);
    var existing = replace ? <Map<String, dynamic>>[] : _readStoredList(stored ?? '');
    var imported = 0;
    var skipped = 0;
    final reasons = <String>[];
    final indexById = <String, int>{};
    for (var i = 0; i < existing.length; i++) {
      final id = existing[i]['id'] as String?;
      if (id != null) indexById[id] = i;
    }
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) {
          skipped++;
          reasons.add('یک ورودی خراب رد شد (دپارتمان).');
          continue;
        }
        final id = e['id'] as String?;
        final name = e['name'] as String?;
        if (id == null || id.isEmpty) {
          skipped++;
          reasons.add('دپارتمان بدون شناسه رد شد.');
          continue;
        }
        if (name == null || name.trim().isEmpty) {
          skipped++;
          reasons.add('دپارتمان بدون نام رد شد.');
          continue;
        }
        final at = indexById[id];
        if (at != null) {
          if (_importedIsNewer(existing[at], e)) {
            existing[at] = {
              'id': id,
              'name': name,
              'color': (e['color'] as num?)?.toInt() ?? 0xFF8B5CF6,
            };
            imported++;
          } else {
            skipped++;
          }
          continue;
        }
        existing.add({
          'id': id,
          'name': name,
          'color': (e['color'] as num?)?.toInt() ?? 0xFF8B5CF6,
        });
        indexById[id] = existing.length - 1;
        imported++;
      } catch (_) {
        skipped++;
        reasons.add('یک ورودی خراب رد شد (دپارتمان).');
      }
    }
    if (imported > 0 || replace) {
      await _storage.write(
          key: _departmentsKey, value: jsonEncode(existing));
    }
    return ImportResult(
      imported: imported,
      skipped: skipped,
      reasons: reasons.take(3).toList(),
    );
  }

  static Future<ImportResult> _importReminders(dynamic rawList,
      {bool replace = false}) async {
    if (rawList is! List) return const ImportResult();
    final stored = await _storage.read(key: _remindersKey);
    var existing = replace ? <Map<String, dynamic>>[] : _readStoredList(stored ?? '');
    var imported = 0;
    var skipped = 0;
    final reasons = <String>[];
    final indexById = <String, int>{};
    for (var i = 0; i < existing.length; i++) {
      final id = existing[i]['id'] as String?;
      if (id != null) indexById[id] = i;
    }
    for (final e in rawList) {
      try {
        if (e is! Map<String, dynamic>) {
          skipped++;
          reasons.add('یک ورودی خراب رد شد (یادآور).');
          continue;
        }
        final id = e['id'] as String?;
        final title = e['title'] as String?;
        if (id == null || id.isEmpty) {
          skipped++;
          reasons.add('یادآور بدون شناسه رد شد.');
          continue;
        }
        if (title == null || title.trim().isEmpty) {
          skipped++;
          reasons.add('یادآور بدون عنوان رد شد.');
          continue;
        }
        final entry = {
          'id': id,
          'title': title,
          'message': (e['message'] as String?) ?? '',
          'agent_id': e['agent_id'] as String?,
          'time': (e['time'] as String?) ??
              DateTime.now().toIso8601String(),
          'done': (e['done'] as bool?) ?? false,
        };
        final at = indexById[id];
        if (at != null) {
          if (_importedIsNewer(existing[at], e)) {
            existing[at] = entry;
            imported++;
          } else {
            skipped++;
          }
          continue;
        }
        existing.add(entry);
        indexById[id] = existing.length - 1;
        imported++;
      } catch (_) {
        skipped++;
        reasons.add('یک ورودی خراب رد شد (یادآور).');
      }
    }
    if (imported > 0 || replace) {
      await _storage.write(key: _remindersKey, value: jsonEncode(existing));
    }
    return ImportResult(
      imported: imported,
      skipped: skipped,
      reasons: reasons.take(3).toList(),
    );
  }
}

/// Finding 57a: the user's import choices, picked up front.
/// Top-level (not inside ImportExportService): Dart does not allow
/// a class declaration inside another class.
class _ImportOptions {
  final bool importAccounts;
  final bool importConferences;
  final bool importDepartments;
  final bool importReminders;
  final bool importSettings;
  final String mergeOrReplace;
  final bool importVault;
  final bool importLicense;
  const _ImportOptions({
    required this.importAccounts,
    required this.importConferences,
    required this.importDepartments,
    required this.importReminders,
    required this.importSettings,
    required this.mergeOrReplace,
    required this.importVault,
    required this.importLicense,
  });
}
