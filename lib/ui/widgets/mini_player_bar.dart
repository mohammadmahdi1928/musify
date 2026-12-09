import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../providers/app_providers.dart';
import '../screens/now_playing_screen.dart';
import 'artwork_image.dart';
import 'source_badge.dart';
import 'source_inspector_sheet.dart';

class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({
    super.key,
    required this.isWideLayout,
  });

  final bool isWideLayout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final track = state.currentTrack;
    if (track == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final activeSource = state.resolvedStream?.activeCandidate.source;
    final totalMs = state.duration.inMilliseconds;
    final posMs = state.position.inMilliseconds;
    final progress =
        totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isWideLayout ? 16 : 8,
        vertical: 6,
      ),
      child: Material(
        elevation: 4,
        shadowColor: scheme.shadow.withValues(alpha: 0.25),
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusCard),
          side: BorderSide(color: context.musifyPalette.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: GestureDetector(
          onVerticalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) < -240) {
              Navigator.of(context).push(NowPlayingScreen.route());
            }
          },
          child: InkWell(
            onTap: () {
              Navigator.of(context).push(NowPlayingScreen.route());
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                  child: Row(
                    children: [
                      Hero(
                        tag: NowPlayingScreen.artworkHeroTag,
                        child: ArtworkImage(
                          url: track.artworkUrl,
                          size: 46,
                          fallbackLabel: track.title,
                        ),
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
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            state.isResolving
                                ? context.l10n.findingAudioSource
                                : state.errorMessage != null
                                    ? context.l10n.playbackErrorRetry
                                    : track.artistDisplay,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: state.errorMessage != null
                                      ? scheme.error
                                      : scheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                    if (activeSource != null && isWideLayout) ...[
                      const SizedBox(width: 8),
                      SourceBadge(
                        source: activeSource,
                        matchPercent: state.resolvedStream?.activeCandidate
                                    .matchScore !=
                                null
                            ? state.resolvedStream!.activeCandidate.matchPercent
                            : null,
                        onTap: () => showSourceInspectorSheet(context),
                      ),
                    ],
                    if (isWideLayout && state.duration > Duration.zero) ...[
                      const SizedBox(width: 14),
                      Text(
                        '${formatDuration(state.position)} / ${formatDuration(state.duration)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    if (state.isResolving || state.isBuffering)
                      const Padding(
                        padding: EdgeInsets.all(10),
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        ),
                      )
                    else
                      IconButton(
                        tooltip: state.isPlaying ? 'Pause' : 'Play',
                        icon: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          child: Icon(
                            state.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            key: ValueKey(state.isPlaying),
                          ),
                        ),
                        onPressed: () =>
                            ref.read(playerProvider.notifier).togglePlayPause(),
                      ),
                    IconButton(
                      tooltip: 'Next track',
                      icon: const Icon(Icons.skip_next_rounded),
                      onPressed: () =>
                          ref.read(playerProvider.notifier).skipNext(),
                    ),
                  ],
                ),
              ),
              LinearProgressIndicator(
                value: state.isResolving ? null : progress,
                minHeight: 2.5,
                backgroundColor: scheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(scheme.primary),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
