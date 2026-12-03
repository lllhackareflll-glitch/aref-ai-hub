import '../services/safe_decode.dart';

/// One local note. Notes live ONLY on the user's device — they are
/// never sent to any server or backend (see NotesStore).
class Note {
  final String id;
  final String title;
  final String text;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Local path of an attached photo, copied into the app's
  /// documents directory by AvatarService.pickAndSaveAvatar
  /// (never the raw gallery path — it breaks when the file
  /// moves). Null when the note has no photo.
  final String? imagePath;

  const Note({
    required this.id,
    required this.title,
    required this.text,
    required this.createdAt,
    required this.updatedAt,
    this.imagePath,
  });

  factory Note.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('note without id');
    final created = safeDate(j['createdAt']);
    return Note(
      id: id,
      title: safeStr(j['title']),
      text: safeStr(j['text']),
      createdAt: created,
      updatedAt: safeDate(j['updatedAt'], created),
      imagePath: safeStrOrNull(j['imagePath']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'text': text,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        if (imagePath != null) 'imagePath': imagePath,
      };

  Note copyWith({
    String? title,
    String? text,
    DateTime? updatedAt,
    String? imagePath,
    bool removeImage = false,
  }) {
    return Note(
      id: id,
      title: title ?? this.title,
      text: text ?? this.text,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      imagePath:
          removeImage ? null : (imagePath ?? this.imagePath),
    );
  }

  /// True when the note has neither a title, text nor a photo —
  /// such a note is dropped instead of saved.
  bool get isEmpty =>
      title.trim().isEmpty &&
      text.trim().isEmpty &&
      imagePath == null;

  /// One-line preview for the list: the first non-empty line of
  /// the body, or the title when the body is empty.
  String get preview {
    final body = text.trim();
    if (body.isEmpty) return title.trim();
    return body.split('\n').firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => body,
        );
  }
}
