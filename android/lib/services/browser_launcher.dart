import 'dart:async';
import 'dart:io' show File, Platform, Process;

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_custom_tabs/flutter_custom_tabs.dart' as custom_tabs;
import 'package:url_launcher/url_launcher.dart';
import '../models/account.dart';
import 'browser_choice.dart';
import 'confirmation_service.dart';
import 'provider_urls.dart';
import 'settings_service.dart';
import 'vpn_guard_service.dart';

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

String chromeProfileName(String accountId) {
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

/// Opens the same URL in Chrome: Custom Tab on Android, a dedicated
/// per-account Chrome profile on Windows, the system default browser
/// everywhere else.
Future<void> openInChrome(String url, {String? profileName}) async {
  if (url.isEmpty) return;
  await ConfirmationService().addPending('تأیید در مرورگر خارجی', url);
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

/// Explicit EXTERNAL launch for an account — clearly labeled as
/// external wherever it is called from.
///
/// The main browsing experience stays inside the app (the account's
/// own isolated profile in ProfileBrowserScreen). This function is
/// only for the deliberate "open externally" action, and it never
/// pretends the app controls the external browser: Chrome, Kiwi and
/// Firefox keep their own private cookies and logins, and Android
/// does not let the app read or write them.
Future<bool> openExternalForAccount(
    BuildContext context, AgentAccount account) async {
  final url = providerUrlFor(account);
  if (url.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('برای این حساب آدرسی ثبت نشده است.')),
      );
    }
    return false;
  }
  // VPN kill switch (D1): an account marked "only with VPN" must
  // never open in an external browser — Chrome/Kiwi/Firefox show
  // the REAL IP, have no WebRTC block and no geo spoof, and an
  // Android Custom Tab shares cookies across accounts.
  if (account.requireVpn) {
    bool vpnOk = false;
    try {
      vpnOk = await VpnGuardService()
          .isVpnActive()
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      vpnOk = false;
    }
    if (!vpnOk && context.mounted) {
      final action = await showDialog<String>(
        context: context,
        builder: (context) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('فیلترشکن وصل نیست'),
            content: const Text(
              'این حساب فقط با فیلترشکن باز می‌شود. باز کردن در مرورگر '
              'خارجی آی‌پی واقعی شما را نشان می‌دهد و قفل فیلترشکن را دور می‌زند.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: const Text('لغو'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, 'inapp'),
                child: const Text('باز کردن درون اپ'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, 'anyway'),
                child: const Text('باز کردن خارجی با اطلاع از لو رفتن آی‌پی'),
              ),
            ],
          ),
        ),
      );
      if (action == 'cancel' || action == null) return false;
      if (action == 'inapp') return false;
      // 'anyway': deliberate override — the user was warned.
    }
  }
  final settings = await AppSettingsStore().load();
  final choice = resolveExternalBrowser(
      accountBrowser: account.browser, globalChoice: settings.browserChoice);
  switch (choice) {
    case 'kiwi':
      if (await openInKiwi(url)) return true;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('مرورگر کیوی نصب نیست؛ با کروم باز می‌شود.')),
        );
      }
      break;
    case 'firefox':
      if (await openInFirefox(url)) return true;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('فایرفاکس نصب نیست؛ با کروم باز می‌شود.')),
        );
      }
      break;
    default:
      break;
  }
  try {
    await openInChrome(url, profileName: chromeProfileName(account.id));
    return true;
  } catch (_) {
    return false;
  }
}
