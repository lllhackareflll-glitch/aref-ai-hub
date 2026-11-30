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
    this.model,
    this.departmentId,
    this.pinned = false,
    this.hidden = false,
    this.unread = false,
    this.avatarColor,
    this.instructions,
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
    String? model,
    String? departmentId,
    bool? pinned,
    bool? hidden,
    bool? unread,
    int? avatarColor,
    String? instructions,
    bool clearModel = false,
    bool clearDepartment = false,
    bool clearAvatarColor = false,
    bool clearInstructions = false,
    bool clearWebsiteUrl = false,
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
      );

  /// Lenient decode: wrong-typed or missing optional fields fall
  /// back to defaults instead of throwing. Only a missing/empty id
  /// is truly unusable and throws — callers skip such an entry
  /// (see ApiClient) instead of failing the whole list.
  factory AgentAccount.fromJson(Map<String, dynamic> j) {
    final id = (j['id'] as Object?)?.toString() ?? '';
    if (id.isEmpty) throw ArgumentError('account without id');
    return AgentAccount(
      id: id,
      providerSlug:
          (j['provider_slug'] as Object?)?.toString() ?? 'generic',
      displayName: (j['display_name'] as Object?)?.toString() ?? '',
      status: (j['status'] as Object?)?.toString() ?? 'needs_login',
      region: (j['region'] as Object?)?.toString() ?? 'US-TX',
      websiteUrl: (j['website_url'] as Object?)?.toString(),
      browser: (j['browser'] as Object?)?.toString() ?? 'auto',
      requireVpn: j['require_vpn'] as bool? ?? false,
      model: (j['model'] as Object?)?.toString(),
      departmentId: (j['department_id'] as Object?)?.toString(),
      pinned: j['pinned'] as bool? ?? false,
      hidden: j['hidden'] as bool? ?? false,
      unread: j['unread'] as bool? ?? false,
      avatarColor: (j['avatar_color'] as num?)?.toInt(),
      instructions: (j['instructions'] as Object?)?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider_slug': providerSlug,
        'display_name': displayName,
        'status': status,
        'region': region,
        'website_url': websiteUrl,
        'browser': browser,
        'require_vpn': requireVpn,
        'model': model,
        'department_id': departmentId,
        'pinned': pinned,
        'hidden': hidden,
        'unread': unread,
        'avatar_color': avatarColor,
        'instructions': instructions,
      };
}
