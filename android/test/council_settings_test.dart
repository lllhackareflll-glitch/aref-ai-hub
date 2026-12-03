import 'dart:convert';

import 'package:aref_ai_hub/council/council_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory stand-in for flutter_secure_storage, so the council
/// settings (and the default backend URL) can be exercised
/// without a device. Same channel + method shape as
/// `council_usage_service_test.dart`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final store = <String, String>{};
  const settingsKey = 'turkbot_council_settings';

  setUp(() {
    store.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      final key = (args['key'] ?? '').toString();
      switch (call.method) {
        case 'read':
          return store[key];
        case 'write':
          store[key] = (args['value'] ?? '').toString();
          return null;
        case 'delete':
          store.remove(key);
          return null;
        case 'deleteAll':
          store.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(store);
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('council backend default URL', () {
    test('the default backend is the live PythonAnywhere backend',
        () {
      expect(CouncilSettings.defaultBackendUrl,
          'https://nefrin2love.pythonanywhere.com');
    });

    test('constructor default: fresh settings use the default URL',
        () {
      const settings = CouncilSettings();
      expect(settings.backendBaseUrl,
          CouncilSettings.defaultBackendUrl);
      expect(settings.isBackendConfigured, isTrue);
      expect(settings.normalizedBaseUrl,
          CouncilSettings.defaultBackendUrl);
    });

    test('fresh install (nothing stored): load() yields the default',
        () async {
      final settings = await CouncilSettings.load();
      expect(settings.backendBaseUrl,
          CouncilSettings.defaultBackendUrl);
      expect(settings.isBackendConfigured, isTrue);
      expect(settings.maxRounds, 5);
      expect(settings.tokenBudget, 60000);
    });

    test('a stored custom address is preserved, never overwritten',
        () async {
      store[settingsKey] = jsonEncode({
        'backendBaseUrl': 'https://my-own-backend.example.org/',
        'maxRounds': 3,
        'tokenBudget': 15000,
      });
      final settings = await CouncilSettings.load();
      expect(settings.backendBaseUrl,
          'https://my-own-backend.example.org/');
      expect(settings.normalizedBaseUrl,
          'https://my-own-backend.example.org');
      expect(settings.isBackendConfigured, isTrue);
      expect(settings.maxRounds, 3);
      expect(settings.tokenBudget, 15000);
    });

    test('a stored empty URL falls back to the default', () async {
      store[settingsKey] = jsonEncode({
        'backendBaseUrl': '',
        'maxRounds': 5,
        'tokenBudget': 60000,
      });
      final settings = await CouncilSettings.load();
      expect(settings.backendBaseUrl,
          CouncilSettings.defaultBackendUrl);
      expect(settings.isBackendConfigured, isTrue);
    });

    test('a blob without the URL key falls back to the default',
        () async {
      store[settingsKey] = jsonEncode({
        'maxRounds': 2,
        'tokenBudget': 10000,
      });
      final settings = await CouncilSettings.load();
      expect(settings.backendBaseUrl,
          CouncilSettings.defaultBackendUrl);
      expect(settings.maxRounds, 2);
    });

    test('a corrupt stored blob yields defaults, never a throw',
        () async {
      store[settingsKey] = 'not-json{{{';
      final settings = await CouncilSettings.load();
      expect(settings.backendBaseUrl,
          CouncilSettings.defaultBackendUrl);
      expect(settings.maxRounds, 5);
    });

    test('save + load round-trips a custom URL', () async {
      const settings = CouncilSettings(
        backendBaseUrl: 'https://custom.example.com',
        maxRounds: 1,
        tokenBudget: 15000,
      );
      await settings.save();
      final loaded = await CouncilSettings.load();
      expect(loaded.backendBaseUrl, 'https://custom.example.com');
      expect(loaded.maxRounds, 1);
      expect(loaded.tokenBudget, 15000);
    });

    test('save + load round-trips the default URL', () async {
      const settings = CouncilSettings();
      await settings.save();
      final loaded = await CouncilSettings.load();
      expect(loaded.backendBaseUrl,
          CouncilSettings.defaultBackendUrl);
    });

    test('save preserves keys owned by other code (extras)',
        () async {
      store[settingsKey] = jsonEncode({
        'backendBaseUrl': 'https://custom.example.com',
        'useMock': true,
      });
      final loaded = await CouncilSettings.load();
      expect(loaded.extras['useMock'], isTrue);
      await loaded.save();
      final reloaded = await CouncilSettings.load();
      expect(reloaded.backendBaseUrl, 'https://custom.example.com');
      expect(reloaded.extras['useMock'], isTrue);
    });

    test('normalizedBaseUrl strips trailing slashes', () {
      const settings = CouncilSettings(
        backendBaseUrl: 'https://custom.example.com///',
      );
      expect(settings.normalizedBaseUrl, 'https://custom.example.com');
      expect(settings.backendBaseUrl, 'https://custom.example.com///');
    });

    test('copyWith with an empty URL keeps it empty in memory',
        () {
      // Clearing the field in the UI is allowed in-session; the
      // next load() falls back to the default (see the
      // "stored empty URL" test above).
      const settings = CouncilSettings();
      final cleared = settings.copyWith(backendBaseUrl: '');
      expect(cleared.backendBaseUrl, isEmpty);
      expect(cleared.isBackendConfigured, isFalse);
    });
  });
}
