import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../council/council_plans.dart';
import 'license_service.dart';
import 'notification_service.dart';
import 'settings_service.dart';

/// Online prices + promo announcements, fetched from the Supabase public bucket
/// vpn5g-config/turkbot/ so the Telegram bot (VPN5G_IRBOT)
/// can change them and the app picks the new values up
/// automatically — no app rebuild. The config repo is public on
/// purpose (it holds only prices + announcements, no code and no
/// secrets), so the unauthenticated Supabase Storage public URL
/// fetch works. The main app repo (aref-ai-hub) stays private.
///
/// Source files (turkbot-config repo root, branch main):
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'link': link,
        'date': date,
      };

  factory Announcement.fromJson(Map<String, dynamic> j) => Announcement(
        id: (j['id'] as Object?)?.toString() ?? '',
        title: (j['title'] as Object?)?.toString() ?? '',
        body: (j['body'] as Object?)?.toString() ?? '',
        link: (j['link'] as Object?)?.toString() ?? '',
        date: (j['date'] as Object?)?.toString() ?? '',
      );
}

class RemoteConfigService {
  static const String _pricesUrl =
      'https://atvcpfnnmwguhjvhbbfj.supabase.co/storage/v1/object/public/vpn5g-config/turkbot/prices.json';
  static const String _announcementsUrl =
      'https://atvcpfnnmwguhjvhbbfj.supabase.co/storage/v1/object/public/vpn5g-config/turkbot/announcements.json';
  static const String _councilPlansUrl =
      'https://atvcpfnnmwguhjvhbbfj.supabase.co/storage/v1/object/public/vpn5g-config/turkbot/council_plans.json';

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

  /// True when the last fetchCouncilPlans() call loaded live values
  /// from the repo (false = the fallback was used). The council
  /// screen reads this after awaiting fetchCouncilPlans() to show a
  /// "قیمت به‌روز" / "آفلاین" label.
  static bool lastCouncilPlansOnline = false;

  /// Fetch the current council plans from council_plans.json in
  /// the Supabase public bucket. On ANY failure returns the
  /// hardcoded fallback plans ([CouncilPlans.fallback], approved
  /// 2026-12-02). A partial file (any of the four plans missing
  /// or unusable) is treated as broken and the full fallback is
  /// used instead — the council pricing table is never half live.
  ///
  /// Expected file shape:
  /// `{"currency": "تومان", "updated": "2026-12-02", "plans": {`
  ///   `"1": {"sessions_per_day": 1, "price": "۵۰۰٬۰۰۰ تومان",`
  ///   `"duration_days": 30}, ...}}`
  static Future<Map<String, CouncilPlan>> fetchCouncilPlans() async {
    lastCouncilPlansOnline = false;
    try {
      final url = '$_councilPlansUrl?t='
          '${DateTime.now().millisecondsSinceEpoch}';
      final res = await http
          .get(Uri.parse(url))
          .timeout(_timeout);
      if (res.statusCode != 200) {
        return Map<String, CouncilPlan>.from(CouncilPlans.fallback);
      }
      final data = jsonDecode(res.body);
      if (data is! Map) {
        return Map<String, CouncilPlan>.from(CouncilPlans.fallback);
      }
      final rawPlans = data['plans'];
      if (rawPlans is! Map) {
        return Map<String, CouncilPlan>.from(CouncilPlans.fallback);
      }
      final out = <String, CouncilPlan>{};
      for (final code in CouncilPlans.planOrder) {
        final plan = CouncilPlan.fromJson(code, rawPlans[code]);
        if (plan == null) {
          return Map<String, CouncilPlan>.from(CouncilPlans.fallback);
        }
        out[code] = plan;
      }
      lastCouncilPlansOnline = true;
      return out;
    } catch (_) {
      return Map<String, CouncilPlan>.from(CouncilPlans.fallback);
    }
  }

  /// Announcement cache (L5/D40): one network fetch per 1h at
  /// most (finding 53: was 24h — a day-old promo is stale) — the
  /// dashboard used to fetch it twice at startup and again on
  /// every account change. Offline, the stale copy is returned
  /// (its [Announcement.date] labels it downstream) instead of
  /// silently dropping the brief row.
  static const _announcementCacheKey = 'turkbot_announcement_cache';
  static const _announcementCacheAtKey = 'turkbot_announcement_cache_at';
  static const _announcementTtl = Duration(hours: 1);
  static const _storage = FlutterSecureStorage();
  static Announcement? _cachedAnnouncement;
  static DateTime? _cachedAnnouncementAt;

  /// When the cached announcement was last refreshed (finding
  /// 53) — the announcements screen shows it as "آخرین
  /// به‌روزرسانی: <time>".
  static DateTime? get lastAnnouncementUpdated => _cachedAnnouncementAt;

  /// True when the last fetchAnnouncement() returned a stale
  /// cached copy (fetch failed). The brief labels it with its date.
  static bool lastAnnouncementStale = false;

  static Future<Announcement?> _readCachedAnnouncement() async {
    if (_cachedAnnouncement != null) return _cachedAnnouncement;
    try {
      final raw = await _storage.read(key: _announcementCacheKey);
      final atRaw = await _storage.read(key: _announcementCacheAtKey);
      if (raw == null || raw.isEmpty) return null;
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return null;
      _cachedAnnouncement = Announcement.fromJson(data);
      _cachedAnnouncementAt = DateTime.tryParse(atRaw ?? '');
      return _cachedAnnouncement;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeCachedAnnouncement(
      Announcement a) async {
    _cachedAnnouncement = a;
    _cachedAnnouncementAt = DateTime.now();
    try {
      await _storage.write(
          key: _announcementCacheKey, value: jsonEncode(a.toJson()));
      await _storage.write(
          key: _announcementCacheAtKey,
          value: DateTime.now().toIso8601String());
    } catch (_) {
      // Cache is best-effort; the live value was already returned.
    }
  }

  /// Fetch the active promo announcement. Returns null when there
  /// is no active announcement (empty id). On any failure returns
  /// the stale cached copy when one exists (D40).
  ///
  /// Finding 53: [force] skips the cache and fetches live (the
  /// manual refresh in the announcements screen).
  static Future<Announcement?> fetchAnnouncement(
      {bool force = false}) async {
    lastAnnouncementStale = false;
    final cached = await _readCachedAnnouncement();
    if (!force &&
        cached != null &&
        _cachedAnnouncementAt != null &&
        DateTime.now().difference(_cachedAnnouncementAt!) <
            _announcementTtl) {
      return cached;
    }
    try {
      final url = '$_announcementsUrl?t='
          '${DateTime.now().millisecondsSinceEpoch}';
      final res = await http
          .get(Uri.parse(url))
          .timeout(_timeout);
      if (res.statusCode != 200) {
        lastAnnouncementStale = cached != null;
        return cached;
      }
      final data = jsonDecode(res.body);
      if (data is! Map) {
        lastAnnouncementStale = cached != null;
        return cached;
      }
      final id = (data['id'] ?? '').toString().trim();
      if (id.isEmpty) return null;
      final announcement = Announcement(
        id: id,
        title: (data['title'] ?? '').toString(),
        body: (data['body'] ?? '').toString(),
        link: (data['link'] ?? '').toString(),
        date: (data['date'] ?? '').toString(),
      );
      await _writeCachedAnnouncement(announcement);
      // Item 5: a FRESH announcement (just fetched from the
      // network, never a cached/stale copy) also fires an in-app
      // + OS notification — but only once per announcement id
      // (see _notifyAnnouncementIfNew) and only when promo
      // announcements are enabled in settings. The in-app entry
      // uses accountId 'system', so the existing 1-minute
      // system/announcement expiry applies to it exactly like
      // the home banner: after 1 minute it vanishes and is
      // never re-notified.
      await _notifyAnnouncementIfNew(announcement);
      return announcement;
    } catch (_) {
      lastAnnouncementStale = cached != null;
      return cached;
    }
  }

  /// Item 5: notify once for a fresh announcement id. Skips
  /// when promo announcements are disabled in settings, and
  /// when this id was already notified — so an announcement
  /// that already expired (1-minute rule) is never re-notified
  /// on a later fetch. Never throws.
  static const _announcementNotifiedKey =
      'turkbot_announcement_notified_id';

  static Future<void> _notifyAnnouncementIfNew(
    Announcement a,
  ) async {
    try {
      final settings = await AppSettingsStore().load();
      if (!settings.showAnnouncements) return;
      final notified = await _storage.read(
        key: _announcementNotifiedKey,
      );
      if (notified == a.id) return;
      await _storage.write(key: _announcementNotifiedKey, value: a.id);
      final title = a.title.trim();
      final body = a.body.trim();
      final text = body.isEmpty
          ? (title.isEmpty ? 'اعلان جدید' : title)
          : (title.isEmpty ? body : '$title\n$body');
      await NotificationService().add(
        AppNotification(
          id: 'announcement-${a.id}',
          accountId: 'system',
          accountName: 'TurkBot',
          body: text,
          createdAt: DateTime.now(),
        ),
        targetType: 'announcement',
        targetId: a.id,
      );
    } catch (_) {}
  }

  /// Finding 53: manual refresh — clears the in-memory cache and
  /// re-fetches live. Returns the (possibly stale) announcement,
  /// or null when there is none.
  static Future<Announcement?> refresh({bool force = false}) async {
    if (force) {
      _cachedAnnouncement = null;
      _cachedAnnouncementAt = null;
    }
    return fetchAnnouncement(force: force);
  }
}
