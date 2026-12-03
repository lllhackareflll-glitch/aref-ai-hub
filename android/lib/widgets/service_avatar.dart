import 'package:flutter/material.dart';

import '../council/widgets/council_avatar.dart';
import '../models/account.dart';
import '../services/provider_urls.dart';

/// Service avatar: the one-liner every screen should use for a
/// provider / account avatar. It resolves the slug to its brand
/// identity ([brandIdentityForSlug]) and delegates all rendering
/// to [CouncilAvatar] — no duplicated avatar logic here.
///
/// Priority (from [CouncilAvatar]): the account's saved profile
/// photo first, then the service's brand logo asset, then the
/// brand letter on the brand colour; an unknown slug gets its
/// first letter on a deterministic colour.
///
/// The per-account [AgentAccount.avatarColor] (the user's own
/// choice) is passed through as [CouncilAvatar.avatarColor], so
/// it only shows when the slug has no brand colour — i.e. for an
/// unknown provider. For a known service the brand colour wins,
/// so every account of that service is recognisable as the
/// service; accounts are told apart by name / photo.
class ServiceAvatar extends StatelessWidget {
  /// Provider slug (see [providerCatalog]); unknown slugs are
  /// fine — they get the deterministic fallback identity.
  final String slug;

  /// Saved profile-photo path (wins over the brand logo).
  final String? avatarPath;

  /// User-chosen avatar colour; only used when the slug has no
  /// brand colour (unknown provider).
  final int? avatarColor;

  /// Name shown as the letter fallback when there is no photo
  /// and no logo (the brand letter wins over this when the
  /// service has one).
  final String name;

  final double radius;

  const ServiceAvatar({
    super.key,
    required this.slug,
    required this.name,
    this.avatarPath,
    this.avatarColor,
    this.radius = 20,
  });

  /// Avatar for a catalog provider. [name] defaults to the
  /// provider's label; [avatarPath]/[avatarColor] are an
  /// account's own photo / colour when one is shown.
  factory ServiceAvatar.forProvider(
    ProviderInfo info, {
    String? avatarPath,
    int? avatarColor,
    String? name,
    double radius = 20,
  }) {
    return ServiceAvatar(
      slug: info.slug,
      name: name ?? info.label,
      avatarPath: avatarPath,
      avatarColor: avatarColor,
      radius: radius,
    );
  }

  /// Avatar for an account: slug, display name, photo and colour
  /// all come from the account.
  factory ServiceAvatar.forAccount(
    AgentAccount account, {
    double radius = 20,
  }) {
    return ServiceAvatar(
      slug: account.providerSlug,
      name: account.displayName,
      avatarPath: account.avatarPath,
      avatarColor: account.avatarColor,
      radius: radius,
    );
  }

  @override
  Widget build(BuildContext context) {
    final identity = brandIdentityForSlug(slug);
    return CouncilAvatar(
      avatarPath: avatarPath,
      avatarColor: avatarColor,
      name: name,
      radius: radius,
      brandAsset: identity.assetPath,
      brandColor: identity.colorValue,
      brandLetter: identity.letter,
    );
  }
}
