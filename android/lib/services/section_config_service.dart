import 'dart:convert';

import 'package:http/http.dart' as http;

/// Remote control of the home-menu sections, driven by the bot.
///
/// The Telegram bot (@VPN5G_IRBOT) edits `app_sections.json` in
/// the Supabase public bucket vpn5g-config/turkbot/; the app reads it from
/// Supabase Storage public URL and shows, hides, locks or renames
/// each home-menu section — no app rebuild. The config repo is
/// public on purpose (it holds only display settings, no code
/// and no secrets), so the unauthenticated raw fetch works.
///
/// Source file (turkbot-config repo root, branch main):
/// - app_sections.json — `{"sections": {"home": {...}, ...}}`
///
/// Same fetch pattern as [RemoteConfigService]: a cache-buster
/// query (?t=...) so the storage CDN does not serve a stale
/// copy, a 6-second timeout, and never throws.
///
/// Safety contract (the whole point of this file):
/// - On ANY failure (offline, 404, broken JSON, bad entry) the
///   app silently falls back to the full default: every section
///   visible, none locked, app-default titles, fixed order.
/// - A config error NEVER locks the user out of the app and
///   NEVER hides a section by accident.
/// - The last good version is cached in memory only (10-minute
///   TTL, so the frequent home reloads do not hit the network).
///   There is deliberately NO persistent stale cache: the spec
///   says every error returns the full default, so a stored copy
///   that would be served on error would contradict it.
class AppSectionConfig {
  /// Section id, e.g. 'home'. Always one of
  /// [AppSectionsConfig.sectionIds]; unknown ids in the file are
  /// ignored by the parser.
  final String id;

  /// False hides the section from the home menu entirely.
  final bool visible;

  /// True shows the section as a locked card: tapping it only
  /// shows «این بخش قفل است» and never opens it.
  final bool locked;

  /// Title override. Empty means "use the app's default title".
  final String title;

  /// Subtitle override. Empty means "use the app's default
  /// subtitle" (for sections with a live subtitle, e.g. the
  /// agents count, the override replaces it).
  final String subtitle;

  /// Display order in the home menu (smaller = higher). Null
  /// means "no order given": the section keeps its default
  /// position after all ordered sections.
  final int? order;

  const AppSectionConfig({
    required this.id,
    required this.visible,
    required this.locked,
    required this.title,
    required this.subtitle,
    required this.order,
  });

  /// The safe default for one section: visible, unlocked, no
  /// title/subtitle override, no explicit order.
  factory AppSectionConfig.defaults(String id) => AppSectionConfig(
        id: id,
        visible: true,
        locked: false,
        title: '',
        subtitle: '',
        order: null,
      );

  /// Lenient parse of one section entry (L2 style, like the
  /// account/reminder decoders): a wrong-typed field falls back
  /// to its default instead of breaking the whole file, and a
  /// non-object entry falls back to the section default.
  factory AppSectionConfig.fromJson(String id, dynamic raw) {
    if (raw is! Map) return AppSectionConfig.defaults(id);
    return AppSectionConfig(
      id: id,
      visible: _asBool(raw['visible'], true),
      locked: _asBool(raw['locked'], false),
      title: _asString(raw['title']),
      subtitle: _asString(raw['subtitle']),
      order: _asOrder(raw['order']),
    );
  }

  static bool _asBool(dynamic v, bool fallback) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final s = v.trim().toLowerCase();
      if (s == 'true') return true;
      if (s == 'false') return false;
    }
    return fallback;
  }

  static String _asString(dynamic v) {
    if (v is String) return v;
    if (v == null) return '';
    return v.toString();
  }

  static int? _asOrder(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }

  Map<String, dynamic> toJson() => {
        'visible': visible,
        'locked': locked,
        'title': title,
        'subtitle': subtitle,
        if (order != null) 'order': order,
      };

  @override
  bool operator ==(Object other) =>
      other is AppSectionConfig &&
      other.id == id &&
      other.visible == visible &&
      other.locked == locked &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.order == order;

  @override
  int get hashCode =>
      Object.hash(id, visible, locked, title, subtitle, order);
}

class AppSectionsConfig {
  /// All section ids the home menu knows. The order of this
  /// list IS the default display order (used when `order` is
  /// missing and as the tie-break for equal `order` values).
  static const List<String> sectionIds = [
    'home',
    'council',
    'agents',
    'groups',
    'automations',
    'apps',
    'cloud',
    'guide',
    'support',
    'notes',
    'account',
  ];

  /// Every section, always present (missing entries are filled
  /// with their defaults, so callers never deal with nulls).
  final Map<String, AppSectionConfig> sections;

  const AppSectionsConfig(this.sections);

  /// Full default: every section visible, none locked, app
  /// titles, fixed order.
  factory AppSectionsConfig.defaults() {
    return AppSectionsConfig({
      for (final id in sectionIds) id: AppSectionConfig.defaults(id),
    });
  }

  /// Lenient parse of the decoded file: a non-object top level
  /// or a missing/non-object `sections` value means the whole
  /// file is unusable and the full default is returned; a bad
  /// single entry only resets that one section; unknown section
  /// keys are ignored.
  factory AppSectionsConfig.fromJson(dynamic data) {
    if (data is! Map) return AppSectionsConfig.defaults();
    final rawSections = data['sections'];
    if (rawSections is! Map) return AppSectionsConfig.defaults();
    return AppSectionsConfig({
      for (final id in sectionIds)
        id: AppSectionConfig.fromJson(id, rawSections[id]),
    });
  }

  /// Parse the raw file body. Returns null when the body is not
  /// usable JSON of the expected shape (broken JSON, top level
  /// not an object, `sections` missing/not an object).
  static AppSectionsConfig? tryParse(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      if (data['sections'] is! Map) return null;
      return AppSectionsConfig.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  /// Parse the raw file body; any failure returns the full
  /// default (never throws).
  static AppSectionsConfig parse(String raw) =>
      tryParse(raw) ?? AppSectionsConfig.defaults();

  /// Parse one HTTP response: any non-200 status (file missing
  /// / 404 included) returns the full default; a 200 with a
  /// broken body also returns the full default.
  static AppSectionsConfig fromResponse({
    required int statusCode,
    required String body,
  }) {
    if (statusCode != 200) return AppSectionsConfig.defaults();
    return parse(body);
  }

  AppSectionConfig configFor(String id) =>
      sections[id] ?? AppSectionConfig.defaults(id);

  bool isVisible(String id) => configFor(id).visible;

  bool isLocked(String id) => configFor(id).locked;

  /// Title override when the file sets a non-blank one,
  /// otherwise the app's [fallback] title.
  String titleFor(String id, String fallback) {
    final override = configFor(id).title.trim();
    return override.isEmpty ? fallback : override;
  }

  /// Subtitle override when the file sets a non-blank one,
  /// otherwise the app's [fallback] subtitle.
  String subtitleFor(String id, String fallback) {
    final override = configFor(id).subtitle.trim();
    return override.isEmpty ? fallback : override;
  }

  /// Display order for the sections actually present
  /// ([presentIds]): ordered sections first by `order`
  /// (ties broken by the default order), then unordered
  /// sections in default order. Unknown ids are dropped.
  List<String> orderedIds(Iterable<String> presentIds) {
    final present =
        presentIds.where((id) => sectionIds.contains(id)).toList();
    int defaultIndex(String id) => sectionIds.indexOf(id);
    int orderKey(String id) =>
        configFor(id).order ?? (1 << 30);
    present.sort((a, b) {
      final byOrder = orderKey(a).compareTo(orderKey(b));
      if (byOrder != 0) return byOrder;
      return defaultIndex(a).compareTo(defaultIndex(b));
    });
    return present;
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'sections': {
          for (final id in sectionIds) id: configFor(id).toJson(),
        },
      };

  @override
  bool operator ==(Object other) =>
      other is AppSectionsConfig &&
      sectionIds.every((id) => other.sections[id] == sections[id]);

  @override
  int get hashCode => Object.hashAll(
      [for (final id in sectionIds) sections[id]]);
}

class SectionConfigService {
  static const String _url =
      'https://atvcpfnnmwguhjvhbbfj.supabase.co/storage/v1/object/public/vpn5g-config/turkbot/app_sections.json';

  static const Duration _timeout = Duration(seconds: 6);

  /// In-memory cache of the last good version: at most one
  /// network fetch per 10 minutes (the home screen reloads
  /// often). A failed fetch negative-caches the default for
  /// the same window, so a dead network does not hammer the storage host
  /// on every navigation.
  static const Duration _ttl = Duration(minutes: 10);
  static AppSectionsConfig _cached = AppSectionsConfig.defaults();
  static DateTime? _cachedAt;

  /// True when the last fetchSections() call loaded live values
  /// from the repo (false = the default was used).
  static bool lastSectionsOnline = false;

  /// The last loaded config (the default until the first
  /// successful fetch).
  static AppSectionsConfig get current => _cached;

  /// Fetch the section config. On ANY failure returns the full
  /// default (all visible, none locked) — never throws, never
  /// locks the user out. [force] skips the cache and fetches
  /// live (for a future manual refresh).
  static Future<AppSectionsConfig> fetchSections(
      {bool force = false}) async {
    if (!force &&
        _cachedAt != null &&
        DateTime.now().difference(_cachedAt!) < _ttl) {
      // Fresh cache hit: no fetch happened, so the flag keeps
      // whatever the last real fetch reported.
      return _cached;
    }
    lastSectionsOnline = false;
    AppSectionsConfig cfg;
    try {
      final url = '$_url?t='
          '${DateTime.now().millisecondsSinceEpoch}';
      final res = await http
          .get(Uri.parse(url))
          .timeout(_timeout);
      final parsed = res.statusCode == 200
          ? AppSectionsConfig.tryParse(res.body)
          : null;
      if (parsed != null) lastSectionsOnline = true;
      cfg = parsed ?? AppSectionsConfig.defaults();
    } catch (_) {
      cfg = AppSectionsConfig.defaults();
    }
    _cached = cfg;
    _cachedAt = DateTime.now();
    return cfg;
  }

  /// Manual refresh — clears the cache and re-fetches live.
  static Future<AppSectionsConfig> refresh() =>
      fetchSections(force: true);
}
