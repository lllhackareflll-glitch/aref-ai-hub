/// Resolves which EXTERNAL browser opens an account when the user
/// explicitly taps "open externally" (باز کردن خارجی).
///
/// The main in-app browser is always the account's own isolated
/// profile (see ProfileBrowserService) — this choice only applies to
/// the deliberate external launch. 'auto' follows the global setting.
/// Legacy 'webview' values (from older versions, where it meant the
/// in-app browser) and anything unknown fall back to Chrome, so an
/// old stored account never silently opens the shared WebView.
String resolveExternalBrowser({
  required String accountBrowser,
  required String globalChoice,
}) {
  final choice = accountBrowser == 'auto' ? globalChoice : accountBrowser;
  switch (choice) {
    case 'kiwi':
    case 'firefox':
    case 'chrome':
      return choice;
    default:
      return 'chrome';
  }
}
