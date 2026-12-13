import 'package:flutter/material.dart';

import '../council/avatar_service.dart';
import '../council/widgets/council_avatar.dart';
import '../services/provider_urls.dart';

/// Tappable profile-photo picker: the avatar with a small camera
/// badge. Tapping it opens the image picker
/// ([AvatarService.pickAndSaveAvatar] — photo or animated GIF,
/// max 5 MiB), deletes the previous photo file when it is
/// replaced, and reports the new saved path (or null when the
/// photo is removed) through [onChanged] — the calling screen
/// owns saving that path into its model. A picked GIF animates:
/// the avatar is drawn with `Image.file` (see [CouncilAvatar]).
///
/// This widget never talks to any store: it only returns the path.
/// Errors (e.g. a photo over the 5 MiB cap) are shown as a Persian
/// SnackBar. Cancelling the picker does nothing.
class EditableAvatar extends StatelessWidget {
  /// Current saved photo path (null = no photo yet).
  final String? avatarPath;

  /// Name for the letter fallback.
  final String name;

  final double radius;

  /// Brand logo / colour / letter passed through to the avatar
  /// (see [CouncilAvatar]); nulls are fine.
  final String? brandAsset;
  final int? brandColor;
  final String? brandLetter;
  final String? role;

  /// Prefix for the saved file name (see
  /// [AvatarService.pickAndSaveAvatar]); e.g. 'council-avatar'
  /// or 'account-avatar'.
  final String prefix;

  /// Called with the new saved path after a pick, or null when
  /// the photo is removed. The caller saves it in its model.
  final ValueChanged<String?> onChanged;

  /// Show the small × badge that removes the photo (only when
  /// [avatarPath] is set). Defaults to true.
  final bool showRemoveButton;

  const EditableAvatar({
    super.key,
    required this.avatarPath,
    required this.name,
    required this.onChanged,
    this.radius = 28,
    this.brandAsset,
    this.brandColor,
    this.brandLetter,
    this.role,
    this.prefix = 'avatar',
    this.showRemoveButton = true,
  });

  /// Avatar for a service slug: brand logo / colour / letter are
  /// resolved from [brandIdentityForSlug] automatically.
  factory EditableAvatar.forService({
    Key? key,
    required String slug,
    required String? avatarPath,
    required String name,
    required ValueChanged<String?> onChanged,
    double radius = 28,
    String prefix = 'avatar',
    bool showRemoveButton = true,
  }) {
    final identity = brandIdentityForSlug(slug);
    return EditableAvatar(
      key: key,
      avatarPath: avatarPath,
      name: name,
      onChanged: onChanged,
      radius: radius,
      brandAsset: identity.assetPath,
      brandColor: identity.colorValue,
      brandLetter: identity.letter,
      prefix: prefix,
      showRemoveButton: showRemoveButton,
    );
  }

  Future<void> _pick(BuildContext context) async {
    try {
      final picked =
          await AvatarService.pickAndSaveAvatar(prefix: prefix);
      if (picked == null || !context.mounted) return;
      final old = avatarPath;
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
    final old = avatarPath;
    if (old != null) await AvatarService.deleteAvatarFile(old);
    onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final badgeRadius = radius * 0.38;
    return GestureDetector(
      onTap: () => _pick(context),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          CouncilAvatar(
            avatarPath: avatarPath,
            name: name,
            radius: radius,
            brandAsset: brandAsset,
            brandColor: brandColor,
            brandLetter: brandLetter,
            role: role,
          ),
          // Camera badge (bottom-right): the tap target hint.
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
          // Remove badge (top-right): only when a photo exists.
          if (showRemoveButton && avatarPath != null)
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
