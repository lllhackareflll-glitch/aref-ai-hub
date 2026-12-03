import 'dart:convert';

import 'package:aref_ai_hub/models/note.dart';
import 'package:aref_ai_hub/services/notes_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory stand-in for flutter_secure_storage, so the notes
/// store can be exercised without a device. Same channel +
/// method shape as `council_settings_test.dart`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final store = <String, String>{};
  const notesKey = 'turkbot_notes';
  const backupKey = 'turkbot_notes.bak';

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

  group('Note model', () {
    test('toJson/fromJson round-trips every field', () {
      final note = Note(
        id: 'note-1',
        title: 'لیست خرید',
        text: 'شیر\nنان',
        createdAt: DateTime(2026, 12, 3, 10, 30),
        updatedAt: DateTime(2026, 12, 3, 12, 0),
        imagePath: '/docs/note-image_1.jpg',
      );
      final restored =
          Note.fromJson(Map<String, dynamic>.from(note.toJson()));
      expect(restored.id, 'note-1');
      expect(restored.title, 'لیست خرید');
      expect(restored.text, 'شیر\nنان');
      expect(restored.createdAt, note.createdAt);
      expect(restored.updatedAt, note.updatedAt);
      expect(restored.imagePath, '/docs/note-image_1.jpg');
    });

    test('fromJson without an image keeps imagePath null', () {
      final note = Note.fromJson({
        'id': 'note-2',
        'title': 't',
        'text': 'b',
        'createdAt': '2026-12-03T10:30:00.000',
        'updatedAt': '2026-12-03T10:30:00.000',
      });
      expect(note.imagePath, isNull);
    });

    test('fromJson without an id throws', () {
      expect(
        () => Note.fromJson({
          'title': 't',
          'text': 'b',
          'createdAt': '2026-12-03T10:30:00.000',
          'updatedAt': '2026-12-03T10:30:00.000',
        }),
        throwsArgumentError,
      );
    });

    test('preview is the first non-empty body line', () {
      final note = Note(
        id: 'note-3',
        title: 'عنوان',
        text: '\n\nخط اول\nخط دوم',
        createdAt: DateTime(2026, 12, 3),
        updatedAt: DateTime(2026, 12, 3),
      );
      expect(note.preview, 'خط اول');
    });

    test('preview falls back to the title when the body is empty',
        () {
      final note = Note(
        id: 'note-4',
        title: 'فقط عنوان',
        text: '',
        createdAt: DateTime(2026, 12, 3),
        updatedAt: DateTime(2026, 12, 3),
      );
      expect(note.preview, 'فقط عنوان');
    });

    test('isEmpty is true only with no title, text or photo', () {
      final empty = Note(
        id: 'note-5',
        title: '',
        text: '  ',
        createdAt: DateTime(2026, 12, 3),
        updatedAt: DateTime(2026, 12, 3),
      );
      expect(empty.isEmpty, isTrue);
      final withPhoto = Note(
        id: 'note-6',
        title: '',
        text: '',
        createdAt: DateTime(2026, 12, 3),
        updatedAt: DateTime(2026, 12, 3),
        imagePath: '/docs/note-image_1.jpg',
      );
      expect(withPhoto.isEmpty, isFalse);
    });
  });

  group('NotesStore', () {
    test('fresh install: list() is empty', () async {
      expect(await NotesStore().list(), isEmpty);
    });

    test('create + list round-trips the note', () async {
      final storeService = NotesStore();
      final created = await storeService.create(
        title: 'یادداشت اول',
        text: 'متن اول',
      );
      expect(created.id, isNotEmpty);
      expect(created.title, 'یادداشت اول');
      final notes = await storeService.list();
      expect(notes.length, 1);
      expect(notes.single.id, created.id);
      expect(notes.single.text, 'متن اول');
      expect(store[notesKey], isNotNull);
    });

    test('create with an image round-trips imagePath', () async {
      final storeService = NotesStore();
      await storeService.create(
        title: 'با عکس',
        text: '',
        imagePath: '/docs/note-image_9.png',
      );
      final notes = await storeService.list();
      expect(notes.single.imagePath, '/docs/note-image_9.png');
    });

    test('list() is sorted by last edit, newest first', () async {
      final storeService = NotesStore();
      final first = await storeService.create(title: 'اول');
      final second = await storeService.create(title: 'دوم');
      // Editing the older note must bring it to the top.
      await Future<void>.delayed(
          const Duration(milliseconds: 5));
      await storeService.update(
          first.copyWith(title: 'اول (ویرایش‌شده)'));
      final notes = await storeService.list();
      expect(
        notes.map((n) => n.id).toList(),
        [first.id, second.id],
      );
      expect(notes.first.title, 'اول (ویرایش‌شده)');
    });

    test('update changes title/text and refreshes updatedAt',
        () async {
      final storeService = NotesStore();
      final created = await storeService.create(title: 'قدیمی');
      final before = created.updatedAt;
      await Future<void>.delayed(
          const Duration(milliseconds: 5));
      final saved = await storeService.update(
        created.copyWith(title: 'جدید', text: 'متن تازه'),
      );
      expect(saved, isNotNull);
      expect(saved!.title, 'جدید');
      expect(saved.text, 'متن تازه');
      expect(saved.updatedAt.isAfter(before), isTrue);
      expect(saved.createdAt, created.createdAt);
    });

    test('update of an unknown id returns null', () async {
      final ghost = Note(
        id: 'note-ghost',
        title: 'x',
        text: 'y',
        createdAt: DateTime(2026, 12, 3),
        updatedAt: DateTime(2026, 12, 3),
      );
      expect(await NotesStore().update(ghost), isNull);
    });

    test('delete removes the note; deleting twice is safe',
        () async {
      final storeService = NotesStore();
      final created = await storeService.create(title: 'حذف‌شونده');
      await storeService.delete(created.id);
      expect(await storeService.list(), isEmpty);
      await storeService.delete(created.id);
      expect(await storeService.list(), isEmpty);
    });

    test('a corrupt blob falls back to the backup', () async {
      final storeService = NotesStore();
      final created = await storeService.create(title: 'سالم');
      // A second write seeds the backup with the good blob…
      await storeService.create(title: 'دوم');
      expect(store[backupKey], isNotNull);
      // …then the live blob is corrupted.
      store[notesKey] = 'not-json{{{';
      final notes = await storeService.list();
      expect(notes.map((n) => n.id), contains(created.id));
    });

    test('a corrupt blob with no backup yields an empty list',
        () async {
      store[notesKey] = 'not-json{{{';
      expect(await NotesStore().list(), isEmpty);
    });

    test('one corrupt entry is skipped, the rest survive',
        () async {
      final good = Note(
        id: 'note-good',
        title: 'سالم',
        text: '',
        createdAt: DateTime(2026, 12, 3),
        updatedAt: DateTime(2026, 12, 3),
      );
      store[notesKey] = jsonEncode([
        good.toJson(),
        {'title': 'بدون شناسه'},
        'not-a-map',
      ]);
      final notes = await NotesStore().list();
      expect(notes.length, 1);
      expect(notes.single.id, 'note-good');
    });

    test('a fresh store instance reads what another wrote',
        () async {
      await NotesStore().create(title: 'ماندگار', text: 'بله');
      final notes = await NotesStore().list();
      expect(notes.length, 1);
      expect(notes.single.title, 'ماندگار');
    });
  });
}
