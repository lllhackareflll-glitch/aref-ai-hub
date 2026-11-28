import 'dart:io' show File, Platform, Process;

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

/// Opens the URL in Firefox (Android). Firefox keeps its own login
/// session, so it works as a separate "clone" for another account.
Future<bool> openInFirefox(String url) async {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    await AndroidIntent(
      action: 'action_view',
      data: url,
      package: 'org.mozilla.firefox',
    ).launch();
    return true;
  } catch (_) {
    return false;
  }
}

String _chromeProfileName(String accountId) {
  final safe = accountId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return 'TurkBot_$safe';
}

/// Opens the URL in real Chrome on Windows with a dedicated Chrome
/// profile for this account — a true clone: each profile keeps its
/// own login, cookies and extensions. Returns false when Chrome is
/// not found, so the caller can fall back to the default browser.
Future<bool> openInChromeProfile(String url, String profileName) async {
  if (!Platform.isWindows) return false;
  final candidates = <String>[
    if (Platform.environment['ProgramFiles'] != null)
      '${Platform.environment['ProgramFiles']}\\Google\\Chrome\\Application\\chrome.exe',
    if (Platform.environment['ProgramFiles(x86)'] != null)
      '${Platform.environment['ProgramFiles(x86)']}\\Google\\Chrome\\Application\\chrome.exe',
    if (Platform.environment['LOCALAPPDATA'] != null)
      '${Platform.environment['LOCALAPPDATA']}\\Google\\Chrome\\Application\\chrome.exe',
  ];
  for (final exe in candidates) {
    if (!File(exe).existsSync()) continue;
    try {
      await Process.start(exe, ['--profile-directory=$profileName', url]);
      return true;
    } catch (_) {
      // Try the next candidate.
    }
  }
  return false;
}

/// Opens a provider the way the user asked for: real Chrome by default.
///
/// Why one browser per account matters: a single browser keeps ONE
/// login session (one cookie jar). Opening every Muse account in the
/// same browser always shows the same logged-in account — the accounts
/// are not clones. So each account can pick its own browser
/// (Chrome / Kiwi / Firefox / in-app WebView on Android; a dedicated
/// Chrome profile per account on Windows), and each keeps its own
/// login. 'auto' follows the global setting.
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
  final choice =
      forceWebView ? 'webview' : (account.browser == 'auto' ? settings.browserChoice : account.browser);
  switch (choice) {
    case 'webview':
      break;
    case 'kiwi':
      if (await openInKiwi(url)) return;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('مرورگر کیوی نصب نیست؛ با کروم باز می‌شود.')),
        );
      }
      break;
    case 'firefox':
      if (await openInFirefox(url)) return;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('فایرفاکس نصب نیست؛ با کروم باز می‌شود.')),
        );
      }
      break;
    default: // 'chrome'
      break;
  }
  if (choice != 'webview') {
    try {
      await openInChrome(url, profileName: _chromeProfileName(account.id));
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

/// Opens the same URL in Chrome: Custom Tab on Android, a dedicated
/// per-account Chrome profile on Windows, the system default browser
/// everywhere else.
Future<void> openInChrome(String url, {String? profileName}) async {
  if (url.isEmpty) return;
  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      await custom_tabs.launchUrl(Uri.parse(url));
      return;
    } catch (_) {
      // fall through to the external browser
    }
  }
  if (defaultTargetPlatform == TargetPlatform.windows &&
      profileName != null) {
    if (await openInChromeProfile(url, profileName)) return;
  }
  await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}
