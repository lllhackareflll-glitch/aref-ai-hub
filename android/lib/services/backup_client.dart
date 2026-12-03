import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../council/council_backend_client.dart'
    show BackendException, BackendUnavailable;

/// HTTP client for `POST/GET/DELETE /backup`, following the
/// [CouncilBackendClient] pattern: same base URL (the hosted
/// backend from [CouncilSettings], never a second hardcoded URL),
/// same error types carrying Persian messages, generous timeout
/// for the up-to-10 MB blob (60s instead of the council client's
/// 15s — a backup upload on a slow connection is not a 15s call).
///
/// Auth is the app-level session token
/// (`Authorization: Bearer …`). The blob is opaque ciphertext —
/// this client never inspects it.
class BackupDownload {
  final String blobB64;
  final int sizeBytes;
  final int version;
  final String updatedAt;
  const BackupDownload({
    required this.blobB64,
    required this.sizeBytes,
    required this.version,
    required this.updatedAt,
  });

  factory BackupDownload.fromJson(Map<String, dynamic> j) => BackupDownload(
        blobB64: j['blob_b64']?.toString() ?? '',
        sizeBytes:
            j['size_bytes'] is num ? (j['size_bytes'] as num).toInt() : 0,
        version: j['version'] is num ? (j['version'] as num).toInt() : 1,
        updatedAt: j['updated_at']?.toString() ?? '',
      );
}

class BackupClient {
  final String baseUrl;
  final String token;
  final http.Client _client;

  /// 60s: a 10 MB upload/download on a slow mobile link.
  final Duration timeout;

  BackupClient({
    required String baseUrl,
    required this.token,
    http.Client? client,
    this.timeout = const Duration(seconds: 60),
  })  : baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        _client = client ?? http.Client();

  Map<String, String> get _authHeaders => <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };

  Future<dynamic> _request(Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(timeout);
    } on TimeoutException {
      throw const BackendUnavailable(
          'آپلود/دانلود پشتیبان طول کشید — اتصال را بررسی کنید و دوباره تلاش کنید.');
    } on SocketException {
      throw const BackendUnavailable(
          'بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    } on http.ClientException {
      throw const BackendUnavailable(
          'بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    }
    if (res.statusCode == 401) {
      throw const BackendException(
          'نشست شما تمام شده است — دوباره وارد شوید.');
    }
    if (res.statusCode == 404) {
      throw const BackendException('هنوز پشتیبانی ذخیره نشده است.');
    }
    if (res.statusCode == 413) {
      throw const BackendException(
          'پشتیبان بزرگ‌تر از ۱۰ مگابایت است.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      if (res.statusCode >= 500) {
        throw const BackendUnavailable('بک‌اند خطا داد — بعداً تلاش کنید.');
      }
      throw BackendException('خطای بک‌اند (${res.statusCode}).');
    }
    if (res.body.isEmpty) return null;
    try {
      return jsonDecode(res.body);
    } on FormatException {
      throw const BackendException('پاسخ بک‌اند خوانا نبود.');
    }
  }

  /// `POST {baseUrl}/backup` — uploads (upserts) the encrypted
  /// blob. Returns the server-reported size + update time.
  Future<BackupDownload> upload(String blobB64, {int version = 1}) async {
    final decoded = await _request(() => _client.post(
          Uri.parse('$baseUrl/backup'),
          headers: _authHeaders,
          body: jsonEncode({'blob_b64': blobB64, 'version': version}),
        ));
    if (decoded is! Map<String, dynamic>) {
      throw const BackendException('پاسخ بک‌اند خوانا نبود.');
    }
    return BackupDownload(
      blobB64: blobB64,
      sizeBytes:
          decoded['size_bytes'] is num ? (decoded['size_bytes'] as num).toInt() : 0,
      version:
          decoded['version'] is num ? (decoded['version'] as num).toInt() : version,
      updatedAt: decoded['updated_at']?.toString() ?? '',
    );
  }

  /// `GET {baseUrl}/backup` — downloads the encrypted blob.
  /// Throws [BackendException] with «هنوز پشتیبانی ذخیره نشده
  /// است.» when there is none (404).
  Future<BackupDownload> download() async {
    final decoded = await _request(
        () => _client.get(Uri.parse('$baseUrl/backup'), headers: _authHeaders));
    if (decoded is! Map<String, dynamic>) {
      throw const BackendException('پاسخ بک‌اند خوانا نبود.');
    }
    return BackupDownload.fromJson(decoded);
  }

  /// `DELETE {baseUrl}/backup` — deletes the stored backup.
  Future<void> deleteBackup() async {
    await _request(() => _client.delete(
          Uri.parse('$baseUrl/backup'),
          headers: _authHeaders,
        ));
  }
}
