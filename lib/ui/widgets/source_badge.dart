import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../models/stream_source.dart';

class SourceBadge extends StatelessWidget {
  const SourceBadge({
    super.key,
    required this.source,
    this.matchPercent,
    this.onTap,
    this.compact = false,
  });

  final AudioSourceType source;
  final int? matchPercent;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = context.musifyPalette;

    final isSpotifyDirect = source == AudioSourceType.spotifyConnect;

    final bg = isSpotifyDirect
        ? scheme.primaryContainer
        : palette.accentContainer;
    final fg = isSpotifyDirect
        ? scheme.onPrimaryContainer
        : palette.onAccentContainer;

    final icon = switch (source) {
      AudioSourceType.spotifyConnect => Icons.speaker_group_outlined,
      AudioSourceType.youtubeMusic => Icons.play_circle_outline,
      AudioSourceType.jioSaavn => Icons.music_note_outlined,
      AudioSourceType.radioJavan => Icons.radio_outlined,
      AudioSourceType.soundCloud => Icons.graphic_eq_outlined,
      AudioSourceType.dailymotion => Icons.ondemand_video_outlined,
      AudioSourceType.audius => Icons.album_outlined,
      AudioSourceType.archiveOrg => Icons.library_music_outlined,
      AudioSourceType.hearThis => Icons.podcasts_outlined,
    };

    final labelText = matchPercent != null && !compact
        ? '${source.shortLabel} · $matchPercent%'
        : source.shortLabel;

    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: compact ? 13 : 15, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              labelText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return badge;

    return Semantics(
      button: true,
      label: 'Audio source ${source.displayName}. Activate to inspect or switch sources.',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        child: badge,
      ),
    );
  }
}
