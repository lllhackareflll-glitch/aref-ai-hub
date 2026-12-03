import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../council/avatar_service.dart';
import '../models/note.dart';
import 'safe_decode.dart';

/// Local-only notes store, following the DepartmentStore
/// pattern: one JSON blob in flutter_secure_storage (encrypted
/// by the OS keystore), a last-good backup blob, lenient
/// decoding (one corrupt note is skipped, a corrupt blob falls
/// back to the backup, never a throw).
///
/// Notes are stored ONLY on this device. Nothing here talks to
/// any server or backend.
class NotesStore {
  static const _key = 'turkbot_notes';
  static const _backupKey = 'turkbot_notes.bak';
  static const _storage = FlutterSecureStorage();

  /// All notes, newest-edited first.
  Future<List<Note>> list() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return [];
    final parsed = _parse(raw);
    if (parsed != null) return _sorted(parsed);
    // Whole blob unreadable: last-good backup before [].
    try {
      final backup = await _storage.read(key: _backupKey);
      if (backup != null && backup.isNotEmpty) {
        final fromBackup = _parse(backup);
        if (fromBackup != null && fromBackup.isNotEmpty) {
          return _sorted(fromBackup);
        }
      }
    } catch (_) {}
    return [];
  }

  /// Parses a stored blob; null when the blob itself is not a
  /// JSON list. Single corrupt entries are skipped, never fatal.
  List<Note>? _parse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final out = <Note>[];
      for (final e in decoded) {
        try {
          if (e is Map) {
            out.add(Note.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt note is skipped, not fatal.
        }
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  List<Note> _sorted(List<Note> notes) {
    notes.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return notes;
  }

  Future<Note> create({
    String title = '',
    String text = '',
    String? imagePath,
  }) async {
    final now = DateTime.now();
    final note = Note(
      id: newId('note'),
      title: title.trim(),
      text: text,
      createdAt: now,
      updatedAt: now,
      imagePath: imagePath,
    );
    final notes = await list();
    notes.add(note);
    await _save(notes);
    return note;
  }

  /// Saves [note] (matched by id) with a fresh [updatedAt].
  /// Returns the saved note, or null when the id is unknown.
  Future<Note?> update(Note note) async {
    final notes = await list();
    final i = notes.indexWhere((n) => n.id == note.id);
    if (i < 0) return null;
    final saved = note.copyWith(updatedAt: DateTime.now());
    notes[i] = saved;
    await _save(notes);
    return saved;
  }

  /// Deletes the note and its attached photo file, if any.
  /// Deleting a photo must never throw.
  Future<void> delete(String id) async {
    final notes = await list();
    final i = notes.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final imagePath = notes[i].imagePath;
    notes.removeAt(i);
    await _save(notes);
    if (imagePath != null) {
      await AvatarService.deleteAvatarFile(imagePath);
    }
  }

  /// Removes only the attached photo (file + reference), keeping
  /// the note itself.
  Future<Note?> removeImage(String id) async {
    final notes = await list();
    final i = notes.indexWhere((n) => n.id == id);
    if (i < 0) return null;
    final imagePath = notes[i].imagePath;
    final saved = notes[i].copyWith(
      updatedAt: DateTime.now(),
      removeImage: true,
    );
    notes[i] = saved;
    await _save(notes);
    if (imagePath != null) {
      await AvatarService.deleteAvatarFile(imagePath);
    }
    return saved;
  }

  Future<void> _save(List<Note> notes) async {
    final previous = await _storage.read(key: _key);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _backupKey, value: previous);
    }
    await _storage.write(
      key: _key,
      value: jsonEncode(notes.map((n) => n.toJson()).toList()),
    );
  }
}
