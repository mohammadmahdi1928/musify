import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../providers/app_providers.dart';
import '../../services/audio/audio_player_controller.dart';
import '../../services/share/musify_link_service.dart';
import '../../services/storage/audio_cache_service.dart';
import '../widgets/add_to_playlist_sheet.dart';
import '../widgets/artwork_image.dart';
import '../widgets/lyrics_sheet.dart';
import '../widgets/source_badge.dart';
import '../widgets/source_inspector_sheet.dart';
import '../widgets/track_tile.dart';

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  static const String artworkHeroTag = 'musify_now_playing_art';

  /// Opens [NowPlayingScreen] with a smooth Material 3 bottom-up sheet slide
  /// and matching downward dismiss transition.
  static PageRoute<void> route() {
    return PageRouteBuilder<void>(
      opaque: false,
      fullscreenDialog: true,
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (context, animation, secondaryAnimation) =>
          const NowPlayingScreen(),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (MediaQuery.disableAnimationsOf(context)) {
          return child;
        }
        final slideCurve = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final scrimOpacity = Tween<double>(begin: 0.0, end: 0.42).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOut),
        );
        return Stack(
          children: [
            FadeTransition(
              opacity: scrimOpacity,
              child: const ColoredBox(
                color: Colors.black,
                child: SizedBox.expand(),
              ),
            ),
            SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(slideCurve),
              child: child,
            ),
          ],
        );
      },
    );
  }

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  double? _dragSeconds;
  double _dismissDragY = 0.0;
  bool _isDraggingSheet = false;
  String? _checkedLikeTrackId;
  bool _isLiked = false;

  void _syncLikeState(String trackId) {
    if (_checkedLikeTrackId == trackId) return;
    _checkedLikeTrackId = trackId;
    final auth = ref.read(authSessionProvider);
    if (!auth.isSignedIn || trackId.contains(':')) {
      _isLiked = false;
      return;
    }
    ref.read(spotifyApiServiceProvider).checkSavedTrack(trackId).then((saved) {
      if (mounted && _checkedLikeTrackId == trackId) {
        setState(() => _isLiked = saved);
      }
    }).catchError((_) {});
  }

  Future<void> _toggleLike(String trackId) async {
    final auth = ref.read(authSessionProvider);
    if (!auth.isSignedIn || trackId.contains(':')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.signInForLikes),
        ),
      );
      return;
    }

    final next = !_isLiked;
    setState(() => _isLiked = next);
    try {
      await ref
          .read(spotifyApiServiceProvider)
          .setTrackSaved(trackId, saved: next);
      ref.invalidate(libraryDataProvider);
    } catch (e) {
      if (mounted) {
        setState(() => _isLiked = !next);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update Liked Songs: $e')),
        );
      }
    }
  }

  void _showQueueSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return Consumer(
          builder: (context, ref, _) {
            final state = ref.watch(playerProvider);
            return SafeArea(
              child: DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.65,
                minChildSize: 0.4,
                maxChildSize: 0.9,
                builder: (_, scrollCtrl) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child: Text(
                          '${context.l10n.upNext} (${state.queue.length})',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: ListView.builder(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.all(8),
                          itemCount: state.queue.length,
                          itemBuilder: (context, index) {
                            final t = state.queue[index];
                            final isCurrent = index == state.currentIndex;
                            return TrackTile(
                              track: t,
                              isActive: isCurrent,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                ref
                                    .read(playerProvider.notifier)
                                    .playTracks(state.queue, startIndex: index);
                              },
                              trailingWidget: isCurrent
                                  ? null
                                  : IconButton(
                                      tooltip: 'Remove from queue',
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () => ref
                                          .read(playerProvider.notifier)
                                          .removeFromQueue(index),
                                    ),
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  void _showSleepTimerDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(ctx.l10n.sleepTimer),
        children: [
          SimpleDialogOption(
            onPressed: () {
              ref.read(playerProvider.notifier).setSleepTimer(null);
              Navigator.of(ctx).pop();
            },
            child: Text(ctx.l10n.t('Off', 'خاموش')),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref
                  .read(playerProvider.notifier)
                  .setSleepTimer(const Duration(minutes: 15));
              Navigator.of(ctx).pop();
            },
            child: Text(ctx.l10n.t('15 minutes', '۱۵ دقیقه')),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref
                  .read(playerProvider.notifier)
                  .setSleepTimer(const Duration(minutes: 30));
              Navigator.of(ctx).pop();
            },
            child: Text(ctx.l10n.t('30 minutes', '۳۰ دقیقه')),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref
                  .read(playerProvider.notifier)
                  .setSleepTimer(const Duration(minutes: 60));
              Navigator.of(ctx).pop();
            },
            child: Text(ctx.l10n.t('60 minutes', '۶۰ دقیقه')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerProvider);
    final track = state.currentTrack;
    final scheme = Theme.of(context).colorScheme;

    if (track != null) {
      _syncLikeState(track.id);
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.space): () =>
            ref.read(playerProvider.notifier).togglePlayPause(),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => ref
            .read(playerProvider.notifier)
            .seek(state.position + const Duration(seconds: 10)),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => ref
            .read(playerProvider.notifier)
            .seek(state.position - const Duration(seconds: 10)),
      },
      child: Focus(
        autofocus: true,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: (_) {
            setState(() => _isDraggingSheet = true);
          },
          onVerticalDragUpdate: (details) {
            final next = (_dismissDragY + details.delta.dy).clamp(0.0, 420.0);
            setState(() => _dismissDragY = next);
          },
          onVerticalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            if (_dismissDragY > 110 || velocity > 550) {
              Navigator.of(context).maybePop();
            } else {
              setState(() {
                _isDraggingSheet = false;
                _dismissDragY = 0.0;
              });
            }
          },
          onVerticalDragCancel: () {
            setState(() {
              _isDraggingSheet = false;
              _dismissDragY = 0.0;
            });
          },
          child: AnimatedContainer(
            duration: _isDraggingSheet
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(0, _dismissDragY, 0),
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(_dismissDragY > 2 ? 20 : 0),
              ),
              child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Close player',
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            title: Text(
              track?.albumName ?? context.l10n.nowPlaying,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            centerTitle: true,
            actions: [
              IconButton(
                tooltip: context.l10n.sleepTimer,
                onPressed: () => _showSleepTimerDialog(context),
                icon: Icon(
                  state.sleepTimerEndsAt != null
                      ? Icons.bedtime
                      : Icons.bedtime_outlined,
                ),
              ),
              IconButton(
                tooltip: context.l10n.upNext,
                onPressed: () => _showQueueSheet(context),
                icon: const Icon(Icons.queue_music_rounded),
              ),
            ],
          ),
          body: SafeArea(
            child: track == null
                ? Center(child: Text(context.l10n.noTrackSelected))
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 760;
                      final maxSec = state.duration.inSeconds > 0
                          ? state.duration.inSeconds.toDouble()
                          : 1.0;
                      final currentSec = (_dragSeconds ??
                              state.position.inSeconds.toDouble())
                          .clamp(0.0, maxSec);

                      final artworkSize = isWide
                          ? (constraints.maxHeight * 0.56).clamp(240.0, 360.0)
                          : (constraints.maxWidth - 64).clamp(200.0, 340.0);

                      final artworkWidget = Hero(
                        tag: NowPlayingScreen.artworkHeroTag,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: ArtworkImage(
                            key: ValueKey(
                              '${track.id}:${track.artworkUrl ?? state.resolvedStream?.activeCandidate.artworkUrl ?? ''}',
                            ),
                            url: track.artworkUrl ??
                                state.resolvedStream?.activeCandidate.artworkUrl,
                            size: artworkSize,
                            borderRadius: AppTheme.radiusCard,
                            fallbackLabel: track.title,
                          ),
                        ),
                      );

                      final activeCand = state.resolvedStream?.activeCandidate;

                      final controlsWidget = Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      track.artistDisplay,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: context.l10n.t('Share', 'اشتراک‌گذاری'),
                                onPressed: () async {
                                  final link = await MusifyLinkService.instance
                                      .buildTrackShareLink(
                                    track,
                                    spotifyApi:
                                        ref.read(spotifyApiServiceProvider),
                                  );
                                  final openedSheet = await MusifyLinkService
                                      .instance
                                      .shareText(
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
                                },
                                icon: Icon(
                                  Icons.share_rounded,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Add to Spotify playlist',
                                onPressed: () =>
                                    showAddToPlaylistSheet(context, track),
                                icon: Icon(
                                  Icons.playlist_add_rounded,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              IconButton(
                                tooltip: _isLiked
                                    ? 'Remove from Liked Songs'
                                    : 'Save to Liked Songs',
                                onPressed: () => _toggleLike(track.id),
                                icon: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 160),
                                  transitionBuilder: (child, anim) =>
                                      ScaleTransition(
                                    scale: CurvedAnimation(
                                      parent: anim,
                                      curve: Curves.easeOutCubic,
                                    ),
                                    child: FadeTransition(
                                      opacity: anim,
                                      child: child,
                                    ),
                                  ),
                                  child: Icon(
                                    _isLiked
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    key: ValueKey(_isLiked),
                                    color: _isLiked
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (activeCand != null)
                                SourceBadge(
                                  source: activeCand.source,
                                  matchPercent: activeCand.matchScore > 0
                                      ? activeCand.matchPercent
                                      : null,
                                  onTap: () =>
                                      showSourceInspectorSheet(context),
                                ),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    showSourceInspectorSheet(context),
                                icon: const Icon(Icons.tune, size: 16),
                                label: Text(context.l10n.switchSource),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(44, 36),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => showLyricsSheet(context),
                                icon: const Icon(Icons.lyrics_outlined, size: 16),
                                label: Text(context.l10n.lyrics),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(44, 36),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                              ),
                              ValueListenableBuilder<int>(
                                valueListenable:
                                    AudioCacheService.instance.revision,
                                builder: (context, _, _) {
                                  final isDl = AudioCacheService.instance
                                      .isDownloadedSync(track.id);
                                  final isBusy = AudioCacheService.instance
                                      .isDownloading(track.id);
                                  final l10n = context.l10n;
                                  return OutlinedButton.icon(
                                    onPressed: isBusy
                                        ? null
                                        : () async {
                                            if (isDl) {
                                              await AudioCacheService.instance
                                                  .removeDownload(track.id);
                                              if (context.mounted) {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  SnackBar(
                                                    content: Text(
                                                      l10n.t(
                                                        'Removed from downloads',
                                                        'از دانلودها حذف شد',
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              }
                                              return;
                                            }
                                            final ok = await AudioCacheService
                                                .instance
                                                .downloadTrack(
                                              track,
                                              resolver: ref.read(
                                                streamResolverServiceProvider,
                                              ),
                                              activeStreamUrl:
                                                  activeCand?.streamUrl,
                                              activeSource: activeCand?.source,
                                              activeHeaders:
                                                  activeCand?.headers ??
                                                      const {},
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    ok
                                                        ? l10n.t(
                                                            'Saved for permanent offline playback',
                                                            'برای پخش دائمی آفلاین دانلود شد',
                                                          )
                                                        : l10n.t(
                                                            'Could not download this track',
                                                            'دانلود این آهنگ ممکن نشد',
                                                          ),
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                    icon: isBusy
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : Icon(
                                            isDl
                                                ? Icons.download_done_rounded
                                                : Icons.download_rounded,
                                            size: 16,
                                            color: isDl ? scheme.primary : null,
                                          ),
                                    label: Text(
                                      isBusy
                                          ? l10n.t('Downloading...', 'در حال دانلود...')
                                          : isDl
                                              ? l10n.t('Downloaded', 'دانلودشده')
                                              : l10n.t('Download', 'دانلود'),
                                      style: isDl
                                          ? TextStyle(color: scheme.primary)
                                          : null,
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(44, 36),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      side: isDl
                                          ? BorderSide(color: scheme.primary)
                                          : null,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                          if (state.errorMessage != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.errorContainer
                                    .withValues(alpha: 0.4),
                                borderRadius:
                                    BorderRadius.circular(AppTheme.radiusThumb),
                              ),
                              child: Text(
                                state.errorMessage!,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: scheme.onSurface),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Slider(
                            value: currentSec,
                            min: 0.0,
                            max: maxSec,
                            onChanged: state.duration > Duration.zero
                                ? (v) => setState(() => _dragSeconds = v)
                                : null,
                            onChangeEnd: (v) {
                              setState(() => _dragSeconds = null);
                              ref
                                  .read(playerProvider.notifier)
                                  .seek(Duration(seconds: v.round()));
                            },
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  formatDuration(
                                    Duration(seconds: currentSec.round()),
                                  ),
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                                Text(
                                  formatDuration(state.duration),
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              IconButton(
                                tooltip: 'Shuffle',
                                onPressed: () => ref
                                    .read(playerProvider.notifier)
                                    .toggleShuffle(),
                                icon: Icon(
                                  Icons.shuffle_rounded,
                                  color: state.shuffleEnabled
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Previous track',
                                iconSize: 34,
                                onPressed: () => ref
                                    .read(playerProvider.notifier)
                                    .skipPrevious(),
                                icon: const Icon(Icons.skip_previous_rounded),
                              ),
                              FilledButton(
                                onPressed: () => ref
                                    .read(playerProvider.notifier)
                                    .togglePlayPause(),
                                style: FilledButton.styleFrom(
                                  shape: const CircleBorder(),
                                  padding: const EdgeInsets.all(18),
                                ),
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 160),
                                  transitionBuilder: (child, anim) =>
                                      ScaleTransition(
                                    scale: Tween<double>(begin: 0.85, end: 1.0)
                                        .animate(
                                      CurvedAnimation(
                                        parent: anim,
                                        curve: Curves.easeOutCubic,
                                      ),
                                    ),
                                    child: FadeTransition(
                                      opacity: anim,
                                      child: child,
                                    ),
                                  ),
                                  child: state.isResolving || state.isBuffering
                                      ? SizedBox(
                                          key: const ValueKey('loading'),
                                          width: 28,
                                          height: 28,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.8,
                                            color: scheme.onPrimary,
                                          ),
                                        )
                                      : Icon(
                                          state.isPlaying
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          key: ValueKey(state.isPlaying),
                                          size: 32,
                                        ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Next track',
                                iconSize: 34,
                                onPressed: () => ref
                                    .read(playerProvider.notifier)
                                    .skipNext(),
                                icon: const Icon(Icons.skip_next_rounded),
                              ),
                              IconButton(
                                tooltip: 'Repeat mode',
                                onPressed: () => ref
                                    .read(playerProvider.notifier)
                                    .cycleRepeatMode(),
                                icon: Icon(
                                  state.repeatMode == MusifyRepeatMode.one
                                      ? Icons.repeat_one_rounded
                                      : Icons.repeat_rounded,
                                  color: state.repeatMode == MusifyRepeatMode.off
                                      ? scheme.onSurfaceVariant
                                      : scheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      );

                      if (isWide) {
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 980),
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Row(
                                children: [
                                  artworkWidget,
                                  const SizedBox(width: 40),
                                  Expanded(child: controlsWidget),
                                ],
                              ),
                            ),
                          ),
                        );
                      }

                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
                        child: Column(
                          children: [
                            const SizedBox(height: 8),
                            artworkWidget,
                            const SizedBox(height: 28),
                            controlsWidget,
                          ],
                        ),
                      );
                    },
                  ),
            ),
          ),
        ),
      ),
    ),
  ),
);
  }
}
