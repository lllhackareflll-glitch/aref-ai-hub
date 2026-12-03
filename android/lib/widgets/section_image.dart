import 'dart:io';

import 'package:flutter/material.dart';

import '../council/avatar_service.dart';
import '../screens/purple_style.dart';
import '../services/section_image_service.dart';

/// Home-menu section card image (Item 4, E1a + E2).
///
/// When [imagePath] points at an existing file, the image is
/// drawn with `Image.file` inside a circle — the [Image] widget
/// decodes an animated GIF frame by frame, so a GIF section
/// image actually animates. When there is no image, the exact
/// 40 px icon circle the home menu uses today is drawn instead,
/// so a section without a custom image looks byte-for-byte like
/// it did before.
///
/// This widget only RENDERS. Picking/saving lives in
/// [EditableSectionImage] (tap = pick) and in
/// [SectionImageStore] (persistence); the home menu
/// (`screens/messenger_screen.dart`, owned by the coordinator)
/// passes the stored path in — see the `_menuCard` integration
/// snippet in the Item 4 report.
class SectionImageView extends StatelessWidget {
  /// Local image path from [SectionImageStore] (null = no custom
  /// image — show the icon).
  final String? imagePath;

  /// The section's icon, shown when there is no image.
  final IconData icon;

  /// Diameter of the circle. The home menu uses 40.
  final double size;

  /// Gold styling for the icon circle (Home / Council cards).
  final bool gold;

  /// Gold avatar circle (the guide "؟" badge) — kept for the
  /// guide card, which renders its badge instead of an icon.
  final bool goldAvatar;

  const SectionImageView({
    super.key,
    required this.imagePath,
    required this.icon,
    this.size = 40,
    this.gold = false,
    this.goldAvatar = false,
  });

  @override
  Widget build(BuildContext context) {
    final path = imagePath;
    if (path != null &&
        path.isNotEmpty &&
        File(path).existsSync()) {
      return SizedBox(
        width: size,
        height: size,
        child: ClipOval(
          child: Image.file(
            File(path),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _iconCircle(),
          ),
        ),
      );
    }
    return _iconCircle();
  }

  /// The menu's icon circle, unchanged from `_menuCard`.
  Widget _iconCircle() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: goldAvatar
            ? PurpleStyle.warnAmber
            : gold
                ? PurpleStyle.warnAmber.withOpacity(0.25)
                : PurpleStyle.accent.withOpacity(0.25),
        shape: BoxShape.circle,
      ),
      child: goldAvatar
          ? Center(
              child: Text(
                '؟',
                style: TextStyle(
                  color: PurpleStyle.bgMid,
                  fontWeight: FontWeight.bold,
                  fontSize: size * 0.5,
                ),
              ),
            )
          : Icon(
              icon,
              color: gold
                  ? PurpleStyle.warnAmber
                  : PurpleStyle.lavender,
              size: size * 0.5,
            ),
    );
  }
}

/// Tappable section-image picker: the section image with a small
/// camera badge. Tapping it opens the image picker
/// ([AvatarService.pickAndSaveImage], photo or GIF, max 5 MiB),
/// deletes the previous image file when it is replaced, and
/// reports the new saved path (or null when the image is removed)
/// through [onChanged] — the caller saves that path with
/// [SectionImageStore.setImage] (or removes it with
/// [SectionImageStore.removeImage]).
///
/// The home menu does NOT use this widget directly — a card tap
/// navigates, so the menu picks the image on long-press instead
/// (see the `_menuCard` snippet in the Item 4 report). This
/// widget is for a future manage-sections row / settings entry
/// that edits one section's image on its own screen.
class EditableSectionImage extends StatelessWidget {
  /// Section id (e.g. 'home', 'council') — only used for the
  /// saved file-name prefix.
  final String sectionId;

  /// Current saved image path (null = no image yet).
  final String? imagePath;

  /// The section's icon, shown when there is no image.
  final IconData icon;

  final double size;
  final bool gold;
  final bool goldAvatar;

  /// Called with the new saved path after a pick, or null when
  /// the image is removed. The caller persists it.
  final ValueChanged<String?> onChanged;

  /// Show the small × badge that removes the image (only when
  /// [imagePath] is set). Defaults to true.
  final bool showRemoveButton;

  const EditableSectionImage({
    super.key,
    required this.sectionId,
    required this.imagePath,
    required this.icon,
    required this.onChanged,
    this.size = 40,
    this.gold = false,
    this.goldAvatar = false,
    this.showRemoveButton = true,
  });

  Future<void> _pick(BuildContext context) async {
    try {
      final picked = await AvatarService.pickAndSaveImage(
        prefix: 'section-image-$sectionId',
      );
      if (picked == null || !context.mounted) return;
      final old = imagePath;
      if (old != null && old != picked) {
        await AvatarService.deleteAvatarFile(old);
      }
      onChanged(picked);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('انتخاب عکس انجام نشد: $e')),
      );
    }
  }

  Future<void> _remove() async {
    final old = imagePath;
    if (old != null) await AvatarService.deleteAvatarFile(old);
    onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final badgeRadius = size * 0.19;
    return GestureDetector(
      onTap: () => _pick(context),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          SectionImageView(
            imagePath: imagePath,
            icon: icon,
            size: size,
            gold: gold,
            goldAvatar: goldAvatar,
          ),
          Positioned(
            right: -2,
            bottom: -2,
            child: CircleAvatar(
              radius: badgeRadius,
              backgroundColor: Theme.of(context).colorScheme.primary,
              child: Icon(
                Icons.camera_alt,
                size: badgeRadius * 1.1,
                color: Colors.white,
              ),
            ),
          ),
          if (showRemoveButton && imagePath != null)
            Positioned(
              right: -2,
              top: -2,
              child: GestureDetector(
                onTap: _remove,
                child: CircleAvatar(
                  radius: badgeRadius * 0.85,
                  backgroundColor: Colors.red.shade600,
                  child: Icon(
                    Icons.close,
                    size: badgeRadius,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
