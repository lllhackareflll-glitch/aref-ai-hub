import '../services/safe_decode.dart';

/// One AI account. No passwords are stored here — only metadata.
/// Sessions live in flutter_secure_storage, encrypted by the OS keystore.
class AgentAccount {
  final String id;
  final String providerSlug; // see provider_urls.dart providerCatalog
  final String displayName;
  final String status; // needs_login | connected | paused | expired
  final String region; // e.g. US-TX
  final DateTime? lastActivityAt;
  /// Custom website for a user-added agent (providerSlug 'generic').
  /// When set, it wins over the built-in provider URL table.
  final String? websiteUrl;
  /// Which EXTERNAL browser opens this account when the user taps
  /// "open externally": 'auto' (global setting), 'chrome', 'kiwi' or
  /// 'firefox'. The main in-app browser is ALWAYS this account's own
  /// isolated profile (see profileName) — this field never chooses
  /// the in-app browser anymore. Legacy 'webview' values stored by
  /// older versions resolve to Chrome (see resolveExternalBrowser).
  final String browser;
  /// VPN kill switch: when true, this account's browser NEVER loads
  /// unless a VPN is active (checked by VpnGuardService before any
  /// controller is created or URL is loaded). Default false.
  /// Stored in the account JSON, so it survives app restarts and
  /// applies to old accounts as false.
  final bool requireVpn;
  /// Per-section VPN tunnel tick (Aref 2026-12-13): true = this
  /// section uses the VPN tunnel/proxy; false = bypass, direct
  /// connection, no VPN gate, no geo spoof. Default true.
  /// Persisted in account JSON.
  final bool useVpnTunnel;
  /// Block WebRTC peer connections for this account (default true).
  /// Turning it off lets in-browser voice/video calls work, but a
  /// site can then discover the real IP through ICE candidates
  /// (D18) — the toggle must carry that warning in the UI.
  final bool blockWebRtc;
  /// The model this agent should use, as chosen in the model
  /// picker (a display name, e.g. 'Grok 4.7'). Null = the
  /// provider's default (Auto). Stored preference only: TurkBot
  /// calls no provider API, so the workspace is the service's own
  /// website and the model is picked in the service's own UI.
  final String? model;
  /// Department (grouping) this agent belongs to, or null for
  /// ungrouped. Departments live in DepartmentStore; a missing
  /// department id is treated as ungrouped, never an error.
  final String? departmentId;
  /// Pinned agents show at the top of the sidebar roster.
  final bool pinned;
  /// Hidden agents do not show in the sidebar roster (they can be
  /// shown again from agent settings). Never deleted by hiding.
  final bool hidden;
  /// Set when there is something new for this agent (e.g. a
  /// conference reply recorded for it, or a reminder). Cleared
  /// when the agent's chat is opened.
  final bool unread;
  /// Avatar background colour (ARGB int) chosen in agent settings.
  /// Null = a deterministic colour derived from the id.
  final int? avatarColor;
  /// The agent's job, in the user's own words (set in agent
  /// settings or from a template). Shown in the chat header
  /// greeting and in the agent's profile — never sent anywhere.
  final String? instructions;
  /// Per-account location choice for this account's workspace
  /// (see GeoSpoofSettings.presetLabels). Null = follow the
  /// global geo setting; 'off' = no spoof (the site sees the
  /// real location, so e.g. WhatsApp defaults to the user's own
  /// country instead of America). Stored in the account JSON.
  final String? geoPreset;
  /// Path of the account's profile photo, copied into the app's
  /// own documents dir by AvatarService (never a raw gallery /
  /// download path — those break when the file moves). Null =
  /// the current letter + avatarColorValue avatar.
  final String? avatarPath;
  /// Custom app icon for THIS account only (photo or GIF, same
  /// AvatarService copy rule as [avatarPath]). It overrides the
  /// service's brand logo on the app tiles, and is stored on the
  /// account — never on the provider — so it can never leak to
  /// another account of the same service. Null = the brand logo
  /// (or the profile photo, which always wins over the icon).
  final String? customIconPath;
  /// Desktop mode: the in-app browser sends a desktop Chrome
  /// user agent for this account instead of the platform
  /// WebView's own UA. WhatsApp Web needs it — a mobile UA never
  /// shows its QR login. Default false (D20: every other account
  /// keeps the platform UA).
  final bool desktopMode;

  /// True once the user explicitly toggled desktop mode for
  /// this section (1.1.64): their choice then wins over the
  /// messenger-host default, including turning it OFF.
  final bool desktopModeSet;

  /// True when the workspace for [url] must use a desktop Chrome
  /// user agent: the account opted into desktop mode, or the site
  /// is WhatsApp Web (its QR login never appears under a mobile
  /// UA). Pure helper, unit-tested in whatsapp_web_test.dart.
  static bool needsDesktopUserAgent(
      {required bool desktopMode,
      bool desktopModeSet = false,
      required String url}) {
    // WhatsApp Web always desktop UA (1.1.67, Aref 19:53):
    // turning desktop mode off redirected to create-account
    // page and locked login both web and app paths.
    final host0 = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    if (host0 == 'web.whatsapp.com') return true;
    // Explicit user toggle wins (1.1.64), on or off.
    if (desktopModeSet) return desktopMode;
    if (desktopMode) return true;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    // Desktop UA for the messenger/webmail logins (1.1.54): with a
    // mobile WebView UA, WhatsApp Web refuses to load, Telegram
    // Web serves a cut-down page, and Google sign-in is blocked
    // as an embedded webview (disallowed_useragent). A desktop UA
    // makes these logins behave like a computer browser.
    const desktopHosts = {
      'web.whatsapp.com',
      'web.telegram.org',
      'mail.google.com',
      'accounts.google.com',
      'www.instagram.com',
      // Region-locked AI tools (1.1.67): a mobile WebView UA
      // makes Google sign-in refuse (disallowed_useragent) and
      // Flow serve its unsupported-country page; desktop UA
      // behaves like a computer browser.
      'labs.google',
      'flow.google.com',
      'gemini.google.com',
      'grok.com',
    };
    return desktopHosts.contains(host);
  }

  /// Providers that region-lock by IP/account region (1.1.67):
  /// Google Flow/Gemini and Grok serve an unsupported-country
  /// page from Iran. These sections must default to geo spoof
  /// synced with the VPN exit + VPN kill switch, otherwise one
  /// load with an Iran IP plants region cookies that keep the
  /// block even after the VPN connects.
  static const regionLockedSlugs = {'flow', 'gemini', 'grok'};

  bool get isRegionLocked => regionLockedSlugs.contains(providerSlug);

  /// Effective geo preset: explicit user choice wins; a
  /// region-locked section with no choice defaults to auto-vpn
  /// instead of silently following the (usually off) global.
  String? get effectiveGeoPreset =>
      geoPreset ?? (isRegionLocked ? 'auto-vpn' : null);

  /// Effective VPN gate: region-locked sections never load
  /// without VPN (unless tunnel tick off / user override).
  bool get effectiveRequireVpn => requireVpn || isRegionLocked;

  /// Country heading for grouping webs/agents by selected
  /// country (Aref 2026-12-13 19:34): آمریکا → وب‌ها/ایجنت‌ها.
  String get countryLabelFa {
    const byPreset = {
      'us-ny': 'آمریکا', 'us-tx': 'آمریکا', 'us-ca': 'آمریکا',
      'ir': 'ایران', 'gb': 'انگلستان', 'ae': 'امارات',
      'sa': 'عربستان', 'qa': 'قطر', 'tr': 'ترکیه', 'iq': 'عراق',
      'af': 'افغانستان', 'pk': 'پاکستان', 'de': 'آلمان',
      'fr': 'فرانسه', 'nl': 'هلند', 'ch': 'سوئیس', 'it': 'ایتالیا',
      'es': 'اسپانیا', 'se': 'سوئد', 'pl': 'لهستان', 'ua': 'اوکراین',
      'ru': 'روسیه', 'ca': 'کانادا', 'br': 'برزیل', 'cn': 'چین',
      'jp': 'ژاپن', 'kr': 'کره جنوبی', 'in': 'هند', 'au': 'استرالیا',
      'eg': 'مصر', 'auto-vpn': 'هماهنگ با کشور VPN',
      'off': 'بدون جعل موقعیت',
    };
    final preset = effectiveGeoPreset;
    if (preset != null && byPreset.containsKey(preset)) {
      return byPreset[preset]!;
    }
    final cc = region.split('-').first.toUpperCase();
    const byCc = {'US': 'آمریکا', 'IR': 'ایران', 'GB': 'انگلستان',
      'DE': 'آلمان', 'FR': 'فرانسه', 'NL': 'هلند', 'TR': 'ترکیه',
      'AE': 'امارات', 'CA': 'کانادا'};
    return byCc[cc] ?? (region.isEmpty ? 'بدون کشور' : region);
  }

  /// Stable, isolated browser-profile name for this account.
  ///
  /// webview_all named profiles must be 1–64 ASCII letters, digits,
  /// underscores or hyphens, and a stable name reopens the same
  /// persistent store after an app restart. The profile is what makes
  /// two accounts of the same provider truly separate logins: each
  /// profile owns its own cookies, localStorage, IndexedDB and cache.
  String get profileName {
    final safe = id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final name = 'acc_$safe';
    return name.length <= 64 ? name : name.substring(0, 64);
  }

  /// A stable avatar colour for this account. Either the colour
  /// the user picked, or a deterministic one from a small palette
  /// (so the same account always gets the same colour).
  int get avatarColorValue {
    if (avatarColor != null) return avatarColor!;
    const palette = [
      0xFF8B5CF6, // violet
      0xFF34D399, // green
      0xFF60A5FA, // blue
      0xFFF59E0B, // amber
      0xFF14B8A6, // teal
      0xFFF472B6, // pink
      0xFFF87171, // red
      0xFFA78BFA, // lavender
    ];
    var h = 0;
    for (var i = 0; i < id.length; i++) {
      h = (h * 31 + id.codeUnitAt(i)) & 0x7fffffff;
    }
    return palette[h % palette.length];
  }

  /// First letter of the display name (or '؟'), for the avatar.
  String get avatarLetter {
    final t = displayName.trim();
    return t.isEmpty ? '؟' : t[0];
  }

  const AgentAccount({
    required this.id,
    required this.providerSlug,
    required this.displayName,
    this.status = 'needs_login',
    this.region = 'US-TX',
    this.lastActivityAt,
    this.websiteUrl,
    this.browser = 'auto',
    this.requireVpn = false,
    this.useVpnTunnel = true,
    this.blockWebRtc = true,
    this.model,
    this.departmentId,
    this.pinned = false,
    this.hidden = false,
    this.unread = false,
    this.avatarColor,
    this.instructions,
    this.geoPreset,
    this.avatarPath,
    this.customIconPath,
    this.desktopMode = false,
    this.desktopModeSet = false,
  });

  AgentAccount copyWith({
    String? providerSlug,
    String? displayName,
    String? status,
    String? region,
    DateTime? lastActivityAt,
    String? websiteUrl,
    String? browser,
    bool? requireVpn,
    bool? useVpnTunnel,
    bool? blockWebRtc,
    String? model,
    String? departmentId,
    bool? pinned,
    bool? hidden,
    bool? unread,
    int? avatarColor,
    String? instructions,
    String? geoPreset,
    String? avatarPath,
    String? customIconPath,
    bool? desktopMode,
    bool? desktopModeSet,
    bool clearModel = false,
    bool clearDepartment = false,
    bool clearAvatarColor = false,
    bool clearInstructions = false,
    bool clearWebsiteUrl = false,
    bool clearGeoPreset = false,
    bool clearAvatarPath = false,
    bool clearCustomIconPath = false,
  }) =>
      AgentAccount(
        id: id,
        providerSlug: providerSlug ?? this.providerSlug,
        displayName: displayName ?? this.displayName,
        status: status ?? this.status,
        region: region ?? this.region,
        lastActivityAt: lastActivityAt ?? this.lastActivityAt,
        websiteUrl:
            clearWebsiteUrl ? null : (websiteUrl ?? this.websiteUrl),
        browser: browser ?? this.browser,
        requireVpn: requireVpn ?? this.requireVpn,
        useVpnTunnel: useVpnTunnel ?? this.useVpnTunnel,
        blockWebRtc: blockWebRtc ?? this.blockWebRtc,
        model: clearModel ? null : (model ?? this.model),
        departmentId:
            clearDepartment ? null : (departmentId ?? this.departmentId),
        pinned: pinned ?? this.pinned,
        hidden: hidden ?? this.hidden,
        unread: unread ?? this.unread,
        avatarColor:
            clearAvatarColor ? null : (avatarColor ?? this.avatarColor),
        instructions:
            clearInstructions ? null : (instructions ?? this.instructions),
        geoPreset:
            clearGeoPreset ? null : (geoPreset ?? this.geoPreset),
        avatarPath:
            clearAvatarPath ? null : (avatarPath ?? this.avatarPath),
        customIconPath: clearCustomIconPath
            ? null
            : (customIconPath ?? this.customIconPath),
        desktopMode: desktopMode ?? this.desktopMode,
        desktopModeSet: desktopModeSet ?? this.desktopModeSet,
      );

  /// Lenient decode: wrong-typed or missing optional fields fall
  /// back to defaults instead of throwing. Only a missing/empty id
  /// is truly unusable and throws — callers skip such an entry
  /// (see ApiClient) instead of failing the whole list.
  factory AgentAccount.fromJson(Map<String, dynamic> j) {
    final id = (j['id'] as Object?)?.toString() ?? '';
    if (id.isEmpty) throw ArgumentError('account without id');
    DateTime? lastActivity;
    final lastRaw = (j['last_activity_at'] as Object?)?.toString();
    if (lastRaw != null && lastRaw.isNotEmpty) {
      lastActivity = DateTime.tryParse(lastRaw);
    }
    return AgentAccount(
      id: id,
      providerSlug:
          (j['provider_slug'] as Object?)?.toString() ?? 'generic',
      displayName: (j['display_name'] as Object?)?.toString() ?? '',
      status: (j['status'] as Object?)?.toString() ?? 'needs_login',
      region: (j['region'] as Object?)?.toString() ?? 'US-TX',
      lastActivityAt: lastActivity,
      websiteUrl: (j['website_url'] as Object?)?.toString(),
      browser: (j['browser'] as Object?)?.toString() ?? 'auto',
      requireVpn: safeBool(j['require_vpn']),
      useVpnTunnel: safeBool(j['use_vpn_tunnel'], true),
      blockWebRtc: safeBool(j['block_webrtc'], true),
      model: (j['model'] as Object?)?.toString(),
      departmentId: (j['department_id'] as Object?)?.toString(),
      pinned: safeBool(j['pinned']),
      hidden: safeBool(j['hidden']),
      unread: safeBool(j['unread']),
      avatarColor: safeIntOrNull(j['avatar_color']),
      instructions: (j['instructions'] as Object?)?.toString(),
      geoPreset: (j['geo_preset'] as Object?)?.toString(),
      avatarPath: safeStrOrNull(j['avatar_path']),
      customIconPath: safeStrOrNull(j['custom_icon_path']),
      desktopMode: safeBool(j['desktop_mode']),
      desktopModeSet: safeBool(j['desktop_mode_set']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider_slug': providerSlug,
        'display_name': displayName,
        'status': status,
        'region': region,
        'last_activity_at': lastActivityAt?.toIso8601String(),
        'website_url': websiteUrl,
        'browser': browser,
        'require_vpn': requireVpn,
        'use_vpn_tunnel': useVpnTunnel,
        'block_webrtc': blockWebRtc,
        'model': model,
        'department_id': departmentId,
        'pinned': pinned,
        'hidden': hidden,
        'unread': unread,
        'avatar_color': avatarColor,
        'instructions': instructions,
        'geo_preset': geoPreset,
        'avatar_path': avatarPath,
        'custom_icon_path': customIconPath,
        'desktop_mode': desktopMode,
        'desktop_mode_set': desktopModeSet,
      };
}
