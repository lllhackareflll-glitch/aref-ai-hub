import 'dart:convert';

import 'package:http/http.dart' as http;

import 'license_service.dart';

/// Online prices + promo announcements, fetched from the GitHub
/// repo so the Telegram bot (VPN5G_IRBOT) can change them and the
/// app picks the new values up automatically — no app rebuild.
///
/// Source files (repo root, branch main):
/// - prices.json — plan code -> price string
/// - announcements.json — one active promo message (or empty)
///
/// Both fetches use a cache-buster query (?t=...) so GitHub's raw
/// CDN does not serve a stale copy, a 6-second timeout, and never
/// throw: on any failure they return the safe fallback (hardcoded
/// prices / no announcement).
class Announcement {
  final String id;
  final String title;
  final String body;
  final String link;
  final String date;
  const Announcement({
    required this.id,
    required this.title,
    required this.body,
    required this.link,
    required this.date,
  });
}

class RemoteConfigService {
  static const String _pricesUrl =
      'https://raw.githubusercontent.com/lllhackareflll-glitch/aref-ai-hub/main/prices.json';
  static const String _announcementsUrl =
      'https://raw.githubusercontent.com/lllhackareflll-glitch/aref-ai-hub/main/announcements.json';

  static const Duration _timeout = Duration(seconds: 6);

  /// True when the last fetchPrices() call loaded live values
  /// from the repo (false = the fallback was used). The screen
  /// reads this after awaiting fetchPrices() to show a
  /// "قیمت به‌روز" / "آفلاین" label.
  static bool lastPricesOnline = false;

  /// Fetch the current prices. On ANY failure returns the
  /// hardcoded fallback prices (identical to prices.json).
  static Future<Map<String, String>> fetchPrices() async {
    lastPricesOnline = false;
    try {
      final url = '$_pricesUrl?t='
          '${DateTime.now().millisecondsSinceEpoch}';
      final res = await http
          .get(Uri.parse(url))
          .timeout(_timeout);
      if (res.statusCode != 200) return _fallbackPrices();
      final data = jsonDecode(res.body);
      if (data is! Map) return _fallbackPrices();
      final out = <String, String>{};
      for (final code in LicenseService.planOrder) {
        final v = data[code];
        if (v is String && v.trim().isNotEmpty && v != '—') {
          out[code] = v;
        }
      }
      // Require every plan to be present; a partial file is
      // treated as broken and the full fallback is used instead.
      if (out.length != LicenseService.planOrder.length) {
        return _fallbackPrices();
      }
      lastPricesOnline = true;
      return out;
    } catch (_) {
      return _fallbackPrices();
    }
  }

  /// The hardcoded fallback prices — exactly the values in
  /// prices.json (approved 2026-11-30). Used when the online
  /// fetch fails and shown while it is loading.
  static Map<String, String> _fallbackPrices() =>
      Map<String, String>.from(LicenseService.licensePrices);

  /// Fetch the active promo announcement. Returns null when there
  /// is no active announcement (empty id) or on any failure.
  static Future<Announcement?> fetchAnnouncement() async {
    try {
      final url = '$_announcementsUrl?t='
          '${DateTime.now().millisecondsSinceEpoch}';
      final res = await http
          .get(Uri.parse(url))
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      if (data is! Map) return null;
      final id = (data['id'] ?? '').toString().trim();
      if (id.isEmpty) return null;
      return Announcement(
        id: id,
        title: (data['title'] ?? '').toString(),
        body: (data['body'] ?? '').toString(),
        link: (data['link'] ?? '').toString(),
        date: (data['date'] ?? '').toString(),
      );
    } catch (_) {
      return null;
    }
  }
}
