import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../models/music_models.dart';
import '../../models/stream_source.dart';
import '../../providers/app_providers.dart';
import '../../services/share/musify_link_service.dart';
import 'add_to_playlist_sheet.dart';
import 'artwork_image.dart';
import 'source_badge.dart';

class TrackTile extends ConsumerWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.isActive = false,
    this.activeSource,
    this.onAddToQueue,
    this.onInspectSources,
    this.trailingWidget,
  });

  final MusifyTrack track;
  final VoidCallback onTap;
  final bool isActive;
  final AudioSourceType? activeSource;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onInspectSources;
  final Widget? trailingWidget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final durStr = track.duration > Duration.zero
        ? formatDuration(track.duration)
        : '';

    return Material(
      color: isActive
          ? scheme.primaryContainer.withValues(alpha: 0.35)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(AppTheme.radiusThumb),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusThumb),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              ArtworkImage(
                url: track.artworkUrl,
                size: 48,
                fallbackLabel: track.title,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: isActive ? scheme.primary : scheme.onSurface,
                            fontSize: 15,
                          ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (track.explicit) ...[
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              'E',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ),
                        ],
                        Expanded(
                          child: Text(
                            track.artistDisplay,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  fontSize: 13,
                                ),
                          ),
                        ),
                        if (activeSource != null) ...[
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 118),
                            child: SourceBadge(
                              source: activeSource!,
                              compact: true,
                              onTap: onInspectSources,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (durStr.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  durStr,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ],
              ?trailingWidget,
              if (onAddToQueue != null)
                PopupMenuButton<String>(
                  tooltip: 'Track options',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 36,
                  ),
                  icon: Icon(
                    Icons.more_vert,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  onSelected: (value) async {
                    if (value == 'queue') {
                      onAddToQueue?.call();
                    } else if (value == 'playlist') {
                      showAddToPlaylistSheet(context, track);
                    } else if (value == 'share') {
                      final link = await MusifyLinkService.instance
                          .buildTrackShareLink(
                        track,
                        spotifyApi: ref.read(spotifyApiServiceProvider),
                      );
                      final openedSheet =
                          await MusifyLinkService.instance.shareText(
                        text: '${track.title} — ${track.artistDisplay}\n$link',
                        subject: track.title,
                      );
                      if (!openedSheet && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              context.l10n.t(
                                'Link copied to clipboard',
                                'لینک در کلیپ‌بورد کپی شد',
                              ),
                            ),
                          ),
                        );
                      }
                    } else if (value == 'sources') {
                      onInspectSources?.call();
                    }
                  },
                  itemBuilder: (ctx) {
                    final l10n = ctx.l10n;
                    return [
                    PopupMenuItem(
                      value: 'queue',
                      child: ListTile(
                        leading: const Icon(Icons.queue_music),
                        title: Text(l10n.addToQueue),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'playlist',
                      child: ListTile(
                        leading: const Icon(Icons.playlist_add),
                        title: Text(l10n.addToPlaylist),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'share',
                      child: ListTile(
                        leading: const Icon(Icons.share_rounded),
                        title: Text(l10n.t('Share link', 'اشتراک‌گذاری لینک')),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    if (onInspectSources != null)
                      PopupMenuItem(
                        value: 'sources',
                        child: ListTile(
                          leading: const Icon(Icons.tune),
                          title: Text(l10n.chooseStreamSource),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                  ];
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
