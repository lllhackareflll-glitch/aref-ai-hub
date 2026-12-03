import 'package:aref_ai_hub/services/section_config_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Remote home-menu sections (app_sections.json in the public
/// turkbot-config repo, edited from the bot). The safety rule
/// under test: any unusable input means the FULL default —
/// every section visible, none locked, app titles, fixed
/// order — so a config error can never hide or lock a section.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('app sections defaults', () {
    test('all eleven sections exist, visible, unlocked, untitled',
        () {
      final cfg = AppSectionsConfig.defaults();
      expect(AppSectionsConfig.sectionIds, [
        'home',
        'council',
        'agents',
        'groups',
        'automations',
        'apps',
        'cloud',
        'guide',
        'support',
        'notes',
        'account',
      ]);
      for (final id in AppSectionsConfig.sectionIds) {
        final s = cfg.configFor(id);
        expect(s.visible, isTrue, reason: id);
        expect(s.locked, isFalse, reason: id);
        expect(s.title, isEmpty, reason: id);
        expect(s.subtitle, isEmpty, reason: id);
        expect(s.order, isNull, reason: id);
      }
    });

    test('default order is the fixed menu order', () {
      final cfg = AppSectionsConfig.defaults();
      expect(cfg.orderedIds(AppSectionsConfig.sectionIds),
          AppSectionsConfig.sectionIds);
    });

    test('titleFor/subtitleFor fall back on a blank override', () {
      final cfg = AppSectionsConfig.defaults();
      expect(cfg.titleFor('home', 'خانه'), 'خانه');
      expect(cfg.subtitleFor('home', 'خلاصه روزت و آمار'),
          'خلاصه روزت و آمار');
    });
  });

  group('app sections parse', () {
    test('full valid file: overrides are respected', () {
      final cfg = AppSectionsConfig.parse('''
{
  "version": 1,
  "updated": "2026-12-03",
  "sections": {
    "home": {"visible": true, "locked": false,
             "title": "خانه من", "subtitle": "داشبورد",
             "order": 2},
    "council": {"visible": true, "locked": true,
                "title": "", "subtitle": "", "order": 1},
    "support": {"visible": false, "locked": false,
                "title": "", "subtitle": ""}
  }
}''');
      expect(cfg.titleFor('home', 'خانه'), 'خانه من');
      expect(cfg.subtitleFor('home', 'خلاصه روزت و آمار'),
          'داشبورد');
      expect(cfg.isLocked('council'), isTrue);
      expect(cfg.isVisible('support'), isFalse);
      // Untouched sections keep their defaults.
      expect(cfg.isVisible('agents'), isTrue);
      expect(cfg.isLocked('agents'), isFalse);
      expect(cfg.titleFor('agents', 'ایجنت‌ها'), 'ایجنت‌ها');
      // Order: council (1) before home (2), the rest after in
      // default order, hidden sections still sort (the screen
      // filters them out before ordering).
      final ordered = cfg.orderedIds(
          AppSectionsConfig.sectionIds);
      expect(ordered.first, 'council');
      expect(ordered[1], 'home');
      expect(ordered[2], 'agents');
    });

    test('broken JSON parses to the full default', () {
      expect(AppSectionsConfig.tryParse('{not json'), isNull);
      expect(AppSectionsConfig.tryParse(''),
          isNull);
      final cfg = AppSectionsConfig.parse('{not json');
      expect(cfg, AppSectionsConfig.defaults());
      expect(cfg.isVisible('support'), isTrue);
      expect(cfg.isLocked('council'), isFalse);
    });

    test('top level without a sections object is the full default',
        () {
      expect(AppSectionsConfig.parse('[]'),
          AppSectionsConfig.defaults());
      expect(AppSectionsConfig.parse('{}'),
          AppSectionsConfig.defaults());
      expect(AppSectionsConfig.parse('{"sections": "nope"}'),
          AppSectionsConfig.defaults());
      expect(AppSectionsConfig.parse('{"sections": null}'),
          AppSectionsConfig.defaults());
    });

    test('unknown section keys are ignored', () {
      final cfg = AppSectionsConfig.parse('''
{"sections": {
  "settings": {"visible": false, "locked": true},
  "home": {"visible": false}
}}''');
      expect(cfg.isVisible('home'), isFalse);
      expect(cfg.sections.keys,
          unorderedEquals(AppSectionsConfig.sectionIds));
      expect(cfg.isVisible('agents'), isTrue);
    });

    test('one bad entry resets only that section', () {
      final cfg = AppSectionsConfig.parse('''
{"sections": {
  "agents": "not an object",
  "groups": {"visible": "yes", "locked": "maybe",
             "title": 42, "subtitle": null, "order": "abc"},
  "home": {"visible": false}
}}''');
      expect(cfg.configFor('agents'),
          AppSectionConfig.defaults('agents'));
      // Wrong-typed fields fall back to their defaults;
      // title 42 stringifies, subtitle null clears.
      expect(cfg.isVisible('groups'), isTrue);
      expect(cfg.isLocked('groups'), isFalse);
      expect(cfg.titleFor('groups', 'گروه‌ها'), '42');
      expect(cfg.subtitleFor('groups', '• 0'), '• 0');
      expect(cfg.configFor('groups').order, isNull);
      expect(cfg.isVisible('home'), isFalse);
    });

    test('order accepts numbers and numeric strings', () {
      final cfg = AppSectionsConfig.parse('''
{"sections": {
  "support": {"order": "1"},
  "home": {"order": 2.0},
  "guide": {"order": 1}
}}''');
      expect(cfg.configFor('support').order, 1);
      expect(cfg.configFor('home').order, 2);
      // Equal orders break ties by the default menu order
      // (guide comes before support there).
      final ordered = cfg.orderedIds(['support', 'guide', 'home']);
      expect(ordered, ['guide', 'support', 'home']);
    });

    test('orderedIds drops unknown ids', () {
      final cfg = AppSectionsConfig.defaults();
      expect(cfg.orderedIds(['home', 'nope', 'support']),
          ['home', 'support']);
    });

    test('blank title/subtitle overrides fall back', () {
      final cfg = AppSectionsConfig.parse('''
{"sections": {
  "home": {"title": "   ", "subtitle": ""}
}}''');
      expect(cfg.titleFor('home', 'خانه'), 'خانه');
      expect(cfg.subtitleFor('home', 'زیرعنوان'), 'زیرعنوان');
    });
  });

  group('app sections http response', () {
    test('non-200 (missing file / 404) is the full default', () {
      expect(
          AppSectionsConfig.fromResponse(
              statusCode: 404, body: '{"sections": {}}'),
          AppSectionsConfig.defaults());
      expect(
          AppSectionsConfig.fromResponse(
              statusCode: 500, body: 'error'),
          AppSectionsConfig.defaults());
    });

    test('200 with a broken body is the full default', () {
      expect(
          AppSectionsConfig.fromResponse(
              statusCode: 200, body: '<html>not json</html>'),
          AppSectionsConfig.defaults());
    });

    test('200 with a valid body is parsed', () {
      final cfg = AppSectionsConfig.fromResponse(
          statusCode: 200,
          body: '{"sections": {"council": {"locked": true}}}');
      expect(cfg.isLocked('council'), isTrue);
      expect(cfg.isVisible('home'), isTrue);
    });
  });

  group('app sections round-trip and equality', () {
    test('toJson/fromJson preserves every field', () {
      final cfg = AppSectionsConfig.parse('''
{"sections": {
  "home": {"visible": false, "locked": true,
           "title": "ت", "subtitle": "ز", "order": 5},
  "support": {"visible": true, "locked": false,
              "title": "", "subtitle": "", "order": 9}
}}''');
      final again =
          AppSectionsConfig.fromJson(cfg.toJson());
      expect(again, cfg);
      expect(again.configFor('home').order, 5);
      expect(again.configFor('support').order, 9);
    });

    test('parsing the same file twice gives equal configs', () {
      const body = '{"sections": {"home": {"locked": true}}}';
      expect(AppSectionsConfig.parse(body),
          AppSectionsConfig.parse(body));
      expect(AppSectionsConfig.parse(body),
          isNot(AppSectionsConfig.defaults()));
    });
  });
}
