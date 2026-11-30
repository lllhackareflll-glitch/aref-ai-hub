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
const providerUrls = {
  'muse': 'https://muse.ai/',
  'grok': 'https://grok.com/',
  'chatgpt': 'https://chatgpt.com/',
  'flow': 'https://labs.google/flow',
  'gmail': 'https://mail.google.com/',
  'outlook': 'https://outlook.live.com/',
};

/// Persian label for every provider, shared by the add/edit
/// account dialogs (the Agents/Analytics screens keep their own
/// copies and fall back to the raw slug for new providers).
const providerLabels = {
  'muse': 'Muse Meta',
  'grok': 'Grok',
  'chatgpt': 'ChatGPT',
  'flow': 'Google Flow',
  'gmail': 'Gmail',
  'outlook': 'Outlook',
  'generic': 'وب‌سایت دلخواه (آدرس دستی)',
};

String providerUrlFor(AgentAccount account) {
  final custom = account.websiteUrl?.trim() ?? '';
  if (custom.isNotEmpty) return custom;
  return providerUrls[account.providerSlug] ?? '';
}
