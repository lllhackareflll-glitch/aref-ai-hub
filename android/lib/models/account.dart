/// One AI account. No passwords are stored here — only metadata.
/// Sessions live in flutter_secure_storage, encrypted by the OS keystore.
class AgentAccount {
  final String id;
  final String providerSlug; // muse | grok | chatgpt | generic
  final String displayName;
  final String status; // needs_login | connected | paused | expired
  final String region; // e.g. US-TX
  final DateTime? lastActivityAt;

  const AgentAccount({
    required this.id,
    required this.providerSlug,
    required this.displayName,
    this.status = 'needs_login',
    this.region = 'US-TX',
    this.lastActivityAt,
  });

  factory AgentAccount.fromJson(Map<String, dynamic> j) => AgentAccount(
        id: j['id'] as String,
        providerSlug: j['provider_slug'] as String,
        displayName: j['display_name'] as String,
        status: j['status'] as String? ?? 'needs_login',
        region: j['region'] as String? ?? 'US-TX',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider_slug': providerSlug,
        'display_name': displayName,
        'status': status,
        'region': region,
      };
}
