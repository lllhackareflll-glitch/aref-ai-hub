/// One AI account. No passwords are stored here — only metadata.
/// Sessions live in flutter_secure_storage, encrypted by the OS keystore.
class AgentAccount {
  final String id;
  final String providerSlug; // muse | grok | chatgpt | generic
  final String displayName;
  final String status; // needs_login | connected | paused | expired
  final String region; // e.g. US-TX
  final DateTime? lastActivityAt;
  /// Custom website for a user-added agent (providerSlug 'generic').
  /// When set, it wins over the built-in provider URL table.
  final String? websiteUrl;
  /// Which browser opens this account: 'auto' (global setting),
  /// 'chrome', 'kiwi', 'firefox' or 'webview'. Each account needs its
  /// own browser/profile to stay a separate login — one shared browser
  /// shows the same logged-in session for every account.
  final String browser;

  const AgentAccount({
    required this.id,
    required this.providerSlug,
    required this.displayName,
    this.status = 'needs_login',
    this.region = 'US-TX',
    this.lastActivityAt,
    this.websiteUrl,
    this.browser = 'auto',
  });

  factory AgentAccount.fromJson(Map<String, dynamic> j) => AgentAccount(
        id: j['id'] as String,
        providerSlug: j['provider_slug'] as String,
        displayName: j['display_name'] as String,
        status: j['status'] as String? ?? 'needs_login',
        region: j['region'] as String? ?? 'US-TX',
        websiteUrl: j['website_url'] as String?,
        browser: j['browser'] as String? ?? 'auto',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider_slug': providerSlug,
        'display_name': displayName,
        'status': status,
        'region': region,
        'website_url': websiteUrl,
        'browser': browser,
      };
}
