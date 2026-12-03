import 'package:aref_ai_hub/council/widgets/council_avatar.dart';
import 'package:aref_ai_hub/services/provider_urls.dart';
import 'package:flutter_test/flutter_test.dart';

/// Brand identity + avatar priority tests (pure logic — no widget
/// binding needed). The widget rendering of CouncilAvatar /
/// ServiceAvatar / EditableAvatar (photo vs logo vs letter on
/// screen) is covered by widget tests in CI; Flutter is not
/// available on this VM, so no widget test is added here.
void main() {
  group('brand catalog completeness', () {
    test('every catalog service has a valid brand colour + letter', () {
      expect(providerCatalog, isNotEmpty);
      for (final p in providerCatalog) {
        // Full alpha (0xFF......): a brand colour must be opaque.
        expect(p.brandColor & 0xFF000000, 0xFF000000,
            reason: '${p.slug} brandColor must be opaque');
        expect(p.brandLetter.trim(), isNotEmpty,
            reason: '${p.slug} brandLetter must not be empty');
        expect(p.brandLetter.length, lessThanOrEqualTo(2),
            reason: '${p.slug} brandLetter is at most 2 characters');
      }
    });

    test('catalog slugs are unique', () {
      final slugs = providerCatalog.map((p) => p.slug).toList();
      expect(slugs.toSet().length, slugs.length);
    });

    test('brand identity (colour, letter, asset) is unique per slug', () {
      final seen = <String>{};
      for (final p in providerCatalog) {
        final key =
            '${p.brandColor}|${p.brandLetter}|${brandAssetPaths[p.slug]}';
        expect(seen.add(key), isTrue,
            reason: '${p.slug} shares its full brand identity');
      }
    });
  });

  group('brand logo assets', () {
    test('asset map keys are catalog slugs, values are brand paths', () {
      final slugs = providerCatalog.map((p) => p.slug).toSet();
      for (final entry in brandAssetPaths.entries) {
        expect(slugs, contains(entry.key));
        expect(entry.value, matches(r'^assets/brand/[a-z0-9]+\.png$'));
      }
    });

    test('exactly the 21 downloaded logos are registered', () {
      expect(
        brandAssetPaths.keys.toSet(),
        {
          'muse',
          'flow',
          'gemini',
          'kimi',
          'claude',
          'mistral',
          'aistudio',
          'deepseek',
          'perplexity',
          'cursor',
          'gmail',
          'drive',
          'github',
          'telegram',
          'whatsapp',
          'instagram',
          'calendar',
          'docs',
          'sheets',
          'notion',
          'linear',
        },
      );
    });

    test('services without a CDN logo have no asset entry', () {
      for (final slug in [
        'grok',
        'chatgpt',
        'copilot',
        'codex',
        'modelgo',
        'rubika',
        'outlook',
        'slack',
        'generic',
      ]) {
        expect(brandAssetPaths, isNot(contains(slug)),
            reason: '$slug has no downloaded logo');
      }
    });
  });

  group('brandIdentityForSlug', () {
    test('known slug returns the catalog brand + its asset', () {
      final telegram = brandIdentityForSlug('telegram');
      expect(telegram.assetPath, 'assets/brand/telegram.png');
      expect(telegram.letter, 'T');
      expect(telegram.colorValue, 0xFF229ED9);

      final grok = brandIdentityForSlug('grok');
      expect(grok.assetPath, isNull); // no logo on the CDN
      expect(grok.letter, 'G');
      expect(grok.colorValue, 0xFF000000);
    });

    test('unknown slug always returns a valid identity', () {
      final first = brandIdentityForSlug('some-new-service');
      expect(first.assetPath, isNull);
      expect(first.letter, 'S'); // first Latin letter, upper-cased
      expect(first.colorValue & 0xFF000000, 0xFF000000);
      // Deterministic: same slug, same identity.
      final second = brandIdentityForSlug('some-new-service');
      expect(second.letter, first.letter);
      expect(second.colorValue, first.colorValue);
    });

    test('empty slug falls back to the question mark', () {
      final empty = brandIdentityForSlug('');
      expect(empty.assetPath, isNull);
      expect(empty.letter, '؟');
      expect(empty.colorValue & 0xFF000000, 0xFF000000);
    });
  });

  group('avatar display priority (resolveAvatarDisplay)', () {
    test('saved photo wins over the brand logo', () {
      expect(
        resolveAvatarDisplay(hasPhoto: true, hasBrandAsset: true),
        AvatarDisplay.photo,
      );
    });

    test('brand logo wins over the letter when there is no photo', () {
      expect(
        resolveAvatarDisplay(hasPhoto: false, hasBrandAsset: true),
        AvatarDisplay.brandLogo,
      );
    });

    test('letter is the last resort', () {
      expect(
        resolveAvatarDisplay(hasPhoto: false, hasBrandAsset: false),
        AvatarDisplay.letter,
      );
      expect(
        resolveAvatarDisplay(hasPhoto: true, hasBrandAsset: false),
        AvatarDisplay.photo,
      );
    });

    test('custom icon sits between photo and brand logo', () {
      // Photo still wins over a custom icon.
      expect(
        resolveAvatarDisplay(
            hasPhoto: true, hasBrandAsset: true, hasCustomIcon: true),
        AvatarDisplay.photo,
      );
      // Custom icon wins over the brand logo...
      expect(
        resolveAvatarDisplay(
            hasPhoto: false, hasBrandAsset: true, hasCustomIcon: true),
        AvatarDisplay.customIcon,
      );
      // ...and over the letter when there is no logo.
      expect(
        resolveAvatarDisplay(
            hasPhoto: false, hasBrandAsset: false, hasCustomIcon: true),
        AvatarDisplay.customIcon,
      );
      // No custom icon: the old priority is unchanged.
      expect(
        resolveAvatarDisplay(
            hasPhoto: false, hasBrandAsset: true, hasCustomIcon: false),
        AvatarDisplay.brandLogo,
      );
    });
  });
}
