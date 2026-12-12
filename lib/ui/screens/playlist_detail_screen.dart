import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../models/music_models.dart';
import '../../models/stream_source.dart';
import '../../providers/app_providers.dart';
import '../../services/share/musify_link_service.dart';
import '../widgets/artwork_image.dart';
import '../widgets/source_inspector_sheet.dart';
import '../widgets/state_views.dart';
import '../widgets/track_tile.dart';

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  const PlaylistDetailScreen({
    super.key,
    this.playlist,
    this.album,
  }) : assert(playlist != null || album != null);

  final MusifyPlaylist? playlist;
  final MusifyAlbum? album;

  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  Future<List<MusifyTrack>>? _tracksFuture;
  List<MusifyTrack>? _instantCachedTracks;

  String get _cacheKey => widget.playlist != null
      ? 'playlist:${widget.playlist!.id}'
      : 'album:${widget.album!.id}';

  @override
  void initState() {
    super.initState();
    final embedded = widget.playlist?.tracks;
    if (embedded != null && embedded.isNotEmpty) {
      _instantCachedTracks = embedded;
    } else {
      _instantCachedTracks =
          ref.read(playlistMemoryCacheProvider).getTracks(_cacheKey);
    }
    if (_instantCachedTracks == null) {
      _tracksFuture = _loadTracks();
    }
  }

  Future<List<MusifyTrack>> _loadTracks() async {
    final cache = ref.read(playlistMemoryCacheProvider);
    final playlist = widget.playlist;
    if (playlist != null) {
      if (playlist.tracks.isNotEmpty) {
        return playlist.tracks;
      }
      final tracks =
          await ref.read(spotifyApiServiceProvider).getPlaylistTracks(playlist.id);
      await cache.putTracks(_cacheKey, tracks);
      return tracks;
    }
    final album = widget.album!;
    final tracks =
        await ref.read(spotifyApiServiceProvider).getAlbumTracks(album);
    await cache.putTracks(_cacheKey, tracks);
    return tracks;
  }

  void _reload() {
    ref.read(playlistMemoryCacheProvider).invalidate(_cacheKey);
    setState(() {
      _instantCachedTracks = null;
      _tracksFuture = _loadTracks();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = widget.playlist?.name ?? widget.album!.name;
    final subtitle = widget.playlist != null
        ? '${widget.playlist!.ownerName} · ${widget.playlist!.description.isEmpty ? l10n.t("Playlist", "فهرست پخش") : widget.playlist!.description}'
        : '${widget.album!.artistName}${widget.album!.releaseDate != null ? " · ${widget.album!.releaseDate}" : ""}';
    final imageUrl = widget.playlist?.imageUrl ?? widget.album?.imageUrl;

    final activePlayback = ref.watch(
      playerProvider.select(
        (s) => (s.currentTrack?.id, s.resolvedStream?.activeCandidate.source),
      ),
    );
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: l10n.t('Share', 'اشتراک‌گذاری'),
            onPressed: () async {
              final link = widget.playlist != null
                  ? MusifyLinkService.buildPlaylistShareLink(widget.playlist!)
                  : MusifyLinkService.buildAlbumShareLink(widget.album!);
              final openedSheet = await MusifyLinkService.instance.shareText(
                text: '$title\n$link',
                subject: title,
              );
              if (!openedSheet && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      l10n.t('Link copied to clipboard', 'لینک در کلیپ‌بورد کپی شد'),
                    ),
                  ),
                );
              }
            },
            icon: const Icon(Icons.share_rounded),
          ),
          IconButton(
            tooltip: l10n.t('Refresh tracks', 'به‌روزرسانی آهنگ‌ها'),
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _instantCachedTracks != null
          ? _buildTracksContent(
              context,
              tracks: _instantCachedTracks!,
              title: title,
              subtitle: subtitle,
              imageUrl: imageUrl,
              activeTrackId: activePlayback.$1,
              activeSource: activePlayback.$2,
              scheme: scheme,
            )
          : FutureBuilder<List<MusifyTrack>>(
              future: _tracksFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return MusifyLoadingState(
                    message: l10n.t(
                      'Loading tracks for "$title"...',
                      'در حال بارگذاری آهنگ‌های «$title»...',
                    ),
                  );
                }
                if (snapshot.hasError) {
                  return MusifyErrorState(
                    title: l10n.t('Could not load tracks', 'خطا در بارگذاری آهنگ‌ها'),
                    errorMessage: snapshot.error.toString(),
                    retryLabel: l10n.retry,
                    onRetry: _reload,
                  );
                }

                return _buildTracksContent(
                  context,
                  tracks: snapshot.data ?? const [],
                  title: title,
                  subtitle: subtitle,
                  imageUrl: imageUrl,
                  activeTrackId: activePlayback.$1,
                  activeSource: activePlayback.$2,
                  scheme: scheme,
                );
              },
            ),
    );
  }

  Widget _buildTracksContent(
    BuildContext context, {
    required List<MusifyTrack> tracks,
    required String title,
    required String subtitle,
    required String? imageUrl,
    required String? activeTrackId,
    required AudioSourceType? activeSource,
    required ColorScheme scheme,
  }) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 520;
                final coverSize = isCompact ? 156.0 : 184.0;

                      final metadataColumn = Column(
                        crossAxisAlignment: isCompact
                            ? CrossAxisAlignment.center
                            : CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            textAlign:
                                isCompact ? TextAlign.center : TextAlign.start,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            subtitle,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign:
                                isCompact ? TextAlign.center : TextAlign.start,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            context.l10n.trackCountLabel(tracks.length),
                            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            alignment: isCompact
                                ? WrapAlignment.center
                                : WrapAlignment.start,
                            children: [
                              FilledButton.icon(
                                onPressed: tracks.isEmpty
                                    ? null
                                    : () => ref
                                        .read(playerProvider.notifier)
                                        .playTracks(tracks, startIndex: 0),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text(context.l10n.t('Play all', 'پخش همه')),
                              ),
                              OutlinedButton.icon(
                                onPressed: tracks.isEmpty
                                    ? null
                                    : () {
                                        final shuffled =
                                            List<MusifyTrack>.from(tracks)
                                              ..shuffle();
                                        ref
                                            .read(playerProvider.notifier)
                                            .playTracks(shuffled, startIndex: 0);
                                      },
                                icon: const Icon(Icons.shuffle_rounded),
                                label: Text(context.l10n.t('Shuffle', 'پخش تصادفی')),
                              ),
                            ],
                          ),
                        ],
                      );

                      if (isCompact) {
                        return Column(
                          children: [
                            ArtworkImage(
                              url: imageUrl,
                              size: coverSize,
                              borderRadius: AppTheme.radiusCard,
                              fallbackLabel: title,
                            ),
                            const SizedBox(height: 16),
                            metadataColumn,
                          ],
                        );
                      }

                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          ArtworkImage(
                            url: imageUrl,
                            size: coverSize,
                            borderRadius: AppTheme.radiusCard,
                            fallbackLabel: title,
                          ),
                          const SizedBox(width: 24),
                          Expanded(child: metadataColumn),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: Divider(height: 1)),
              if (tracks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: MusifyEmptyState(
                    icon: Icons.queue_music,
                    title: context.l10n.t(
                      'This list has no tracks yet',
                      'این فهرست هنوز آهنگی ندارد',
                    ),
                    description: context.l10n.t(
                      'Add tracks from Search or another playlist to start streaming.',
                      'از بخش جستجو یا فهرست‌های دیگر آهنگ اضافه کنید.',
                    ),
                  ),
                )
              else ...[
                if (MediaQuery.sizeOf(context).width >= 760)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 56, 6),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 30,
                            child: Text(
                              '#',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                          const SizedBox(width: 62),
                          Expanded(
                            flex: 5,
                            child: Text(
                              context.l10n.t('TITLE', 'عنوان'),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 3,
                            child: Text(
                              context.l10n.t('ALBUM', 'آلبوم'),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                          const Icon(Icons.schedule_rounded, size: 16),
                        ],
                      ),
                    ),
                  ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                  sliver: SliverList.builder(
                    itemCount: tracks.length,
                    itemBuilder: (context, index) {
                      final isWide = MediaQuery.sizeOf(context).width >= 760;
                      final track = tracks[index];
                      final isActive = activeTrackId == track.id;
                      return TrackTile(
                        track: track,
                        trackNumber: isWide ? index + 1 : null,
                        showAlbumColumn: isWide,
                        isActive: isActive,
                        activeSource: isActive ? activeSource : null,
                        onTap: () => ref
                            .read(playerProvider.notifier)
                            .playTracks(tracks, startIndex: index),
                        onAddToQueue: () {
                          ref.read(playerProvider.notifier).addToQueue(track);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(context.l10n.addedToQueue(track.title)),
                            ),
                          );
                        },
                        onInspectSources: isActive
                            ? () => showSourceInspectorSheet(context)
                            : null,
                      );
                    },
                  ),
                ),
              ],
            ],
          );
  }
}
