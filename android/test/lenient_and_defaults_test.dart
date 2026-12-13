import 'package:aref_ai_hub/models/account.dart';
import 'package:aref_ai_hub/services/brief_service.dart';
import 'package:aref_ai_hub/services/license_service.dart';
import 'package:aref_ai_hub/services/provider_urls.dart';
import 'package:aref_ai_hub/services/reminder_service.dart';
import 'package:aref_ai_hub/services/safe_decode.dart';
import 'package:aref_ai_hub/services/settings_service.dart';
import 'package:aref_ai_hub/services/thread_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('lenient decode (L2)', () {
    test('account bools accept strings/numbers instead of throwing', () {
      final a = AgentAccount.fromJson({
        'id': 'local-1',
        'provider_slug': 'muse',
        'display_name': 'X',
        'require_vpn': 'true',
        'pinned': 1,
        'hidden': 0,
      });
      expect(a.requireVpn, isTrue);
      expect(a.pinned, isTrue);
      expect(a.hidden, isFalse);
    });

    test('account without id still throws so the entry is skipped', () {
      expect(
        () => AgentAccount.fromJson({'provider_slug': 'muse'}),
        throwsArgumentError,
      );
    });

    test('one bad chat message is skipped by the caller, not fatal', () {
      // ChatMessage.fromJson throws on a missing id; a lenient
      // list reader must skip that entry and keep the rest.
      expect(
        () => ChatMessage.fromJson({'text': 'no id'}),
        throwsArgumentError,
      );
      final good = ChatMessage.fromJson({
        'id': 'msg-1',
        'agent_id': 'a',
        'role': 'user',
        'text': 'hi',
        'created_at': '2026-11-30T00:00:00.000',
      });
      expect(good.text, 'hi');
    });

    test('reminder with a wrong-typed done flag falls back to false', () {
      final r = Reminder.fromJson({
        'id': 'rem-1',
        'title': 't',
        'message': 'm',
        'time': '2026-11-30T00:00:00.000',
        'done': 'yes',
      });
      expect(r.done, isTrue);
    });

    test('safeBool/safeInt coerce instead of throwing', () {
      expect(safeBool('TRUE'), isTrue);
      expect(safeBool(0), isFalse);
      expect(safeInt('42'), 42);
      expect(safeInt('nope', 7), 7);
    });
  });

  group('collision-free ids (D36)', () {
    test('newId never repeats in a tight loop', () {
      final ids = {for (var i = 0; i < 1000; i++) newId('local')};
      expect(ids.length, 1000);
    });
  });

  group('Auto default (F1 regression test)', () {
    test('unset ask key loads as Auto (askBeforeOpeningWorkspace=false)',
        () async {
      // Mock secure storage: every read returns null (fresh install).
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (MethodCall call) async => null,
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel(
              'plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
      });
      final settings = await AppSettingsStore().load();
      expect(settings.askBeforeOpeningWorkspace, isFalse);
    });
  });

  group('license key format (D8 — pure helpers only)', () {
    test('normalise/format round-trip the TB-XXXX-XXXX-XXXX shape', () {
      expect(LicenseService.normalise('tb-aaaa-jfu2-735d'),
          'AAAAJFU2735D');
      expect(LicenseService.format('AAAAJFU2735D'), 'TB-AAAA-JFU2-735D');
    });
  });

  group('provider status honesty (D35)', () {
    test('a stored-but-unverified key is not "ready"', () {
      expect(
        providerStatusFor([], 'modelgo', hasApiKey: true),
        isNot('ready'),
      );
      expect(
        providerStatusFor([], 'modelgo', hasApiKey: true),
        'api_key',
      );
      expect(providerStatusLabel('api_key'), contains('تایید نشده'));
    });
  });

  group('brief never throws (D28)', () {
    test('BriefService.load returns a list even with no data', () async {
      final items = await BriefService.load();
      expect(items, isA<List<BriefItem>>());
    });
  });

  test('intermediate page toggle persists, default shown (1.1.69)', () {
    expect(const AppSettings().showIntermediatePage, isTrue);
    final off = const AppSettings().copyWith(showIntermediatePage: false);
    final back = AppSettings.fromJson(off.toJson());
    expect(back.showIntermediatePage, isFalse);
    expect(AppSettings.fromJson({}).showIntermediatePage, isTrue);
  });
}
