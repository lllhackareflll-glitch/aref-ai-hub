import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../council/council_code_service.dart';
import '../council/council_settings.dart';
import 'account_service.dart';
import 'backup_client.dart';
import 'backup_crypto.dart';
import 'license_service.dart';

/// Cloud backup + restore (Item 2, C2–C4).
///
/// How it works, end to end:
///
/// 1. [collectPlaintext] reads every backed-up secure-storage key
///    verbatim (raw strings — the services re-read them on next
///    load, so no per-service restore API is needed) plus small
///    image files from the app documents directory (avatars, note
///    photos, sidebar/user images).
/// 2. The whole JSON is encrypted on-device with [BackupCrypto]
///    (PBKDF2-HMAC-SHA256 210k + AES-256-GCM, key from the account
///    password) and uploaded as one opaque blob. The server can
///    never read it.
/// 3. Restore downloads the blob, decrypts it with the same
///    password, and writes the keys + files back verbatim.
///
/// What restore does NOT do (honest limits, C5 — also shown in
/// [BackupScreen]):
/// - It restores account ENTRIES, not live logged-in web sessions:
///   provider cookies/sessions live in the WebView profiles and
///   may have expired; the user re-logs in inside each account's
///   workspace when a provider asks.
/// - Licence / council code are restored as stored strings and
///   re-validated locally; they only stay valid on the SAME device
///   (device-bound, by design) and only until their expiry.
/// - Files over the cap are skipped at backup time and listed in
///   [BackupResult.skippedFiles] / the stored `skipped_files`.
/// - After a restore the app should be restarted: services cache
///   values in memory, so a restart is the reliable way to show
///   the restored state everywhere.
class BackupException implements Exception {
  final String persianMessage;
  const BackupException(this.persianMessage);
  @override
  String toString() => persianMessage;
}

/// One image file in the app documents directory.
class BackupFileCandidate {
  final String name;
  final int sizeBytes;
  const BackupFileCandidate({required this.name, required this.sizeBytes});
}

class BackupFileSelection {
  final List<BackupFileCandidate> included;
  final List<BackupFileCandidate> skipped;
  const BackupFileSelection({required this.included, required this.skipped});
}

class BackupResult {
  final int sizeBytes;
  final String updatedAt;
  final List<BackupFileCandidate> skippedFiles;
  const BackupResult({
    required this.sizeBytes,
    required this.updatedAt,
    required this.skippedFiles,
  });
}

class RestoreSummary {
  /// Counts per section, e.g. accounts/notes/departments/.
  final Map<String, int> counts;
  final int filesRestored;
  final List<String> skippedFiles;
  final List<String> warnings;
  final bool licenceValid;
  final bool councilCodeValid;
  const RestoreSummary({
    required this.counts,
    required this.filesRestored,
    required this.skippedFiles,
    required this.warnings,
    required this.licenceValid,
    required this.councilCodeValid,
  });
}

class BackupService {
  static const _storage = FlutterSecureStorage();

  /// Total backup cap (plaintext JSON incl. base64 files). The
  /// server enforces the same 10 MiB on the encrypted blob.
  /// Configurable constant — raise it only together with the
  /// server's MAX_BACKUP_BYTES.
  static const int maxBackupBytes = 10 * 1024 * 1024;

  /// One image file may be at most 2 MiB (same as the avatar cap).
  static const int maxSingleFileBytes = 2 * 1024 * 1024;

  /// Envelope format written by [collectPlaintext].
  static const int backupFormat = 1;

  /// Image extensions collected from the documents directory.
  /// Anything else there (caches, temp files) is not user data.
  static const _imageExtensions = <String>{
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
  };

  // ------------------------------------------------------------------
  // Backed-up secure-storage keys — the full list, verified
  // against the owning services (C3). Raw values are copied
  // verbatim; the blob is encrypted client-side, so credentials
  // and API keys inside these values are never plaintext outside
  // the device + the encrypted blob.
  // ------------------------------------------------------------------
  // Accounts + conferences (ApiClient):
  //   aref_ai_hub_accounts — service logins (provider, name,
  //     profile key; the WebView login itself is NOT in here —
  //     sessions/cookies live in the browser profile, see C5).
  //   turkbot_conferences, turkbot_deleted_account_ids.
  // Departments: turkbot_departments.
  // Notes: turkbot_notes (photo paths point at files below).
  // Settings: turkbot_settings_blob (single blob) + the 14 legacy
  //   keys it replaced (kept as read fallback by SettingsService).
  // Licence: turkbot_license_key + turkbot_license_device_id
  //   (device-bound — valid only on the same device).
  // Council code: turkbot_council_code +
  //   turkbot_council_code_device_id (same device binding).
  // Council: turkbot_council_agents (custom agents),
  //   turkbot_council_sessions (history), turkbot_council_memory,
  //   turkbot_council_settings (backend URL, rounds, budget),
  //   turkbot_council_usage_date/_count (today's usage).
  // Council API keys (user's own keys, encrypted inside the blob):
  //   turkbot_council_api_key, turkbot_council_generic_api_key.
  // Vault (user API keys): turkbot_vault.
  // Threads / extensions / geo / proxy / reminders / activity /
  // notifications / published apps / announcement dismissal.
  // Device id: turkbot_device_id — restoring it keeps the
  //   licence/council-code device binding working after a
  //   reinstall on the SAME device.
  // Custom images (Item 4): turkbot_app_icons,
  //   turkbot_section_images. OS-notification prefs (Item 5):
  //   turkbot_os_notifications_enabled,
  //   turkbot_os_notif_permission_asked.
  static const List<String> backupKeys = <String>[
    'aref_ai_hub_accounts',
    'turkbot_conferences',
    'turkbot_departments',
    'turkbot_deleted_account_ids',
    'turkbot_notes',
    'turkbot_settings_blob',
    'turkbot_browser_choice',
    'turkbot_default_region',
    'turkbot_advanced_mode',
    'turkbot_sidebar_color',
    'turkbot_sidebar_image',
    'turkbot_show_helper_agent',
    'turkbot_default_provider',
    'turkbot_default_model',
    'turkbot_density',
    'turkbot_text_scale',
    'turkbot_ask_before_open',
    'turkbot_user_name',
    'turkbot_user_avatar',
    'turkbot_show_announcements',
    'turkbot_default_require_vpn',
    'turkbot_auto_send_to_members',
    'turkbot_license_key',
    'turkbot_license_device_id',
    'turkbot_council_code',
    'turkbot_council_code_device_id',
    'turkbot_council_agents',
    'turkbot_council_sessions',
    'turkbot_council_memory',
    'turkbot_council_settings',
    'turkbot_council_usage_date',
    'turkbot_council_usage_count',
    'turkbot_council_api_key',
    'turkbot_council_generic_api_key',
    'turkbot_vault',
    'turkbot_threads',
    'turkbot_thread_models',
    'turkbot_user_extensions',
    'turkbot_geo_enabled',
    'turkbot_geo_lat',
    'turkbot_geo_lng',
    'turkbot_proxy_enabled',
    'turkbot_proxy_host',
    'turkbot_proxy_port',
    'turkbot_proxy_type',
    'turkbot_reminders',
    'turkbot_activity',
    'turkbot_notifications',
    'turkbot_published',
    'turkbot_announcement_dismissed',
    'turkbot_device_id',
    // Item 4 (custom images) + Item 5 (OS-notification prefs):
    //   turkbot_app_icons (per-provider tile icons),
    //   turkbot_section_images (section card images),
    //   turkbot_os_notifications_enabled /
    //   turkbot_os_notif_permission_asked.
    'turkbot_app_icons',
    'turkbot_section_images',
    'turkbot_os_notifications_enabled',
    'turkbot_os_notif_permission_asked',
  ];

  /// Keys deliberately NOT backed up (and why):
  /// - `*.bak` / `*.tmp` keys: derived recovery copies of the main
  ///   keys above; the main key is authoritative and the .bak is
  ///   regenerated on the next save.
  /// - `turkbot_trial_*` + `turkbot_trial_active_cached`: the
  ///   daily 30-minute free plan is time-based; restoring it
  ///   across a reinstall would reset/extend the free plan.
  /// - `turkbot_announcement_cache(_at)`: re-fetchable remote
  ///   config, not user data.
  /// - `turkbot_backup_account_token` /
  ///   `turkbot_backup_account_email`: the backup session itself.
  ///   A fresh install must sign in again with the password;
  ///   restoring a session token would defeat that.
  static const List<String> excludedKeysNote = <String>[
    '*.bak / *.tmp (recovery copies)',
    'turkbot_trial_* (free-plan timers must not transfer)',
    'turkbot_announcement_cache(_at) (re-fetchable)',
    'turkbot_backup_account_token/email (sign in again)',
  ];

  /// Pure helper (unit-testable): pick files that fit in [budgetBytes].
  /// A file larger than the single-file cap, or that no longer fits
  /// in the remaining budget, is skipped — never silently cut.
  static BackupFileSelection selectFiles(
      List<BackupFileCandidate> candidates, int budgetBytes) {
    final included = <BackupFileCandidate>[];
    final skipped = <BackupFileCandidate>[];
    var remaining = budgetBytes;
    for (final c in candidates) {
      if (c.sizeBytes > maxSingleFileBytes || c.sizeBytes > remaining) {
        skipped.add(c);
      } else {
        included.add(c);
        remaining -= c.sizeBytes;
      }
    }
    return BackupFileSelection(included: included, skipped: skipped);
  }

  /// Lenient count of entries in a stored JSON value: a list's
  /// length, a map's key count, else 0. A corrupt value counts 0,
  /// never throws.
  static int countListEntries(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) return 0;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List) return decoded.length;
      if (decoded is Map) return decoded.length;
    } catch (_) {}
    return 0;
  }

  final AccountService _accounts;

  BackupService({AccountService? accounts})
      : _accounts = accounts ?? AccountService();

  Future<BackupClient> _client() async {
    final token = await _accounts.token;
    if (token == null || token.isEmpty) {
      throw const BackupException('اول وارد حساب پشتیبان شوید.');
    }
    final settings = await CouncilSettings.load();
    return BackupClient(baseUrl: settings.normalizedBaseUrl, token: token);
  }

  /// True when ANY backed-up key holds data — i.e. this install
  /// already has local state. Used by the first-login restore
  /// offer: only offer a server restore when this is false.
  Future<bool> hasLocalData() async {
    try {
      final values = await Future.wait(
        backupKeys.map((k) async {
          try {
            return await _storage.read(key: k);
          } catch (_) {
            return null;
          }
        }),
      );
      return values.any((v) => v != null && v.isNotEmpty);
    } catch (_) {
      return false;
    }
  }

  /// Builds the plaintext backup document (NOT encrypted yet).
  /// Files that do not fit are dropped and listed under
  /// `skipped_files` — the user is told exactly what was skipped.
  Future<Map<String, dynamic>> collectPlaintext() async {
    final keys = <String, dynamic>{};
    final values = await Future.wait(
      backupKeys.map((k) async {
        try {
          return await _storage.read(key: k);
        } catch (_) {
          return null;
        }
      }),
    );
    for (var i = 0; i < backupKeys.length; i++) {
      keys[backupKeys[i]] = values[i];
    }
    final doc = <String, dynamic>{
      'format': backupFormat,
      'app': 'turkbot',
      'exported_at': DateTime.now().toIso8601String(),
      'keys': keys,
      'files': <Map<String, dynamic>>[],
      'skipped_files': <String>[],
    };
    final keysOnlyBytes = utf8.encode(jsonEncode(doc)).length;
    if (keysOnlyBytes > maxBackupBytes) {
      throw const BackupException(
          'حجم داده‌ها بیشتر از ۱۰ مگابایت است؛ یادداشت‌ها را کم کنید و دوباره تلاش کنید.');
    }
    // Small image files from the documents directory (avatars,
    // note photos, sidebar/user images). The stored paths are
    // `<documents>/<basename>`; on Android that path is derived
    // from the package name, so it is the same after reinstall.
    var budget = maxBackupBytes - keysOnlyBytes;
    // Base64 inflates files by ~4/3; reserve for that.
    budget = budget * 3 ~/ 4;
    final candidates = <BackupFileCandidate>[];
    try {
      final dir = await getApplicationDocumentsDirectory();
      final entries = await Directory(dir.path).list().toList();
      for (final e in entries) {
        if (e is! File) continue;
        final name = e.path.split(Platform.pathSeparator).last;
        final ext = name.contains('.')
            ? name.split('.').last.toLowerCase()
            : '';
        if (!_imageExtensions.contains(ext)) continue;
        try {
          final size = await e.length();
          candidates.add(BackupFileCandidate(name: name, sizeBytes: size));
        } catch (_) {}
      }
    } catch (_) {
      // No documents dir / unreadable: backup continues without files.
    }
    candidates.sort((a, b) => a.name.compareTo(b.name));
    final selection = selectFiles(candidates, budget);
    final files = <Map<String, dynamic>>[];
    for (final c in selection.included) {
      try {
        final dir = await getApplicationDocumentsDirectory();
        final bytes = await File('${dir.path}${Platform.pathSeparator}${c.name}')
            .readAsBytes();
        files.add({'name': c.name, 'b64': base64Encode(bytes)});
      } catch (_) {
        // A file that vanished mid-backup is skipped, not fatal.
      }
    }
    doc['files'] = files;
    // Growable: the size check below may append to it.
    doc['skipped_files'] =
        selection.skipped.map((c) => c.name).toList();
    // Final size check on the real encoded document; if base64
    // pushed it over, drop the largest files until it fits.
    while (utf8.encode(jsonEncode(doc)).length > maxBackupBytes &&
        (doc['files'] as List).isNotEmpty) {
      final removed =
          (doc['files'] as List).removeLast() as Map<String, dynamic>;
      (doc['skipped_files'] as List<String>).add(
          (removed['name'] as String?) ?? 'فایل');
    }
    if (utf8.encode(jsonEncode(doc)).length > maxBackupBytes) {
      throw const BackupException(
          'حجم داده‌ها بیشتر از ۱۰ مگابایت است؛ یادداشت‌ها را کم کنید و دوباره تلاش کنید.');
    }
    return doc;
  }

  /// Encrypts the collected backup with [password] (the account
  /// password) and uploads it. Returns the server-reported size
  /// and the files skipped for the cap.
  Future<BackupResult> createBackup(String password) async {
    if (password.length < 8) {
      throw const BackupException('رمز حداقل ۸ حرف باشد.');
    }
    final doc = await collectPlaintext();
    final plainBytes = utf8.encode(jsonEncode(doc));
    final blobB64 =
        await BackupCrypto.encryptToBase64(password, plainBytes);
    final client = await _client();
    final uploaded = await client.upload(blobB64, version: backupFormat);
    final skipped = (doc['skipped_files'] as List)
        .map((e) => BackupFileCandidate(name: e.toString(), sizeBytes: 0))
        .toList(growable: false);
    return BackupResult(
      sizeBytes: uploaded.sizeBytes,
      updatedAt: uploaded.updatedAt,
      skippedFiles: skipped,
    );
  }

  /// Downloads the server backup, decrypts it with [password]
  /// and writes it back verbatim. Restore REPLACES the local
  /// value of every backed-up key (a key that was absent in the
  /// backup is deleted locally); keys outside the backup list
  /// are never touched. Returns a summary of what landed.
  Future<RestoreSummary> restoreFromServer(String password) async {
    if (password.length < 8) {
      throw const BackupException('رمز حداقل ۸ حرف باشد.');
    }
    final client = await _client();
    final downloaded = await client.download();
    final clear =
        await BackupCrypto.decryptFromBase64(password, downloaded.blobB64);
    Map<String, dynamic> doc;
    try {
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map<String, dynamic> || decoded['format'] != backupFormat) {
        throw const FormatException('unknown backup format');
      }
      doc = decoded;
    } catch (e) {
      if (e is BackupCryptoException) rethrow;
      throw const BackupException('پشتیبان خراب است و خوانده نمی‌شود.');
    }
    return _applyPlaintext(doc);
  }

  Future<RestoreSummary> _applyPlaintext(Map<String, dynamic> doc) async {
    final warnings = <String>[];
    final keys = doc['keys'];
    if (keys is Map) {
      for (final entry in keys.entries) {
        final key = entry.key.toString();
        // Allowlist only: a tampered/foreign backup must never
        // write an arbitrary secure-storage key.
        if (!backupKeys.contains(key)) continue;
        final value = entry.value;
        try {
          if (value == null) {
            await _storage.delete(key: key);
          } else if (value is String) {
            await _storage.write(key: key, value: value);
          } else {
            await _storage.write(key: key, value: jsonEncode(value));
          }
        } catch (_) {
          warnings.add('ذخیره $key ممکن نشد.');
        }
      }
    }
    var filesRestored = 0;
    final files = doc['files'];
    if (files is List) {
      Directory? dir;
      try {
        dir = await getApplicationDocumentsDirectory();
      } catch (_) {
        dir = null;
      }
      if (dir == null) {
        warnings.add('پوشه اسناد در دسترس نبود؛ عکس‌ها بازیابی نشدند.');
      } else {
        for (final f in files) {
          if (f is! Map) continue;
          final name = f['name']?.toString() ?? '';
          final b64 = f['b64']?.toString() ?? '';
          // Basename only: no separators, no `..` — a backup must
          // never write outside the documents directory.
          if (name.isEmpty ||
              name.contains('/') ||
              name.contains('\\') ||
              name.contains('..') ||
              b64.isEmpty) {
            warnings.add('فایل نامعتبر رد شد: $name');
            continue;
          }
          try {
            final bytes = base64Decode(b64);
            if (bytes.length > maxSingleFileBytes) {
              warnings.add('فایل $name بزرگ‌تر از ۲ مگابایت است؛ رد شد.');
              continue;
            }
            await File('${dir.path}${Platform.pathSeparator}$name')
                .writeAsBytes(bytes, flush: true);
            filesRestored++;
          } catch (_) {
            warnings.add('بازیابی فایل $name ممکن نشد.');
          }
        }
      }
    }
    final restoredKeys = <String, String?>{};
    for (final k in backupKeys) {
      try {
        restoredKeys[k] = await _storage.read(key: k);
      } catch (_) {
        restoredKeys[k] = null;
      }
    }
    final counts = <String, int>{
      'accounts': countListEntries(restoredKeys['aref_ai_hub_accounts']),
      'notes': countListEntries(restoredKeys['turkbot_notes']),
      'departments':
          countListEntries(restoredKeys['turkbot_departments']),
      'conferences':
          countListEntries(restoredKeys['turkbot_conferences']),
      'councilSessions':
          countListEntries(restoredKeys['turkbot_council_sessions']),
      'councilAgents':
          countListEntries(restoredKeys['turkbot_council_agents']),
      'threads': countListEntries(restoredKeys['turkbot_threads']),
      'reminders': countListEntries(restoredKeys['turkbot_reminders']),
    };
    // Re-validate the restored licence / council code locally:
    // they are only valid on the same device and before expiry.
    var licenceValid = false;
    var councilCodeValid = false;
    try {
      licenceValid = await LicenseService().hasValidLicense();
    } catch (_) {}
    try {
      councilCodeValid = await CouncilCodeService().hasValidCode();
    } catch (_) {}
    final skipped = <String>[];
    final rawSkipped = doc['skipped_files'];
    if (rawSkipped is List) {
      for (final e in rawSkipped) {
        skipped.add(e.toString());
      }
    }
    return RestoreSummary(
      counts: counts,
      filesRestored: filesRestored,
      skippedFiles: skipped,
      warnings: warnings,
      licenceValid: licenceValid,
      councilCodeValid: councilCodeValid,
    );
  }

  /// Deletes the backup stored on the server for this account.
  Future<void> deleteServerBackup() async {
    final client = await _client();
    await client.deleteBackup();
  }

  /// First-login restore offer (C4). Call after sign-in (or from
  /// the main.dart snippet in the report): when the user is signed
  /// in but this install has NO local data and a server backup
  /// exists, asks whether to restore it. Returns true only when
  /// the user taps «بازیابی» — the caller then opens
  /// [BackupScreen]. Never interrupts a user who already has
  /// local data, and never runs without a session.
  static Future<bool> maybeOfferRestore(BuildContext context) async {
    final service = BackupService();
    try {
      if (!await service._accounts.isSignedIn) return false;
      if (await service.hasLocalData()) return false;
      final meta = await service._accounts.serverBackupMeta();
      if (meta == null) return false;
      if (!context.mounted) return false;
      final go = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('پشتیبان پیدا شد'),
            content: const Text(
              'روی این حساب یک پشتیبان ابری وجود دارد ولی این گوشی/کامپیوتر هنوز داده‌ای ندارد. می‌خواهید آن را بازیابی کنید؟\n\n'
              'حساب‌ها، یادداشت‌ها، تنظیمات، لایسنس، کد شورا، دپارتمان‌ها و کنفرانس‌ها برمی‌گردند. نشست‌های وب (ورود به سایت‌ها) ممکن است منقضی شده باشند و نیاز به ورود دوباره داشته باشید.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('بعداً'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('بازیابی'),
              ),
            ],
          ),
        ),
      );
      return go == true;
    } catch (_) {
      return false;
    }
  }
}
