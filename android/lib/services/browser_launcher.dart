import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_custom_tabs/flutter_custom_tabs.dart' as custom_tabs;
import 'package:url_launcher/url_launcher.dart';
import '../models/account.dart';
import 'provider_urls.dart';
import 'settings_service.dart';
import '../screens/workspace_screen.dart';

/// Opens the URL in Kiwi Browser (Android), the mobile browser that
/// installs real Chrome extensions — phone Chrome itself does not.
/// Returns false when Kiwi is not installed.
Future<bool> openInKiwi(String url) async {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    await AndroidIntent(
      action: 'action_view',
      data: url,
      package: 'com.kiwibrowser.browser',
    ).launch();
    return true;
  } catch (_) {
    return false;
  }
}

/// Opens a provider the way the user asked for: real Chrome by default.
///
/// On Android the page opens in a Chrome Custom Tab — the actual
/// Chrome engine, inside the app's flow, with the user's real Chrome
/// session and cookies — so login pages load without the WebView
/// restrictions that kept failing (blocked display, ERR_CACHE_MISS).
/// Closing the tab returns straight to the app.
///
/// On Windows there are no Custom Tabs, so Chrome means the system
/// browser (usually Chrome). The in-app WebView screen is still
/// available when the user picks "مرورگر داخلی" in Settings.
Future<void> openProvider(
  BuildContext context,
  AgentAccount account, {
  bool forceWebView = false,
}) async {
  final url = providerUrlFor(account);
  if (url.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('برای این حساب آدرسی ثبت نشده است.')),
    );
    return;
  }
  final settings = await AppSettingsStore().load();
  final useWebView = forceWebView || settings.browserChoice == 'webview';
  if (!useWebView && settings.browserChoice == 'kiwi') {
    final opened = await openInKiwi(url);
    if (opened) return;
    // Kiwi not installed: say so and fall back to Chrome.
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('مرورگر کیوی نصب نیست؛ با کروم باز می‌شود.')),
      );
    }
  }
  if (!useWebView) {
    try {
      await openInChrome(url);
      return;
    } catch (_) {
      // Chrome unavailable: fall through to the WebView.
    }
  }
  if (context.mounted) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WorkspaceScreen(account: account)),
    );
  }
}

/// Opens the same URL in Chrome: Custom Tab on Android, the system
/// default browser (usually Chrome) everywhere else.
Future<void> openInChrome(String url) async {
  if (url.isEmpty) return;
  final uri = Uri.parse(url);
  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      await custom_tabs.launchUrl(uri);
      return;
    } catch (_) {
      // fall through to the external browser
    }
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
