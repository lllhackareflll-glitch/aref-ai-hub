import 'package:aref_ai_hub/models/account.dart';
import 'package:aref_ai_hub/services/provider_urls.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('whatsapp web preset', () {
    test('catalog has whatsapp at web.whatsapp.com', () {
      final info = providerInfoFor('whatsapp');
      expect(info, isNotNull);
      expect(info!.url, 'https://web.whatsapp.com/');
      expect(Uri.parse(info.url).host, 'web.whatsapp.com');
    });

    test('whatsapp account resolves to web.whatsapp.com', () {
      const account = AgentAccount(
        id: 'wa-1',
        providerSlug: 'whatsapp',
        displayName: 'واتساپ وب',
      );
      expect(providerUrlFor(account), 'https://web.whatsapp.com/');
    });
  });

  group('needsDesktopUserAgent', () {
    test('desktop mode on forces desktop UA for any site', () {
      expect(
        AgentAccount.needsDesktopUserAgent(
            desktopMode: true, url: 'https://muse.ai/'),
        isTrue,
      );
    });

    test('web.whatsapp.com needs desktop UA even without desktop mode', () {
      expect(
        AgentAccount.needsDesktopUserAgent(
            desktopMode: false, url: 'https://web.whatsapp.com/'),
        isTrue,
      );
    });

    test('other sites keep the platform UA when desktop mode is off', () {
      expect(
        AgentAccount.needsDesktopUserAgent(
            desktopMode: false, url: 'https://muse.ai/'),
        isFalse,
      );
      expect(
        AgentAccount.needsDesktopUserAgent(
            desktopMode: false, url: 'https://web.telegram.org/'),
        isTrue,
      );
      expect(
        AgentAccount.needsDesktopUserAgent(
            desktopMode: false, url: 'https://accounts.google.com/'),
        isTrue,
      );
    });
  });

  group('desktopMode + avatarPath JSON round-trip', () {
    test('desktopMode true survives a round-trip', () {
      const account = AgentAccount(
        id: 'a-1',
        providerSlug: 'whatsapp',
        displayName: 'واتساپ وب',
        desktopMode: true,
        avatarPath: '/docs/avatar_1.jpg',
      );
      final back = AgentAccount.fromJson(account.toJson());
      expect(back.desktopMode, isTrue);
      expect(back.avatarPath, '/docs/avatar_1.jpg');
    });

    test('desktopMode defaults to false when absent', () {
      final account = AgentAccount.fromJson({
        'id': 'a-2',
        'provider_slug': 'muse',
        'display_name': 'Muse',
      });
      expect(account.desktopMode, isFalse);
      expect(account.avatarPath, isNull);
    });

    test('desktopMode false survives a round-trip', () {
      const account = AgentAccount(
        id: 'a-3',
        providerSlug: 'grok',
        displayName: 'Grok',
        desktopMode: false,
      );
      final back = AgentAccount.fromJson(account.toJson());
      expect(back.desktopMode, isFalse);
    });

    test('copyWith clearAvatarPath clears the photo', () {
      const account = AgentAccount(
        id: 'a-4',
        providerSlug: 'muse',
        displayName: 'Muse',
        avatarPath: '/docs/avatar_1.jpg',
      );
      expect(account.copyWith(clearAvatarPath: true).avatarPath,
          isNull);
      expect(
          account
              .copyWith(avatarPath: '/docs/avatar_2.jpg')
              .avatarPath,
          '/docs/avatar_2.jpg');
    });

    test('old stored accounts without the new keys still decode', () {
      final account = AgentAccount.fromJson({
        'id': 'legacy-1',
        'provider_slug': 'muse',
        'display_name': 'قدیمی',
        'require_vpn': true,
      });
      expect(account.desktopMode, isFalse);
      expect(account.avatarPath, isNull);
      expect(account.requireVpn, isTrue);
    });
  });
}
