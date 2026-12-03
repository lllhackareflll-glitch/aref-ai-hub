import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Picks a profile picture (photo or animated GIF) and copies it
/// into the app's documents directory, so the stored path stays
/// valid (never store the raw gallery/download path — it breaks
/// when the file moves).
///
/// No new dependency: `file_picker` + `path_provider` are already
/// in pubspec.yaml.
///
/// This is the SINGLE picking/saving path for every image the
/// user sets in the app — account avatars, council agent avatars,
/// per-account / per-provider app icons, home-menu section images
/// and note attachments all go through here, so they all share
/// one size limit, one GIF policy and one storage location.
class AvatarService {
  /// Max image file size: 5 MiB — one consistent limit for
  /// avatars, app icons, section images and note attachments
  /// (see [maxImageBytes]).
  ///
  /// Why 5 MiB and not the old 2 MiB: an animated GIF is a
  /// multi-frame image, so a short GIF that looks small on
  /// screen is easily 2–4 MiB on disk; a 2 MiB cap would reject
  /// most usable GIFs while still photos almost never need it.
  /// 5 MiB is still tiny next to the app's documents directory
  /// (a handful of images per account), and the cap is enforced
  /// before the copy, so a huge file can never fill storage.
  static const int maxAvatarBytes = 5 * 1024 * 1024;

  /// Alias of [maxAvatarBytes]: the same 5 MiB cap, named for
  /// callers that are not avatars (note attachments, section
  /// images, app icons). There is deliberately only ONE limit —
  /// no caller may invent its own silent cap.
  static const int maxImageBytes = maxAvatarBytes;

  /// True when [path] points at a GIF file (by extension only —
  /// the file itself is never read here). Used to show a small
  /// "GIF" badge on animated attachments.
  static bool isGifPath(String? path) {
    final p = (path ?? '').trim().toLowerCase();
    return p.endsWith('.gif');
  }

  /// Opens the image picker, copies the chosen image into the app
  /// documents directory under a unique name
  /// (`prefix_<millis>.<ext>`) and returns the full saved path.
  ///
  /// Photos and animated GIFs are both accepted: the picker is
  /// [FileType.image] (which includes GIFs) and 'gif' is in the
  /// allowed extensions, so a picked GIF is saved with its
  /// `.gif` extension intact — the display widgets animate it
  /// from that file (see [CouncilAvatar] / `Image.file`).
  ///
  /// Returns null when the user cancels the picker.
  /// Throws an [Exception] with a Persian message when the chosen
  /// file is larger than 5 MiB or cannot be read/saved.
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
          'حجم عکس بیشتر از ۵ مگابایت است؛ لطفاً عکس کوچک‌تری انتخاب کنید.');
    }

    final ext = _safeExtension(picked.extension);
    final dir = await getApplicationDocumentsDirectory();
    final fileName =
        '${prefix}_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final target = File('${dir.path}/$fileName');
    await target.writeAsBytes(bytes, flush: true);
    return target.path;
  }

  /// Same as [pickAndSaveAvatar], named for callers that are not
  /// avatars (note attachments, section images, app icons) — one
  /// implementation, one limit, one storage rule.
  static Future<String?> pickAndSaveImage({
    String prefix = 'image',
  }) =>
      pickAndSaveAvatar(prefix: prefix);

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
