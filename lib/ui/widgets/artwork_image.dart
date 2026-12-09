import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

class ArtworkImage extends StatelessWidget {
  const ArtworkImage({
    super.key,
    required this.url,
    required this.size,
    this.borderRadius = AppTheme.radiusThumb,
    this.fallbackLabel = 'M',
    this.circular = false,
  });

  final String? url;
  final double size;
  final double borderRadius;
  final String fallbackLabel;
  final bool circular;

  Widget _buildPlaceholder(ColorScheme scheme) {
    final cleanLabel = fallbackLabel.trim();
    final initial = cleanLabel.isNotEmpty
        ? cleanLabel.characters.first.toUpperCase()
        : 'M';

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : BorderRadius.circular(borderRadius),
      ),
      child: Text(
        initial,
        style: TextStyle(
          fontSize: (size * 0.36).clamp(14.0, 40.0),
          fontWeight: FontWeight.w700,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (url == null || url!.trim().isEmpty) {
      return _buildPlaceholder(scheme);
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = (size * dpr).round().clamp(64, 512);

    final image = CachedNetworkImage(
      imageUrl: url!,
      width: size,
      height: size,
      memCacheWidth: cachePx,
      memCacheHeight: cachePx,
      fit: BoxFit.cover,
      fadeInDuration: const Duration(milliseconds: 100),
      fadeOutDuration: Duration.zero,
      placeholder: (_, _) => _buildPlaceholder(scheme),
      errorWidget: (_, _, _) => _buildPlaceholder(scheme),
    );

    if (circular) {
      return ClipOval(child: SizedBox(width: size, height: size, child: image));
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(width: size, height: size, child: image),
    );
  }
}
