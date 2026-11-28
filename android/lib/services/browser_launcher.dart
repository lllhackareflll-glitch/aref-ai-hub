import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_custom_tabs/flutter_custom_tabs.dart' as custom_tabs;
import 'package:url_launcher/url_launcher.dart';
import '../models/account.dart';
import 'provider_urls.dart';
import '../screens/workspace_screen.dart';

/// Opens a provider the way the user asked for: real Chrome.
///
/// On Android the page opens in a Chrome Custom Tab — the actual
/// Chrome engine, inside the app's flow, with the user's real Chrome
/// session and cookies — so login pages load without the WebView
/// restrictions that kept failing (blocked display, ERR_CACHE_MISS).
/// Closing the tab returns straight to the app.
///
/// On Windows there are no Custom Tabs, so the in-app WebView screen
/// is used instead (with an "open in Chrome" button on it).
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
  if (!forceWebView && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await custom_tabs.launchUrl(Uri.parse(url));
      return;
    } catch (_) {
      // No Chrome/Custom Tabs available: fall through to the WebView.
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
