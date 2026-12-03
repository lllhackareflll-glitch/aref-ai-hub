import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../council/avatar_service.dart';
import '../models/note.dart';
import '../services/notes_service.dart';
import 'purple_style.dart';

/// Notes screen: a local-only notepad (see [NotesStore]).
///
/// List of notes (title + text preview + date), a gold "+"
/// button for a new note, and an editor per note (title +
/// multi-line text + optional photo, autosave + explicit save,
/// delete with confirmation). Nothing here is sent anywhere —
/// notes stay on the device.
class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final NotesStore _store = NotesStore();
  List<Note> _notes = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final notes = await _store.list();
    if (!mounted) return;
    setState(() {
      _notes = notes;
      _loading = false;
    });
  }

  Future<void> _openEditor(Note? note) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            _NoteEditorScreen(store: _store, note: note),
      ),
    );
    await _load();
  }

  Future<void> _confirmDelete(Note note) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: PurpleStyle.bgMid,
        title: const Text(
          'حذف یادداشت؟',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          '«${note.title.trim().isEmpty ? 'بدون عنوان' : note.title.trim()}» برای همیشه حذف می‌شود.',
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(
              'انصراف',
              style: TextStyle(color: PurpleStyle.lavender),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'حذف',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _store.delete(note.id);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('یادداشت حذف شد.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'بازگشت',
              onPressed: () => Navigator.pop(context),
            ),
            title: const Text('یادداشت‌ها'),
          ),
          floatingActionButton: FloatingActionButton(
            backgroundColor: PurpleStyle.warnAmber,
            foregroundColor: PurpleStyle.bgMid,
            tooltip: 'یادداشت جدید',
            onPressed: () => _openEditor(null),
            child: const Icon(Icons.add),
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _notes.isEmpty
                  ? _emptyState()
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(
                          16, 8, 16, 96),
                      itemCount: _notes.length,
                      itemBuilder: (context, index) {
                        final note = _notes[index];
                        return Padding(
                          padding:
                              const EdgeInsets.only(bottom: 12),
                          child: _noteCard(note),
                        );
                      },
                    ),
        ),
      ),
    );
  }

  /// Beautiful empty state (not a grey text): a gold icon, a
  /// short line, and a gold button that creates the first note.
  Widget _emptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: PurpleStyle.warnAmber.withOpacity(0.2),
                shape: BoxShape.circle,
                border: Border.all(
                  color: PurpleStyle.warnAmber.withOpacity(0.4),
                ),
              ),
              child: const Icon(
                Icons.edit_note,
                color: PurpleStyle.warnAmber,
                size: 44,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'هنوز یادداشتی نداری',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'ایده‌ها، رمزها و چیزهایی که نمی‌خواهی یادت برود را اینجا بنویس — فقط روی همین گوشی می‌مانند.',
              style: TextStyle(
                color: PurpleStyle.labelText,
                fontSize: 14,
                height: 1.8,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () => _openEditor(null),
              icon: const Icon(Icons.add, size: 20),
              label: const Text(
                'ساخت اولین یادداشت',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: PurpleStyle.warnAmber,
                foregroundColor: PurpleStyle.bgMid,
                padding: const EdgeInsets.symmetric(
                    horizontal: 24, vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _noteCard(Note note) {
    final title = note.title.trim().isEmpty
        ? 'بدون عنوان'
        : note.title.trim();
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _openEditor(note),
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: PurpleStyle.glass(radius: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: PurpleStyle.warnAmber.withOpacity(0.2),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.edit_note,
                color: PurpleStyle.warnAmber,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    note.preview,
                    style: const TextStyle(
                      color: PurpleStyle.labelText,
                      fontSize: 13,
                      height: 1.6,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        _formatDate(note.updatedAt),
                        style: const TextStyle(
                          color: PurpleStyle.faintText,
                          fontSize: 12,
                        ),
                      ),
                      if (note.imagePath != null) ...[
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.image,
                          color: PurpleStyle.faintText,
                          size: 14,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.delete_outline,
                color: PurpleStyle.faintText,
                size: 20,
              ),
              tooltip: 'حذف یادداشت',
              onPressed: () => _confirmDelete(note),
            ),
          ],
        ),
      ),
    );
  }

  /// Today: «امروز 14:32», otherwise «2026/12/03».
  static String _formatDate(DateTime date) {
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final isToday = now.year == date.year &&
        now.month == date.month &&
        now.day == date.day;
    if (isToday) {
      return 'امروز ${two(date.hour)}:${two(date.minute)}';
    }
    return '${date.year}/${two(date.month)}/${two(date.day)}';
  }
}

/// Editor for one note: title field + multi-line text field +
/// optional photo. Saves automatically 800 ms after the last
/// keystroke (and once more when the page closes), and also has
/// an explicit save button. Deleting asks for confirmation.
class _NoteEditorScreen extends StatefulWidget {
  const _NoteEditorScreen({required this.store, this.note});

  final NotesStore store;
  final Note? note;

  @override
  State<_NoteEditorScreen> createState() =>
      _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<_NoteEditorScreen> {
  late final TextEditingController _titleController;
  late final TextEditingController _textController;
  Note? _note;
  String? _imagePath;
  Timer? _saveTimer;
  bool _saving = false;

  bool get _isNew => widget.note == null;

  @override
  void initState() {
    super.initState();
    _note = widget.note;
    _imagePath = widget.note?.imagePath;
    _titleController =
        TextEditingController(text: widget.note?.title ?? '');
    _textController =
        TextEditingController(text: widget.note?.text ?? '');
    _titleController.addListener(_scheduleSave);
    _textController.addListener(_scheduleSave);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    // Final save on close (fire-and-forget: the page is going
    // away, but the write itself is awaited by the store).
    _saveNow();
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 800),
      _saveNow,
    );
  }

  /// Persists the current fields. An untouched empty note is
  /// never created; a note that became empty is deleted instead
  /// of kept as a blank row.
  Future<void> _saveNow() async {
    final title = _titleController.text;
    final text = _textController.text;
    final empty = title.trim().isEmpty &&
        text.trim().isEmpty &&
        _imagePath == null;
    final current = _note;
    if (empty) {
      if (current != null) {
        _note = null;
        await widget.store.delete(current.id);
      }
      return;
    }
    if (current == null) {
      final created = await widget.store.create(
        title: title,
        text: text,
        imagePath: _imagePath,
      );
      _note = created;
      // The delete button appears once the note exists; skip
      // during dispose (mounted is false there).
      if (mounted) setState(() {});
    } else {
      final saved = await widget.store.update(
        current.copyWith(
          title: title,
          text: text,
          imagePath: _imagePath,
        ),
      );
      if (saved != null) _note = saved;
    }
  }

  Future<void> _saveManually() async {
    setState(() => _saving = true);
    await _saveNow();
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('یادداشت ذخیره شد.')),
    );
  }

  /// Picks a photo or animated GIF (max 5 MiB, same rule as
  /// avatars — see [AvatarService.maxImageBytes]) and copies it
  /// into the app documents directory. A GIF attachment animates
  /// in the editor below ([Image.file] decodes it frame by
  /// frame). Picking first means attaching works even on a
  /// still-empty note: the note is created with the photo. A
  /// replaced photo's old file is deleted.
  Future<void> _attachImage() async {
    String? picked;
    try {
      picked = await AvatarService.pickAndSaveImage(
        prefix: 'note-image',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
      return;
    }
    if (picked == null || !mounted) return;
    final oldPath = _imagePath;
    _imagePath = picked;
    await _saveNow();
    if (oldPath != null) {
      await AvatarService.deleteAvatarFile(oldPath);
    }
    if (mounted) setState(() {});
  }

  Future<void> _removeImage() async {
    final current = _note;
    if (current == null) return;
    final oldPath = _imagePath;
    _imagePath = null;
    final saved = await widget.store.removeImage(current.id);
    if (saved != null) _note = saved;
    if (oldPath != null) {
      await AvatarService.deleteAvatarFile(oldPath);
    }
    if (mounted) setState(() {});
  }

  Future<void> _confirmDelete() async {
    final current = _note;
    if (current == null) {
      Navigator.pop(context);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: PurpleStyle.bgMid,
        title: const Text(
          'حذف یادداشت؟',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'این یادداشت برای همیشه حذف می‌شود.',
          style: TextStyle(color: PurpleStyle.labelText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(
              'انصراف',
              style: TextStyle(color: PurpleStyle.lavender),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'حذف',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.store.delete(current.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'بازگشت',
              onPressed: () => Navigator.pop(context),
            ),
            title:
                Text(_isNew ? 'یادداشت جدید' : 'ویرایش یادداشت'),
            actions: [
              IconButton(
                icon: const Icon(Icons.image),
                tooltip: 'افزودن عکس یا گیف',
                onPressed: _attachImage,
              ),
              IconButton(
                icon: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check),
                tooltip: 'ذخیره',
                onPressed: _saving ? null : _saveManually,
              ),
              if (_note != null)
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'حذف یادداشت',
                  onPressed: _confirmDelete,
                ),
            ],
          ),
          body: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              children: [
                if (_imagePath != null)
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          File(_imagePath!),
                          height: 180,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              const SizedBox(
                            height: 180,
                            child: Center(
                              child: Icon(
                                Icons.broken_image,
                                color: PurpleStyle.faintText,
                                size: 40,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: CircleAvatar(
                          backgroundColor:
                              Colors.black.withOpacity(0.6),
                          radius: 16,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            icon: const Icon(
                              Icons.close,
                              color: Colors.white,
                              size: 16,
                            ),
                            tooltip: 'حذف عکس',
                            onPressed: _removeImage,
                          ),
                        ),
                      ),
                      // Animated attachments say so: a small GIF
                      // badge so a GIF is recognisable as
                      // animated (it plays via Image.file above).
                      if (AvatarService.isGifPath(_imagePath))
                        Positioned(
                          bottom: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'GIF',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                if (_imagePath != null) const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 4),
                  decoration: PurpleStyle.glass(radius: 16),
                  child: TextField(
                    controller: _titleController,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 17,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'عنوان',
                      hintStyle:
                          TextStyle(color: PurpleStyle.faintText),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: PurpleStyle.glass(radius: 16),
                    child: TextField(
                      controller: _textController,
                      maxLines: null,
                      expands: true,
                      keyboardType: TextInputType.multiline,
                      textAlignVertical: TextAlignVertical.top,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.8,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'متن یادداشت…',
                        hintStyle: TextStyle(
                            color: PurpleStyle.faintText),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'به‌صورت خودکار ذخیره می‌شود.',
                  style: TextStyle(
                    color: PurpleStyle.faintText,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
