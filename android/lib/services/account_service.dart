import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../council/council_settings.dart';

/// App-level account: sign-up / sign-in with email + password
/// against the hosted backend (Item 2, C1).
///
/// Minimal by design: email + password + session token. No social
/// login. The password is sent ONLY over HTTPS to the sign-up /
/// sign-in endpoints, is hashed with bcrypt server-side, and is
/// never stored on the device. Only the session token (30-day
/// expiry, server-side) lives in [FlutterSecureStorage] under
/// [tokenKey], plus the email under [emailKey] so the UI can show
/// who is signed in.
///
/// The same password doubles as the backup-encryption password
/// (see [BackupCrypto]): the backup key is derived from it on
/// the device, so there is one password to remember and the
/// server never holds anything that can decrypt a backup.
///
/// Base URL follows the council backend: [CouncilSettings]'s
/// stored URL, defaulting to the live PythonAnywhere backend
/// (`https://nefrin2love.pythonanywhere.com`). No second base URL
/// is hardcoded anywhere.
class AccountException implements Exception {
  final String persianMessage;
  const AccountException(this.persianMessage);
  @override
  String toString() => persianMessage;
}

/// Backup metadata the server reports for the signed-in account.
class BackupMeta {
  final int sizeBytes;
  final int version;
  final String updatedAt;
  const BackupMeta({
    required this.sizeBytes,
    required this.version,
    required this.updatedAt,
  });

  factory BackupMeta.fromJson(Map<String, dynamic> j) => BackupMeta(
        sizeBytes: j['size_bytes'] is num
            ? (j['size_bytes'] as num).toInt()
            : 0,
        version: j['version'] is num ? (j['version'] as num).toInt() : 1,
        updatedAt: j['updated_at']?.toString() ?? '',
      );
}

class AccountService {
  static const _storage = FlutterSecureStorage();

  /// Session token of the app-level account.
  static const tokenKey = 'turkbot_backup_account_token';

  /// Email of the signed-in app-level account (display only).
  static const emailKey = 'turkbot_backup_account_email';

  final http.Client _client;

  /// Per-request timeout. Auth calls are small; 15s matches the
  /// council client.
  final Duration timeout;

  AccountService({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  Future<String> _baseUrl() async {
    final settings = await CouncilSettings.load();
    return settings.normalizedBaseUrl;
  }

  Future<String?> get token async {
    try {
      return await _storage.read(key: tokenKey);
    } catch (_) {
      return null;
    }
  }

  Future<String?> get currentEmail async {
    try {
      return await _storage.read(key: emailKey);
    } catch (_) {
      return null;
    }
  }

  Future<bool> get isSignedIn async {
    final t = await token;
    return t != null && t.isNotEmpty;
  }

  String? validateEmail(String email) {
    final e = email.trim();
    if (e.isEmpty) return 'ایمیل را وارد کنید.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      return 'ایمیل معتبر نیست.';
    }
    return null;
  }

  String? validatePassword(String password) {
    if (password.length < 8) return 'رمز حداقل ۸ حرف باشد.';
    if (password.length > 72) return 'رمز حداکثر ۷۲ حرف باشد.';
    return null;
  }

  Future<String> _postAuth(String path, String email, String password,
      {required bool isSignup}) async {
    final emailError = validateEmail(email);
    if (emailError != null) throw AccountException(emailError);
    final passwordError = validatePassword(password);
    if (passwordError != null) throw AccountException(passwordError);
    final baseUrl = await _baseUrl();
    http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$baseUrl$path'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': email.trim().toLowerCase(),
              'password': password,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AccountException(
          'بک‌اند پاسخ نداد — اتصال را بررسی کنید و دوباره تلاش کنید.');
    } on SocketException {
      throw const AccountException('بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    } on http.ClientException {
      throw const AccountException('بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    }
    if (res.statusCode == 201 || res.statusCode == 200) {
      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(res.body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {
        decoded = null;
      }
      final token = decoded?['token']?.toString() ?? '';
      final accountEmail =
          decoded?['email']?.toString() ?? email.trim();
      if (token.isEmpty) {
        throw const AccountException('پاسخ بک‌اند ناقص بود.');
      }
      await _storage.write(key: tokenKey, value: token);
      await _storage.write(key: emailKey, value: accountEmail);
      return accountEmail;
    }
    if (res.statusCode == 409 && isSignup) {
      throw const AccountException(
          'این ایمیل قبلاً ثبت شده است — وارد شوید.');
    }
    if (res.statusCode == 401) {
      throw const AccountException('ایمیل یا رمز اشتباه است.');
    }
    if (res.statusCode >= 500) {
      throw const AccountException('بک‌اند خطا داد — بعداً تلاش کنید.');
    }
    throw AccountException('خطای بک‌اند (${res.statusCode}).');
  }

  /// Creates the account and signs in. Returns the email.
  Future<String> signUp(String email, String password) =>
      _postAuth('/account/signup', email, password, isSignup: true);

  /// Signs in. Returns the email.
  Future<String> signIn(String email, String password) =>
      _postAuth('/account/signin', email, password, isSignup: false);

  /// Server-side backup metadata for this account, or null when
  /// no backup is stored yet. Throws [AccountException] when the
  /// session has expired (401) — the caller should ask for
  /// sign-in again.
  Future<BackupMeta?> serverBackupMeta() async {
    final t = await token;
    if (t == null || t.isEmpty) return null;
    final baseUrl = await _baseUrl();
    http.Response res;
    try {
      res = await _client
          .get(
            Uri.parse('$baseUrl/account/me'),
            headers: {'Authorization': 'Bearer $t'},
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AccountException('بک‌اند پاسخ نداد.');
    } on SocketException {
      throw const AccountException('بک‌اند در دسترس نیست.');
    } on http.ClientException {
      throw const AccountException('بک‌اند در دسترس نیست.');
    }
    if (res.statusCode == 401) {
      throw const AccountException(
          'نشست شما تمام شده است — دوباره وارد شوید.');
    }
    if (res.statusCode != 200) {
      throw AccountException('خطای بک‌اند (${res.statusCode}).');
    }
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        final backup = decoded['backup'];
        if (backup is Map<String, dynamic>) {
          return BackupMeta.fromJson(backup);
        }
      }
    } catch (_) {
      throw const AccountException('پاسخ بک‌اند خوانا نبود.');
    }
    return null;
  }

  /// Signs out: revokes the token server-side (best-effort) and
  /// always clears the locally stored token + email.
  Future<void> signOut() async {
    final t = await token;
    if (t != null && t.isNotEmpty) {
      try {
        final baseUrl = await _baseUrl();
        await _client
            .post(
              Uri.parse('$baseUrl/account/signout'),
              headers: {'Authorization': 'Bearer $t'},
            )
            .timeout(timeout);
      } catch (_) {
        // Revocation is best-effort: the local token is cleared
        // below either way, and the server token expires in 30d.
      }
    }
    try {
      await _storage.delete(key: tokenKey);
      await _storage.delete(key: emailKey);
    } catch (_) {}
  }
}
