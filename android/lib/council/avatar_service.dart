import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Picks a profile picture and copies it into the app's documents
/// directory, so the stored path stays valid (never store the raw
/// gallery/download path — it breaks when the file moves).
///
/// No new dependency: `file_picker` + `path_provider` are already
/// in pubspec.yaml.
class AvatarService {
  /// Max avatar file size: 2 MiB.
  static const int maxAvatarBytes = 2 * 1024 * 1024;

  /// Opens the image picker, copies the chosen image into the app
  /// documents directory under a unique name
  /// (`prefix_<millis>.<ext>`) and returns the full saved path.
  ///
  /// Returns null when the user cancels the picker.
  /// Throws an [Exception] with a Persian message when the chosen
  /// file is larger than 2 MiB or cannot be read/saved.
  static Future<String?> pickAndSaveAvatar({
    String prefix = 'council-avatar',
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return null;
    final picked = result.files.single;

    List<int> bytes;
    if (picked.bytes != null) {
      bytes = picked.bytes!;
    } else if (picked.path != null) {
      final source = File(picked.path!);
      if (!await source.exists()) {
        throw Exception('فایل انتخاب‌شده پیدا نشد.');
      }
      bytes = await source.readAsBytes();
    } else {
      throw Exception('خواندن عکس انتخاب‌شده ممکن نشد.');
    }

    if (bytes.length > maxAvatarBytes) {
      throw Exception(
          'حجم عکس بیشتر از ۲ مگابایت است؛ لطفاً عکس کوچک‌تری انتخاب کنید.');
    }

    final ext = _safeExtension(picked.extension);
    final dir = await getApplicationDocumentsDirectory();
    final fileName =
        '${prefix}_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final target = File('${dir.path}/$fileName');
    await target.writeAsBytes(bytes, flush: true);
    return target.path;
  }

  /// Safely deletes an avatar file. A missing file is not an
  /// error, and any failure is swallowed — deleting an avatar must
  /// never crash the caller.
  static Future<void> deleteAvatarFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Ignore: avatar cleanup must never throw.
    }
  }

  /// Keeps only a short alphanumeric image extension; anything
  /// else falls back to `jpg` so the saved name is always safe.
  static String _safeExtension(String? extension) {
    const allowed = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic'};
    final ext = (extension ?? '').trim().toLowerCase();
    if (allowed.contains(ext)) return ext;
    if (RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext)) return ext;
    return 'jpg';
  }
}
