/// One AI account. No passwords are stored here — only metadata.
/// Sessions live in flutter_secure_storage, encrypted by the OS keystore.
class AgentAccount {
  final String id;
  final String providerSlug; // muse | grok | chatgpt | flow | gmail | outlook | generic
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
  });

  factory AgentAccount.fromJson(Map<String, dynamic> j) => AgentAccount(
        id: j['id'] as String,
        providerSlug: j['provider_slug'] as String,
        displayName: j['display_name'] as String,
        status: j['status'] as String? ?? 'needs_login',
        region: j['region'] as String? ?? 'US-TX',
        websiteUrl: j['website_url'] as String?,
        browser: j['browser'] as String? ?? 'auto',
        requireVpn: j['require_vpn'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider_slug': providerSlug,
        'display_name': displayName,
        'status': status,
        'region': region,
        'website_url': websiteUrl,
        'browser': browser,
        'require_vpn': requireVpn,
      };
}
