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

  const ProviderInfo({
    required this.slug,
    required this.label,
    required this.url,
    required this.kind,
    required this.isFree,
    this.models = const [],
    this.description = '',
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
    label: 'Muse Meta',
    url: 'https://muse.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Muse (پیش‌فرض)'],
    description: 'دستیار هوش مصنوعی متا — ورود با حساب متا',
  ),
  ProviderInfo(
    slug: 'grok',
    label: 'Grok',
    url: 'https://grok.com/',
    kind: 'ai',
    isFree: true,
    models: ['Grok 4.7', 'Grok 4.6', 'Grok 4.5'],
    description: 'هوش مصنوعی ایکس — نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'chatgpt',
    label: 'ChatGPT',
    url: 'https://chatgpt.com/',
    kind: 'ai',
    isFree: true,
    models: ['GPT-5', 'GPT-4o'],
    description: 'چت‌جی‌پی‌تی — نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'flow',
    label: 'Google Flow',
    url: 'https://labs.google/flow',
    kind: 'ai',
    isFree: true,
    models: ['Flow — Veo 3'],
    description: 'ساخت ویدیو با هوش مصنوعی گوگل (Veo)',
  ),
  ProviderInfo(
    slug: 'gemini',
    label: 'Google Gemini',
    url: 'https://gemini.google.com/',
    kind: 'ai',
    isFree: true,
    models: ['Gemini 2.5 Pro', 'Gemini 2.5 Flash'],
    description: 'هوش مصنوعی گوگل — رایگان',
  ),
  ProviderInfo(
    slug: 'kimi',
    label: 'Kimi',
    url: 'https://kimi.moonshot.cn/',
    kind: 'ai',
    isFree: true,
    models: ['kimi-code/k3.1-pro', 'kimi-code/k3.1-pro-highspeed'],
    description: 'کیمی (Moonshot) — رایگان',
  ),
  ProviderInfo(
    slug: 'claude',
    label: 'Claude',
    url: 'https://claude.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Claude Sonnet 5.1M Thinking', 'Claude Sonnet 5', 'Claude Opus 5'],
    description: 'کلود (Anthropic) — نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'mistral',
    label: 'Mistral',
    url: 'https://chat.mistral.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Mistral Large', 'Mistral Medium'],
    description: 'میسترال (Le Chat) — رایگان',
  ),
  ProviderInfo(
    slug: 'aistudio',
    label: 'Google AI Studio',
    url: 'https://aistudio.google.com/',
    kind: 'ai',
    isFree: true,
    models: ['Gemini 2.5 Pro', 'Gemini 2.5 Flash'],
    description: 'استودیوی هوش مصنوعی گوگل — رایگان',
  ),
  ProviderInfo(
    slug: 'deepseek',
    label: 'DeepSeek',
    url: 'https://chat.deepseek.com/',
    kind: 'ai',
    isFree: true,
    models: ['DeepSeek V3', 'DeepSeek R1'],
    description: 'دیپ‌سیک — رایگان',
  ),
  ProviderInfo(
    slug: 'perplexity',
    label: 'Perplexity',
    url: 'https://www.perplexity.ai/',
    kind: 'ai',
    isFree: true,
    models: ['Perplexity Sonar'],
    description: 'پرپلکسیتی — جست‌وجو با هوش مصنوعی، نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'copilot',
    label: 'Copilot',
    url: 'https://copilot.microsoft.com/',
    kind: 'ai',
    isFree: true,
    models: ['Copilot'],
    description: 'کوپایلت مایکروسافت — رایگان',
  ),
  ProviderInfo(
    slug: 'cursor',
    label: 'Cursor',
    url: 'https://www.cursor.com/',
    kind: 'ai',
    isFree: true,
    models: ['Cursor Auto', 'Composer 2.5', 'Composer 2.5 Fast'],
    description: 'کرسر — ویرایشگر کد با هوش مصنوعی، نسخه رایگان دارد',
  ),
  ProviderInfo(
    slug: 'codex',
    label: 'Codex',
    url: 'https://chatgpt.com/codex',
    kind: 'ai',
    isFree: false,
    models: ['Codex 5.3'],
    description: 'کدکس (OpenAI) — نیاز به اشتراک ChatGPT دارد',
  ),
  ProviderInfo(
    slug: 'modelgo',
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
    label: 'Gmail',
    url: 'https://mail.google.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و ارسال ایمیل',
  ),
  ProviderInfo(
    slug: 'drive',
    label: 'Google Drive',
    url: 'https://drive.google.com/',
    kind: 'app',
    isFree: true,
    description: 'مرور و مدیریت فایل‌ها',
  ),
  ProviderInfo(
    slug: 'github',
    label: 'GitHub',
    url: 'https://github.com/',
    kind: 'app',
    isFree: true,
    description: 'ریپوها، ایشوها و پول‌ریکوئست‌ها',
  ),
  ProviderInfo(
    slug: 'telegram',
    label: 'Telegram',
    url: 'https://web.telegram.org/',
    kind: 'app',
    isFree: true,
    description: 'تلگرام وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'whatsapp',
    label: 'WhatsApp',
    url: 'https://web.whatsapp.com/',
    kind: 'app',
    isFree: true,
    description: 'واتساپ وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'rubika',
    label: 'Rubika',
    url: 'https://web.rubika.ir/',
    kind: 'app',
    isFree: true,
    description: 'روبیکا وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'instagram',
    label: 'Instagram',
    url: 'https://www.instagram.com/',
    kind: 'app',
    isFree: true,
    description: 'اینستاگرام وب — مدیریت و پاسخ از داخل اپ',
  ),
  ProviderInfo(
    slug: 'outlook',
    label: 'Outlook',
    url: 'https://outlook.live.com/',
    kind: 'app',
    isFree: true,
    description: 'ایمیل و تقویم اوت‌لوک',
  ),
  ProviderInfo(
    slug: 'calendar',
    label: 'Google Calendar',
    url: 'https://calendar.google.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و ساخت رویدادها',
  ),
  ProviderInfo(
    slug: 'docs',
    label: 'Google Docs',
    url: 'https://docs.google.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و نوشتن سندها',
  ),
  ProviderInfo(
    slug: 'sheets',
    label: 'Google Sheets',
    url: 'https://sheets.google.com/',
    kind: 'app',
    isFree: true,
    description: 'خواندن و به‌روزرسانی جدول‌ها',
  ),
  ProviderInfo(
    slug: 'notion',
    label: 'Notion',
    url: 'https://www.notion.so/',
    kind: 'app',
    isFree: true,
    description: 'صفحه‌ها و دیتابیس‌ها',
  ),
  ProviderInfo(
    slug: 'slack',
    label: 'Slack',
    url: 'https://app.slack.com/',
    kind: 'app',
    isFree: true,
    description: 'ارسال پیام و خواندن کانال‌ها',
  ),
  ProviderInfo(
    slug: 'linear',
    label: 'Linear',
    url: 'https://linear.app/',
    kind: 'app',
    isFree: true,
    description: 'ایشوها و پیگیری پروژه',
  ),
  ProviderInfo(
    slug: 'generic',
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
  'flow': 'https://labs.google/flow',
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
  'gmail': 'https://mail.google.com/',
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
  'whatsapp': 'WhatsApp',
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
