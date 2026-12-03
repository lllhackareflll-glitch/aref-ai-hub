import 'package:aref_ai_hub/council/avatar_service.dart';
import 'package:aref_ai_hub/services/app_icon_service.dart';
import 'package:aref_ai_hub/services/section_image_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Item 4 (GIF + photo everywhere): one 5 MiB limit for every
/// image, GIF detection, and the two new local image stores
/// (per-provider app icons, per-section card images).
///
/// The stores are exercised against the same in-memory
/// flutter_secure_storage stand-in as `notes_test.dart` — no
/// device, no files are written (set/remove of a path only
/// touches storage; file deletion is a no-op for a missing
/// file). Pure logic (parse/encode, GIF check, limit) needs no
/// binding at all.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final store = <String, String>{};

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

  group('AvatarService image limit + GIF detection', () {
    test('one 5 MiB limit for avatars and every other image', () {
      expect(AvatarService.maxAvatarBytes, 5 * 1024 * 1024);
      expect(AvatarService.maxImageBytes, AvatarService.maxAvatarBytes);
    });

    test('isGifPath matches .gif only (case-insensitive)', () {
      expect(AvatarService.isGifPath('/a/b/c.gif'), isTrue);
      expect(AvatarService.isGifPath('/a/b/C.GIF'), isTrue);
      expect(AvatarService.isGifPath('/a/b/c.jpg'), isFalse);
      expect(AvatarService.isGifPath('/a/b/c.png'), isFalse);
      expect(AvatarService.isGifPath(null), isFalse);
      expect(AvatarService.isGifPath(''), isFalse);
    });
  });

  group('AppIconStore (per-provider tile icons)', () {
    test('parse/encode round-trips, corrupt blob is null', () {
      const raw = '{"muse":"/docs/muse.gif","grok":"/docs/g.png"}';
      final parsed = AppIconStore.parseStoredIcons(raw);
      expect(parsed, {'muse': '/docs/muse.gif', 'grok': '/docs/g.png'});
      expect(
        AppIconStore.parseStoredIcons(AppIconStore.encode(parsed!)),
        parsed,
      );
      expect(AppIconStore.parseStoredIcons('not json'), isNull);
      expect(AppIconStore.parseStoredIcons('[]'), isNull);
      expect(AppIconStore.parseStoredIcons(null), isEmpty);
      expect(AppIconStore.parseStoredIcons(''), isEmpty);
      // Empty paths and blank slugs are dropped, never stored.
      expect(
        AppIconStore.parseStoredIcons(
            '{"muse":"","  ":"/x.png","grok":"/g.png"}'),
        {'grok': '/g.png'},
      );
    });

    test('set + load + remove round-trips through storage', () async {
      final icons = AppIconStore();
      expect(await icons.load(), isEmpty);
      await icons.setIcon('muse', '/docs/muse-avatar.gif');
      expect(await icons.imageFor('muse'), '/docs/muse-avatar.gif');
      expect(await icons.imageFor('grok'), isNull);
      // Replacing keeps the new path (old file deletion is a
      // no-op for a missing file and must not throw).
      await icons.setIcon('muse', '/docs/muse-2.png');
      expect(await icons.imageFor('muse'), '/docs/muse-2.png');
      await icons.removeIcon('muse');
      expect(await icons.imageFor('muse'), isNull);
      expect(await icons.load(), isEmpty);
    });

    test('corrupt blob falls back to the backup, then empty', () async {
      store['turkbot_app_icons'] = 'broken{{{';
      store['turkbot_app_icons.bak'] = '{"grok":"/docs/g.gif"}';
      expect(await AppIconStore().load(), {'grok': '/docs/g.gif'});
      store.remove('turkbot_app_icons.bak');
      expect(await AppIconStore().load(), isEmpty);
    });
  });

  group('SectionImageStore (per-section card images)', () {
    test('parse drops unknown section ids, corrupt blob is null', () {
      final parsed = SectionImageStore.parseStoredImages(
          '{"home":"/docs/h.gif","nope":"/docs/x.png","council":""}');
      expect(parsed, {'home': '/docs/h.gif'});
      expect(SectionImageStore.parseStoredImages('not json'), isNull);
      expect(SectionImageStore.parseStoredImages('[]'), isNull);
      expect(SectionImageStore.parseStoredImages(null), isEmpty);
      expect(
        SectionImageStore.parseStoredImages(
            SectionImageStore.encode({'notes': '/docs/n.gif'})),
        {'notes': '/docs/n.gif'},
      );
    });

    test('set + load + remove round-trips through storage', () async {
      final images = SectionImageStore();
      expect(await images.load(), isEmpty);
      await images.setImage('home', '/docs/home.gif');
      expect(await images.imageFor('home'), '/docs/home.gif');
      expect(await images.imageFor('council'), isNull);
      await images.setImage('home', '/docs/home-2.png');
      expect(await images.imageFor('home'), '/docs/home-2.png');
      await images.removeImage('home');
      expect(await images.imageFor('home'), isNull);
    });

    test('unknown section ids are ignored on set/remove', () async {
      final images = SectionImageStore();
      await images.setImage('not-a-section', '/docs/x.png');
      expect(await images.load(), isEmpty);
      await images.removeImage('not-a-section');
      expect(await images.load(), isEmpty);
    });

    test('corrupt blob falls back to the backup, then empty', () async {
      store['turkbot_section_images'] = 'broken{{{';
      store['turkbot_section_images.bak'] = '{"notes":"/docs/n.gif"}';
      expect(
          await SectionImageStore().load(), {'notes': '/docs/n.gif'});
      store.remove('turkbot_section_images.bak');
      expect(await SectionImageStore().load(), isEmpty);
    });
  });
}
