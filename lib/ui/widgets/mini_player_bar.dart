import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../providers/app_providers.dart';
import '../../services/audio/audio_player_controller.dart';
import '../screens/now_playing_screen.dart';
import 'artwork_image.dart';
import 'lyrics_sheet.dart';
import 'source_badge.dart';
import 'source_inspector_sheet.dart';

class MiniPlayerBar extends ConsumerStatefulWidget {
  const MiniPlayerBar({
    super.key,
    required this.isWideLayout,
    this.isLyricsOpen = false,
    this.onToggleLyrics,
  });

  final bool isWideLayout;
  final bool isLyricsOpen;
  final VoidCallback? onToggleLyrics;

  @override
  ConsumerState<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends ConsumerState<MiniPlayerBar> {
  double? _dragSeconds;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerProvider);
    final track = state.currentTrack;
    if (track == null) return const SizedBox.shrink();

    if (widget.isWideLayout) {
      return _buildDesktopBar(context, state);
    }
    return _buildMobileBar(context, state);
  }

  /// Spotify Desktop-style 3-column docked bottom player bar:
  /// Left: cover + title/artist | Center: transport + interactive seekbar | Right: source, lyrics, expand.
  Widget _buildDesktopBar(BuildContext context, PlayerUiState state) {
    final track = state.currentTrack!;
    final scheme = Theme.of(context).colorScheme;
    final palette = context.musifyPalette;
    final activeSource = state.resolvedStream?.activeCandidate.source;
    final maxSec = state.duration.inSeconds > 0
        ? state.duration.inSeconds.toDouble()
        : 1.0;
    final currentSec =
        (_dragSeconds ?? state.position.inSeconds.toDouble()).clamp(0.0, maxSec);

    return Material(
      color: scheme.surfaceContainerLow,
      child: Container(
        height: 86,
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.borderSubtle)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            // LEFT: Track artwork + metadata
            Expanded(
              flex: 3,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppTheme.radiusThumb),
                onTap: () => Navigator.of(context).push(NowPlayingScreen.route()),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Row(
                    children: [
                      Hero(
                        tag: NowPlayingScreen.artworkHeroTag,
                        child: ArtworkImage(
                          url: track.artworkUrl ??
                              state.resolvedStream?.activeCandidate.artworkUrl,
                          size: 54,
                          fallbackLabel: track.title,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                    ],
                  ),
                ),
              ),
            ),

            // CENTER: Spotify transport controls + interactive seekbar
            Expanded(
              flex: 5,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: context.l10n.t('Shuffle', 'پخش تصادفی'),
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            color: state.shuffleEnabled
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            icon: const Icon(Icons.shuffle_rounded),
                            onPressed: () => ref
                                .read(playerProvider.notifier)
                                .toggleShuffle(),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: context.l10n.t('Previous', 'قبلی'),
                            visualDensity: VisualDensity.compact,
                            iconSize: 22,
                            icon: const Icon(Icons.skip_previous_rounded),
                            onPressed: () => ref
                                .read(playerProvider.notifier)
                                .skipPrevious(),
                          ),
                          const SizedBox(width: 6),
                          if (state.isResolving || state.isBuffering)
                            const SizedBox(
                              width: 36,
                              height: 36,
                              child: Padding(
                                padding: EdgeInsets.all(7),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                ),
                              ),
                            )
                          else
                            SizedBox(
                              width: 36,
                              height: 36,
                              child: IconButton.filled(
                                padding: EdgeInsets.zero,
                                style: IconButton.styleFrom(
                                  backgroundColor: scheme.onSurface,
                                  foregroundColor: scheme.surface,
                                ),
                                tooltip: state.isPlaying ? 'Pause' : 'Play',
                                icon: Icon(
                                  state.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 22,
                                ),
                                onPressed: () => ref
                                    .read(playerProvider.notifier)
                                    .togglePlayPause(),
                              ),
                            ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: context.l10n.t('Next', 'بعدی'),
                            visualDensity: VisualDensity.compact,
                            iconSize: 22,
                            icon: const Icon(Icons.skip_next_rounded),
                            onPressed: () =>
                                ref.read(playerProvider.notifier).skipNext(),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: context.l10n.t('Repeat', 'تکرار'),
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            color: state.repeatMode != MusifyRepeatMode.off
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            icon: Icon(
                              state.repeatMode == MusifyRepeatMode.one
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                            ),
                            onPressed: () => ref
                                .read(playerProvider.notifier)
                                .cycleRepeatMode(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          SizedBox(
                            width: 40,
                            child: Text(
                              formatDuration(
                                Duration(seconds: currentSec.round()),
                              ),
                              textAlign: TextAlign.end,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3.5,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 5.5,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 12,
                                ),
                              ),
                              child: Slider(
                                value: currentSec,
                                min: 0,
                                max: maxSec,
                                onChanged: state.duration > Duration.zero
                                    ? (v) => setState(() => _dragSeconds = v)
                                    : null,
                                onChangeEnd: state.duration > Duration.zero
                                    ? (v) async {
                                        setState(() => _dragSeconds = null);
                                        await ref
                                            .read(playerProvider.notifier)
                                            .seek(Duration(seconds: v.round()));
                                      }
                                    : null,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 40,
                            child: Text(
                              formatDuration(state.duration),
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // RIGHT: Source badge + Lyrics + Expand Now Playing
            Expanded(
              flex: 3,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (activeSource != null)
                    Flexible(
                      child: SourceBadge(
                        source: activeSource,
                        matchPercent: state.resolvedStream?.activeCandidate
                                    .matchScore !=
                                null
                            ? state.resolvedStream!.activeCandidate.matchPercent
                            : null,
                        onTap: () => showSourceInspectorSheet(context),
                      ),
                    ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: context.l10n.lyrics,
                    iconSize: 20,
                    color: widget.isLyricsOpen
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                    icon: const Icon(Icons.lyrics_outlined),
                    onPressed: widget.onToggleLyrics ??
                        () => showLyricsSheet(context),
                  ),
                  IconButton(
                    tooltip: context.l10n.t('Now Playing', 'در حال پخش'),
                    iconSize: 20,
                    icon: const Icon(Icons.open_in_full_rounded),
                    onPressed: () =>
                        Navigator.of(context).push(NowPlayingScreen.route()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileBar(BuildContext context, PlayerUiState state) {
    final track = state.currentTrack!;
    final scheme = Theme.of(context).colorScheme;
    final totalMs = state.duration.inMilliseconds;
    final posMs = state.position.inMilliseconds;
    final progress = totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
                          onPressed: () => ref
                              .read(playerProvider.notifier)
                              .togglePlayPause(),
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
