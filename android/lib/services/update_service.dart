import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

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
  static const currentVersion = '1.1.63';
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
}
