import '../models/account.dart';

/// The website each provider opens in the app's browser.
/// A user-added custom agent keeps its own URL on the account and
/// always wins over this table.
const providerUrls = {
  'muse': 'https://muse.ai/',
  'grok': 'https://grok.com/',
  'chatgpt': 'https://chatgpt.com/',
};

String providerUrlFor(AgentAccount account) {
  final custom = account.websiteUrl?.trim() ?? '';
  if (custom.isNotEmpty) return custom;
  return providerUrls[account.providerSlug] ?? '';
}
