import '../models/account.dart';

/// The website each provider opens in the app's browser.
/// A user-added custom agent keeps its own URL on the account and
/// always wins over this table.
///
/// Web workspaces (not clones): an app that has a website opens
/// inside TurkBot's in-app browser with its own isolated profile —
/// no virtualization engine, so no clone detection and no ban risk.
/// Multiple accounts of the same provider are supported: each one
/// gets its own profile and its own login.
///
/// NOTE (honest): a provider's "model" is a stored preference for
/// that agent (shown in the chat header's model pill and used by
/// the model picker). TurkBot does NOT call any provider API and
/// does NOT force the service to use that model — the workspace
/// is the service's own website, and the model is chosen in the
/// service's own UI. The stored model is the user's note of which
/// model this agent should use.
class ProviderInfo {
  /// slug used in AgentAccount.providerSlug.
  final String slug;

  /// Persian label shown in menus.
  final String label;

  /// Website opened in the in-app browser. Empty for 'generic'
  /// (the account carries its own URL) and for 'modelgo' (API-key
  /// only — no web workspace; see [kind]).
  final String url;

  /// 'ai' = an AI service (appears in Settings → هوش مصنوعی and
  /// in the model picker), 'app' = a connected app (appears in
  /// the Apps page), 'api' = API-key only, no web workspace.
  final String kind;

  /// True when the service has a free tier / free plan, so the
  /// user can use it without paying (the user's rule: free only).
  final bool isFree;

  /// Model names shown in the model picker for this provider.
  /// Display strings only (see the note above); empty when the
  /// provider has no public model list.
  final List<String> models;

  /// Short Persian description (shown in the Apps / providers
  /// lists). Never a fake capability claim.
  final String description;

  /// Brand colour (ARGB int, e.g. 0xFF229ED9) used for the
  /// service's letter / logo avatar background. The real brand
  /// colour where known, so every service is recognisable even
  /// without its logo file.
  final int brandColor;

  /// Distinctive brand letter / symbol for the letter avatar
  /// (usually the brand's first Latin letter; 1–2 characters).
  /// Shown when there is no profile photo and no logo asset.
  final String brandLetter;

  const ProviderInfo({
    required this.slug,
    required this.label,
    required this.url,
    required this.kind,
    required this.isFree,
    this.models = const [],
    this.description = '',
    required this.brandColor,
    required this.brandLetter,
  });
}

/// Full provider catalog. The order here is the order shown in
/// the AI Providers list and in the Apps page (AI first, then
/// apps), matching the MausBot providers list the user sent
/// (Grok, Kimi, ModelGo, Cursor, Claude, Codex, Gemini, Mistral,
/// Google AI Studio) plus every free provider he asked for.
const List<ProviderInfo> providerCatalog = [
  // ---- AI providers (Settings → هوش مصنوعی) ----
  ProviderInfo(
    slug: 'muse',
    brandColor: 0xFF0082FB,
    brandLetter: 'M',
    label: 'Muse Meta',
    url: 'https://muse.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Muse (پیش‌فرض)'],
    description: 'دستیار هوش مصنوعی متا — ورود با حساب متا',
  ),
  ProviderInfo(
    slug: 'grok',
    brandColor: 0xFF000000,
    brandLetter: 'G',
    label: 'Grok',
    url: 'https://grok.com/',
    kind: 'ai',
    isFree: true,
    models: ['Grok 4.7', 'Grok 4.6', 'Grok 4.5'],
    description: 'هوش مصنوعی ایکس — نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'chatgpt',
    brandColor: 0xFF10A37F,
    brandLetter: 'C',
    label: 'ChatGPT',
    url: 'https://chatgpt.com/',
    kind: 'ai',
    isFree: true,
    models: ['GPT-5', 'GPT-4o'],
    description: 'چت‌جی‌پی‌تی — نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'flow',
    brandColor: 0xFF4285F4,
    brandLetter: 'F',
    label: 'Google Flow',
    url: 'https://labs.google/flow?hl=en',
    kind: 'ai',
    isFree: true,
    models: ['Flow — Veo 3'],
    description: 'ساخت ویدیو با هوش مصنوعی گوگل (Veo)',
  ),
  ProviderInfo(
    slug: 'gemini',
    brandColor: 0xFF7C3AED,
    brandLetter: '✦',
    label: 'Google Gemini',
    url: 'https://gemini.google.com/',
    kind: 'ai',
    isFree: true,
    models: ['Gemini 2.5 Pro', 'Gemini 2.5 Flash'],
    description: 'هوش مصنوعی گوگل — رایگان',
  ),
  ProviderInfo(
    slug: 'kimi',
    brandColor: 0xFF111827,
    brandLetter: 'K',
    label: 'Kimi',
    url: 'https://kimi.moonshot.cn/',
    kind: 'ai',
    isFree: true,
    models: ['kimi-code/k3.1-pro', 'kimi-code/k3.1-pro-highspeed'],
    description: 'کیمی (Moonshot) — رایگان',
  ),
  ProviderInfo(
    slug: 'claude',
    brandColor: 0xFFD97757,
    brandLetter: 'C',
    label: 'Claude',
    url: 'https://claude.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Claude Sonnet 5.1M Thinking', 'Claude Sonnet 5', 'Claude Opus 5'],
    description: 'کلود (Anthropic) — نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'mistral',
    brandColor: 0xFFFF7000,
    brandLetter: 'M',
    label: 'Mistral',
    url: 'https://chat.mistral.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Mistral Large', 'Mistral Medium'],
    description: 'میسترال (Le Chat) — رایگان',
  ),
  ProviderInfo(
    slug: 'aistudio',
    brandColor: 0xFF4285F4,
    brandLetter: 'A',
    label: 'Google AI Studio',
    url: 'https://aistudio.google.com/',
    kind: 'ai',
    isFree: true,
    models: ['Gemini 2.5 Pro', 'Gemini 2.5 Flash'],
    description: 'استودیوی هوش مصنوعی گوگل — رایگان',
  ),
  ProviderInfo(
    slug: 'deepseek',
    brandColor: 0xFF4D6BFE,
    brandLetter: 'D',
    label: 'DeepSeek',
    url: 'https://chat.deepseek.com/',
    kind: 'ai',
    isFree: true,
    models: ['DeepSeek V3', 'DeepSeek R1'],
    description: 'دیپ‌سیک — رایگان',
  ),
  ProviderInfo(
    slug: 'perplexity',
    brandColor: 0xFF20808D,
    brandLetter: 'P',
    label: 'Perplexity',
    url: 'https://www.perplexity.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Perplexity Sonar'],
    description: 'پرپلکسیتی — جست‌وجو با هوش مصنوعی، نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'copilot',
    brandColor: 0xFF0078D4,
    brandLetter: 'C',
    label: 'Copilot',
    url: 'https://copilot.microsoft.com/',
    kind: 'ai',
    isFree: true,
    models: ['Copilot'],
    description: 'کوپایلت مایکروسافت — رایگان',
  ),
  ProviderInfo(
    slug: 'cursor',
    brandColor: 0xFF000000,
    brandLetter: 'C',
    label: 'Cursor',
    url: 'https://www.cursor.com/',
    kind: 'ai',
    isFree: true,
    models: ['Cursor Auto', 'Composer 2.5', 'Composer 2.5 Fast'],
    description: 'کرسر — ویرایشگر کد با هوش مصنوعی، نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'codex',
    brandColor: 0xFF10A37F,
    brandLetter: 'Cx',
    label: 'Codex',
    url: 'https://chatgpt.com/codex',
    kind: 'ai',
    isFree: false,
    models: ['Codex 5.3'],
    description: 'کدکس (OpenAI) — نیاز به اشتراک ChatGPT دارد',
  ),
  ProviderInfo(
    slug: 'modelgo',
    brandColor: 0xFF6B7280,
    brandLetter: 'M',
    label: 'ModelGo (API)',
    url: '',
    kind: 'api',
    isFree: false,
    models: [],
    description: 'فقط با کلید API — فضای کاری وب ندارد؛ کلید در صندوق ذخیره می‌شود',
  ),
  // ---- Connected apps (Apps page) ----
  ProviderInfo(
    slug: 'gmail',
    brandColor: 0xFFEA4335,
    brandLetter: 'G',
    label: 'Gmail',
    url: 'https://gmail.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و ارسال ایمیل',
  ),
  ProviderInfo(
    slug: 'drive',
    brandColor: 0xFF34A853,
    brandLetter: 'D',
    label: 'Google Drive',
    url: 'https://drive.google.com/',
    kind: 'app',
    isFree: true,
    description: 'مرور و مدیریت فایل‌ها',
  ),
  ProviderInfo(
    slug: 'github',
    brandColor: 0xFF181717,
    brandLetter: 'G',
    label: 'GitHub',
    url: 'https://github.com/',
    kind: 'app',
    isFree: true,
    description: 'ریپوها، ایشوها و پول‌ریکوئست‌ها',
  ),
  ProviderInfo(
    slug: 'telegram',
    brandColor: 0xFF229ED9,
    brandLetter: 'T',
    label: 'Telegram',
    url: 'https://web.telegram.org/',
    kind: 'app',
    isFree: true,
    description: 'تلگرام وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'whatsapp',
    brandColor: 0xFF25D366,
    brandLetter: 'W',
    label: 'واتساپ وب',
    url: 'https://web.whatsapp.com/',
    kind: 'app',
    isFree: true,
    description: 'واتساپ وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'rubika',
    brandColor: 0xFFDC2626,
    brandLetter: 'R',
    label: 'Rubika',
    url: 'https://web.rubika.ir/',
    kind: 'app',
    isFree: true,
    description: 'روبیکا وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'instagram',
    brandColor: 0xFFE1306C,
    brandLetter: 'I',
    label: 'Instagram',
    url: 'https://www.instagram.com/',
    kind: 'app',
    isFree: true,
    description: 'اینستاگرام وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'outlook',
    brandColor: 0xFF0078D4,
    brandLetter: 'O',
    label: 'Outlook',
    url: 'https://outlook.live.com/',
    kind: 'app',
    isFree: true,
    description: 'ایمیل و تقویم اوت‌لوک',
  ),
  ProviderInfo(
    slug: 'calendar',
    brandColor: 0xFF4285F4,
    brandLetter: 'C',
    label: 'Google Calendar',
    url: 'https://calendar.google.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و ساخت رویدادها',
  ),
  ProviderInfo(
    slug: 'docs',
    brandColor: 0xFF4285F4,
    brandLetter: 'D',
    label: 'Google Docs',
    url: 'https://docs.google.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و نوشتن سندها',
  ),
  ProviderInfo(
    slug: 'sheets',
    brandColor: 0xFF34A853,
    brandLetter: 'S',
    label: 'Google Sheets',
    url: 'https://sheets.google.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و به‌روزرسانی جدول‌ها',
  ),
  ProviderInfo(
    slug: 'notion',
    brandColor: 0xFF000000,
    brandLetter: 'N',
    label: 'Notion',
    url: 'https://www.notion.so/',
    kind: 'app',
    isFree: true,
    description: 'صفحه‌ها و دیتابیس‌ها',
  ),
  ProviderInfo(
    slug: 'slack',
    brandColor: 0xFF4A154B,
    brandLetter: 'S',
    label: 'Slack',
    url: 'https://app.slack.com/',
    kind: 'app',
    isFree: true,
    description: 'ارسال پیام و خواندن کانال‌ها',
  ),
  ProviderInfo(
    slug: 'linear',
    brandColor: 0xFF5E6AD2,
    brandLetter: 'L',
    label: 'Linear',
    url: 'https://linear.app/',
    kind: 'app',
    isFree: true,
    description: 'ایشوها و پیگیری پروژه',
  ),
  ProviderInfo(
    slug: 'generic',
    brandColor: 0xFF6B7280,
    brandLetter: '؟',
    label: 'وب‌سایت دلخواه (آدرس دستی)',
    url: '',
    kind: 'app',
    isFree: true,
    description: 'هر سایتی با آدرس خودش',
  ),
];

/// Lookup by slug; null when unknown (callers fall back to the raw slug).
ProviderInfo? providerInfoFor(String slug) {
  for (final p in providerCatalog) {
    if (p.slug == slug) return p;
  }
  return null;
}

/// Brand logo assets, by provider slug. Only slugs whose logo
/// was REALLY downloaded (Simple Icons CDN, white glyph) and
/// converted to a verified PNG in `assets/brand/` are listed
/// here — never a guessed file. A slug missing from this map
/// falls back to its brand letter + brand colour (see
/// [brandIdentityForSlug]). Registered in pubspec.yaml under
/// `flutter > assets` (`assets/brand/`).
///
/// Logos are white glyphs on transparency: they are drawn on the
/// service's [ProviderInfo.brandColor] circle, matching the
/// letter-avatar look.
///
/// No logo on the CDN (404 at download time): grok, chatgpt,
/// copilot, codex, modelgo, rubika, outlook, slack, generic.
const Map<String, String> brandAssetPaths = {
  'muse': 'assets/brand/muse.png',
  'flow': 'assets/brand/flow.png',
  'gemini': 'assets/brand/gemini.png',
  'kimi': 'assets/brand/kimi.png',
  'claude': 'assets/brand/claude.png',
  'mistral': 'assets/brand/mistral.png',
  'aistudio': 'assets/brand/aistudio.png',
  'deepseek': 'assets/brand/deepseek.png',
  'perplexity': 'assets/brand/perplexity.png',
  'cursor': 'assets/brand/cursor.png',
  'gmail': 'assets/brand/gmail.png',
  'drive': 'assets/brand/drive.png',
  'github': 'assets/brand/github.png',
  'telegram': 'assets/brand/telegram.png',
  'whatsapp': 'assets/brand/whatsapp.png',
  'instagram': 'assets/brand/instagram.png',
  'calendar': 'assets/brand/calendar.png',
  'docs': 'assets/brand/docs.png',
  'sheets': 'assets/brand/sheets.png',
  'notion': 'assets/brand/notion.png',
  'linear': 'assets/brand/linear.png',
};

/// Everything an avatar needs to draw a service: logo asset
/// when one exists, otherwise the brand letter on the brand
/// colour. Pure Dart (no Flutter import) so unit tests can use
/// it without a widget binding.
class BrandIdentity {
  /// Asset path from [brandAssetPaths], or null when the service
  /// has no downloaded logo.
  final String? assetPath;

  /// 1–2 character letter / symbol for the letter avatar.
  final String letter;

  /// Background colour (ARGB int) for the logo / letter avatar.
  final int colorValue;

  const BrandIdentity({
    required this.assetPath,
    required this.letter,
    required this.colorValue,
  });
}

/// Deterministic fallback palette for unknown slugs (same gold/
/// violet family as the council avatar palette).
const List<int> _unknownSlugPalette = [
  0xFFD4AF37, // gold
  0xFF8B5CF6, // violet
  0xFF34D399, // green
  0xFF60A5FA, // blue
  0xFFF59E0B, // amber
  0xFF14B8A6, // teal
  0xFFF472B6, // pink
  0xFFA78BFA, // lavender
];

/// Brand identity for any slug — always valid, never null.
///
/// Known slug: the catalog's brand colour + letter, plus the
/// logo asset when one was downloaded (see [brandAssetPaths]).
/// Unknown slug: no asset, the first Latin letter of the slug
/// (upper-cased) or its first character, on a deterministic
/// colour hashed from the slug — so a future provider still gets
/// a stable, recognisable avatar instead of a blank circle.
BrandIdentity brandIdentityForSlug(String slug) {
  final info = providerInfoFor(slug);
  if (info != null) {
    return BrandIdentity(
      assetPath: brandAssetPaths[slug],
      letter: info.brandLetter,
      colorValue: info.brandColor,
    );
  }
  final s = slug.trim();
  String letter;
  if (s.isEmpty) {
    letter = '؟';
  } else {
    letter = '؟';
    for (final rune in s.runes) {
      final ch = String.fromCharCode(rune);
      if (RegExp(r'[A-Za-z]').hasMatch(ch)) {
        letter = ch.toUpperCase();
        break;
      }
    }
    if (letter == '؟') letter = s[0];
  }
  var h = 0;
  for (var i = 0; i < s.length; i++) {
    h = (h * 31 + s.codeUnitAt(i)) & 0x7fffffff;
  }
  return BrandIdentity(
    assetPath: null,
    letter: letter,
    colorValue: _unknownSlugPalette[h % _unknownSlugPalette.length],
  );
}

/// AI providers only, in catalog order (Settings → هوش مصنوعی,
/// model picker).
List<ProviderInfo> get aiProviders =>
    providerCatalog.where((p) => p.kind == 'ai').toList();

/// Connected-app providers only, in catalog order (Apps page).
List<ProviderInfo> get appProviders =>
    providerCatalog.where((p) => p.kind == 'app').toList();

/// The website each provider opens in the app's browser.
/// A user-added custom agent keeps its own URL on the account and
/// always wins over this table.
const Map<String, String> providerUrls = {
  'muse': 'https://muse.ai/',
  'grok': 'https://grok.com/',
  'chatgpt': 'https://chatgpt.com/',
  'flow': 'https://labs.google/flow?hl=en',
  'gemini': 'https://gemini.google.com/',
  'kimi': 'https://kimi.moonshot.cn/',
  'claude': 'https://claude.ai/',
  'mistral': 'https://chat.mistral.ai/',
  'aistudio': 'https://aistudio.google.com/',
  'deepseek': 'https://chat.deepseek.com/',
  'perplexity': 'https://www.perplexity.ai/',
  'copilot': 'https://copilot.microsoft.com/',
  'cursor': 'https://www.cursor.com/',
  'codex': 'https://chatgpt.com/codex',
  'gmail': 'https://gmail.com/',
  'drive': 'https://drive.google.com/',
  'github': 'https://github.com/',
  'telegram': 'https://web.telegram.org/',
  'whatsapp': 'https://web.whatsapp.com/',
  'rubika': 'https://web.rubika.ir/',
  'instagram': 'https://www.instagram.com/',
  'outlook': 'https://outlook.live.com/',
  'calendar': 'https://calendar.google.com/',
  'docs': 'https://docs.google.com/',
  'sheets': 'https://sheets.google.com/',
  'notion': 'https://www.notion.so/',
  'slack': 'https://app.slack.com/',
  'linear': 'https://linear.app/',
};

/// Persian label for every provider, shared by the add/edit
/// account dialogs (screens fall back to the raw slug for new providers).
const Map<String, String> providerLabels = {
  'muse': 'Muse Meta',
  'grok': 'Grok',
  'chatgpt': 'ChatGPT',
  'flow': 'Google Flow',
  'gemini': 'Google Gemini',
  'kimi': 'Kimi',
  'claude': 'Claude',
  'mistral': 'Mistral',
  'aistudio': 'Google AI Studio',
  'deepseek': 'DeepSeek',
  'perplexity': 'Perplexity',
  'copilot': 'Copilot',
  'cursor': 'Cursor',
  'codex': 'Codex',
  'modelgo': 'ModelGo (API)',
  'gmail': 'Gmail',
  'drive': 'Google Drive',
  'github': 'GitHub',
  'telegram': 'Telegram',
  'whatsapp': 'واتساپ وب',
  'rubika': 'Rubika',
  'instagram': 'Instagram',
  'outlook': 'Outlook',
  'calendar': 'Google Calendar',
  'docs': 'Google Docs',
  'sheets': 'Google Sheets',
  'notion': 'Notion',
  'slack': 'Slack',
  'linear': 'Linear',
  'generic': 'وب‌سایت دلخواه (آدرس دستی)',
};

String providerUrlFor(AgentAccount account) {
  final custom = account.websiteUrl?.trim() ?? '';
  if (custom.isNotEmpty) return custom;
  return providerUrls[account.providerSlug] ?? '';
}

/// Finding 56: fallback for an unknown custom provider slug.
/// Returns the account's typed URL when it has one; otherwise
/// null, so the caller must ASK the user for the site's address
/// (dialog) instead of dead-ending with NO_URL.
String? providerUrlOrNull(AgentAccount account) {
  final url = providerUrlFor(account);
  return url.isEmpty ? null : url;
}

/// Provider status, computed from the user's REAL accounts —
/// never a hardcoded status.
///
/// - 'ready': at least one account of this provider is connected.
/// - 'needs_attention': no connected account, but at least one
///   account exists and its login expired (needs re-login).
/// - 'not_set_up': no account of this provider at all.
/// - 'api_key': API-key-only providers (ModelGo) — set up means a
///   key with this provider's name exists in the Vault.
String providerStatusFor(List<AgentAccount> accounts, String slug,
    {bool hasApiKey = false}) {
  final info = providerInfoFor(slug);
  if (info != null && info.kind == 'api') {
    // A stored key is NOT proof it works (D35): the app never
    // calls any provider API. 'api_key' = key saved, not verified.
    return hasApiKey ? 'api_key' : 'not_set_up';
  }
  final mine = accounts.where((a) => a.providerSlug == slug).toList();
  if (mine.any((a) => a.status == 'connected')) return 'ready';
  if (mine.any((a) => a.status == 'expired')) return 'needs_attention';
  if (mine.isNotEmpty) return 'needs_attention';
  return 'not_set_up';
}

/// Persian label for a provider status value.
String providerStatusLabel(String status) {
  switch (status) {
    case 'ready':
      return 'آماده';
    case 'needs_attention':
      return 'نیاز به توجه';
    case 'api_key':
      return 'کلید ذخیره شده (تایید نشده)';
    default:
      return 'تنظیم نشده';
  }
}
