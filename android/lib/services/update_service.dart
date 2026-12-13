import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// In-app update check (1.1.55): latest version from the
/// Supabase public config turkbot/version.json
/// {version, android_url, windows_url, notes}. Tap opens the
/// APK/installer download for this platform.
class UpdateInfo {
  final String version;
  final String url;
  final String notes;
  const UpdateInfo(this.version, this.url, this.notes);
}

class UpdateService {
  /// Keep in sync with pubspec version.
  static const currentVersion = '1.1.65';
  static const _url =
      'https://atvcpfnnmwguhjvhbbfj.supabase.co/storage/v1/object/public/vpn5g-config/turkbot/version.json';

  static int _cmp(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final d = (i < pa.length ? pa[i] : 0) - (i < pb.length ? pb[i] : 0);
      if (d != 0) return d;
    }
    return 0;
  }

  /// Newer update for this platform, or null (up to date / offline).
  static Future<UpdateInfo?> check() async {
    try {
      final res = await http
          .get(Uri.parse(
              '$_url?t=${DateTime.now().millisecondsSinceEpoch}'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      if (data is! Map) return null;
      final version = '${data['version'] ?? ''}'.trim();
      if (version.isEmpty || _cmp(version, currentVersion) <= 0) {
        return null;
      }
      final url = Platform.isWindows
          ? '${data['windows_url'] ?? ''}'
          : '${data['android_url'] ?? ''}';
      if (url.isEmpty) return null;
      return UpdateInfo(version, url, '${data['notes'] ?? ''}');
    } catch (_) {
      return null;
    }
  }

  /// Download the update INSIDE the app with progress and
  /// trigger installation (1.1.65, Aref order: no manual
  /// reinstall / no browser download hunt).
  /// Android: system package installer opens on the downloaded
  /// APK — the user taps «نصب» once (Android security: silent
  /// install is impossible without root/device-owner).
  /// Windows: installer runs silently (/VERYSILENT), upgrades
  /// in place, app is closed by the installer's own step.
  /// Returns an error string, or null when install triggered.
  static Future<String?> downloadAndInstall(
    UpdateInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    try {
      final dir = await getTemporaryDirectory();
      final name = Platform.isWindows
          ? 'TurkBot-Setup-${info.version}.exe'
          : 'TurkBot-${info.version}.apk';
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      final client = http.Client();
      try {
        final req = http.Request('GET', Uri.parse(info.url));
        final res = await client.send(req)
            .timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) {
          return 'دانلود ناموفق بود (کد ${res.statusCode})';
        }
        final total = res.contentLength ?? 0;
        var received = 0;
        final sink = file.openWrite();
        await for (final chunk in res.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress?.call(received / total);
        }
        await sink.close();
      } finally {
        client.close();
      }
      if (await file.length() < 1000000) {
        return 'فایل دانلودشده کامل نیست؛ دوباره تلاش کن.';
      }
      onProgress?.call(1);
      if (Platform.isWindows) {
        await Process.start(
          file.path,
          ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'],
          mode: ProcessStartMode.detached,
        );
        return null;
      }
      final opened = await OpenFilex.open(file.path,
          type: 'application/vnd.android.package-archive');
      if (opened.type != ResultType.done) {
        return 'نصب‌کننده باز نشد: ${opened.message}';
      }
      return null;
    } catch (e) {
      return 'خطا در به‌روزرسانی: $e';
    }
  }
}
