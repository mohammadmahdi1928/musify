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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cleanLabel = fallbackLabel.trim();
    final initial = cleanLabel.isNotEmpty
        ? cleanLabel.characters.first.toUpperCase()
        : 'M';

    final placeholder = Container(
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

    if (url == null || url!.trim().isEmpty) {
      return placeholder;
    }

    final image = CachedNetworkImage(
      imageUrl: url!,
      width: size,
      height: size,
      fit: BoxFit.cover,
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => placeholder,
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
