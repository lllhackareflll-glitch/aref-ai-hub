import 'package:aref_ai_hub/models/account.dart';
import 'package:aref_ai_hub/services/browser_choice.dart';
import 'package:aref_ai_hub/services/provider_urls.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('profileName', () {
    test('local ids map to a stable profile name', () {
      const a = AgentAccount(
        id: 'local-1764380000000',
        providerSlug: 'muse',
        displayName: 'Muse شخصی',
      );
      expect(a.profileName, 'acc_local-1764380000000');
    });

    test('two accounts get different profile names', () {
      const x = AgentAccount(
          id: 'local-1', providerSlug: 'muse', displayName: 'X');
      const n = AgentAccount(
          id: 'local-2', providerSlug: 'muse', displayName: 'N');
      expect(x.profileName, isNot(n.profileName));
    });

    test('profile name matches the webview_all name rule', () {
      const a = AgentAccount(
        id: 'local-1',
        providerSlug: 'grok',
        displayName: 'Grok ۱',
      );
      expect(
        RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(a.profileName),
        isTrue,
      );
      expect(a.profileName.length, lessThanOrEqualTo(64));
    });

    test('weird id characters are sanitised', () {
      const a = AgentAccount(
        id: 'weird id/with spaces:1',
        providerSlug: 'chatgpt',
        displayName: 'ChatGPT',
      );
      expect(
        RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(a.profileName),
        isTrue,
      );
    });
  });

  group('resolveExternalBrowser', () {
    test('auto follows the global choice', () {
      expect(
        resolveExternalBrowser(accountBrowser: 'auto', globalChoice: 'kiwi'),
        'kiwi',
      );
    });

    test('account choice wins over the global choice', () {
      expect(
        resolveExternalBrowser(
            accountBrowser: 'firefox', globalChoice: 'chrome'),
        'firefox',
      );
    });

    test('legacy webview resolves to chrome, never to the shared view', () {
      expect(
        resolveExternalBrowser(
            accountBrowser: 'webview', globalChoice: 'chrome'),
        'chrome',
      );
      expect(
        resolveExternalBrowser(
            accountBrowser: 'auto', globalChoice: 'webview'),
        'chrome',
      );
    });

    test('unknown values resolve to chrome', () {
      expect(
        resolveExternalBrowser(
            accountBrowser: 'safari', globalChoice: 'chrome'),
        'chrome',
      );
    });
  });

  group('providerUrlFor', () {
    test('custom agent url wins over the provider table', () {
      const a = AgentAccount(
        id: 'local-1',
        providerSlug: 'generic',
        displayName: 'ایجنت من',
        websiteUrl: 'https://example.com/chat',
      );
      expect(providerUrlFor(a), 'https://example.com/chat');
    });

    test('muse opens muse.ai', () {
      const a = AgentAccount(
          id: 'local-1', providerSlug: 'muse', displayName: 'Muse');
      expect(providerUrlFor(a), 'https://muse.ai/');
    });

    test('unknown provider has no url', () {
      const a = AgentAccount(
          id: 'local-1', providerSlug: 'nope', displayName: '?');
      expect(providerUrlFor(a), isEmpty);
    });
  });
}
