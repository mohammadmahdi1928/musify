import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import '../../services/share/musify_link_service.dart';
import '../../services/spotify/spotify_api_service.dart';
import '../widgets/artwork_image.dart';
import '../widgets/source_inspector_sheet.dart';
import '../widgets/state_views.dart';
import '../widgets/track_tile.dart';
import 'playlist_detail_screen.dart';

class ArtistDetailScreen extends ConsumerStatefulWidget {
  const ArtistDetailScreen({
    super.key,
    required this.artist,
  });

  final MusifyArtist artist;

  @override
  ConsumerState<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends ConsumerState<ArtistDetailScreen> {
  late Future<ArtistOverview> _overviewFuture;

  @override
  void initState() {
    super.initState();
    _overviewFuture = _load();
  }

  Future<ArtistOverview> _load() {
    return ref.read(spotifyApiServiceProvider).getArtistOverview(widget.artist);
  }

  void _reload() {
    setState(() {
      _overviewFuture = _load();
    });
  }

  String _formatCount(int n) {
    if (n >= 1000000) {
      return '${(n / 1000000).toStringAsFixed(1)}M';
    }
    if (n >= 1000) {
      return '${(n / 1000).toStringAsFixed(1)}K';
    }
    return '$n';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final activePlayback = ref.watch(
      playerProvider.select(
        (s) => (s.currentTrack?.id, s.resolvedStream?.activeCandidate.source),
      ),
    );
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.artist.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: l10n.t('Share', 'اشتراک‌گذاری'),
            onPressed: () async {
              final link = MusifyLinkService.buildArtistShareLink(widget.artist);
              final openedSheet = await MusifyLinkService.instance.shareText(
                text: '${widget.artist.name}\n$link',
                subject: widget.artist.name,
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
            tooltip: l10n.retry,
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<ArtistOverview>(
        future: _overviewFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return MusifyLoadingState(
              message: l10n.t(
                'Loading ${widget.artist.name}...',
                'در حال بارگذاری صفحه ${widget.artist.name}...',
              ),
            );
          }
          if (snapshot.hasError) {
            return MusifyErrorState(
              title: l10n.t('Could not load artist', 'خطا در بارگذاری صفحه هنرمند'),
              errorMessage: snapshot.error.toString(),
              retryLabel: l10n.retry,
              onRetry: _reload,
            );
          }

          final overview = snapshot.data!;
          final artist = overview.artist;
          final tracks = overview.topTracks;
          final allReleases = [...overview.albums, ...overview.singles];

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                  child: Column(
                    children: [
                      ArtworkImage(
                        url: artist.imageUrl ?? overview.headerImageUrl,
                        size: 148,
                        circular: true,
                        fallbackLabel: artist.name,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        artist.name,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      if (overview.monthlyListeners != null &&
                          overview.monthlyListeners! > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.t(
                            '${_formatCount(overview.monthlyListeners!)} monthly listeners',
                            '${_formatCount(overview.monthlyListeners!)} شنونده ماهانه',
                          ),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                      ] else if (overview.followers != null &&
                          overview.followers! > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.t(
                            '${_formatCount(overview.followers!)} followers',
                            '${_formatCount(overview.followers!)} دنبال‌کننده',
                          ),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                      if (tracks.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: () => ref
                                  .read(playerProvider.notifier)
                                  .playTracks(tracks, startIndex: 0),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(l10n.t('Play', 'پخش')),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                final shuffled = List<MusifyTrack>.from(tracks)
                                  ..shuffle();
                                ref
                                    .read(playerProvider.notifier)
                                    .playTracks(shuffled, startIndex: 0);
                              },
                              icon: const Icon(Icons.shuffle_rounded),
                              label: Text(l10n.t('Shuffle', 'پخش تصادفی')),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (tracks.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                    child: Text(
                      l10n.t('Popular', 'آهنگ‌های محبوب'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  sliver: SliverList.builder(
                    itemCount: tracks.length,
                    itemBuilder: (context, index) {
                      final track = tracks[index];
                      final isActive = activePlayback.$1 == track.id;
                      return TrackTile(
                        track: track,
                        isActive: isActive,
                        activeSource: isActive ? activePlayback.$2 : null,
                        onTap: () => ref
                            .read(playerProvider.notifier)
                            .playTracks(tracks, startIndex: index),
                        onAddToQueue: () {
                          ref.read(playerProvider.notifier).addToQueue(track);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(l10n.addedToQueue(track.title)),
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
              if (allReleases.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                    child: Text(
                      l10n.t('Albums & Singles', 'آلبوم‌ها و تک‌آهنگ‌ها'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 214,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: allReleases.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 14),
                      itemBuilder: (context, index) {
                        final album = allReleases[index];
                        return SizedBox(
                          width: 146,
                          child: InkWell(
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      PlaylistDetailScreen(album: album),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ArtworkImage(
                                    url: album.imageUrl,
                                    size: 138,
                                    borderRadius: AppTheme.radiusCard,
                                    fallbackLabel: album.name,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    album.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontSize: 13),
                                  ),
                                  if (album.releaseDate != null)
                                    Text(
                                      album.releaseDate!,
                                      maxLines: 1,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
              if (tracks.isEmpty && allReleases.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: MusifyEmptyState(
                    icon: Icons.person_outline,
                    title: l10n.t('No tracks found', 'آهنگی برای این هنرمند پیدا نشد'),
                    description: l10n.t(
                      'Try refreshing or searching for this artist directly.',
                      'دوباره تلاش کنید یا نام هنرمند را در بخش جستجو وارد کنید.',
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 112)),
            ],
          );
        },
      ),
    );
  }
}
