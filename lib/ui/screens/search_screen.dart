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
import 'artist_detail_screen.dart';
import 'playlist_detail_screen.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _runSearch(String query) {
    final parsedLink = MusifyLinkService.parseLink(query);
    if (parsedLink != null) {
      FocusScope.of(context).unfocus();
      MusifyLinkService.instance.emitLocalLink(parsedLink);
      return;
    }
    _controller.text = query;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: _controller.text.length),
    );
    ref.read(searchControllerProvider.notifier).search(query);
  }

  @override
  Widget build(BuildContext context) {
    final searchState = ref.watch(searchControllerProvider);
    final activePlayback = ref.watch(
      playerProvider.select(
        (s) => (s.currentTrack?.id, s.resolvedStream?.activeCandidate.source),
      ),
    );
    final authState = ref.watch(authSessionProvider);

    final l10n = context.l10n;
    final filterOptions = <(String, AudioSourceType?)>[
      (l10n.allSources, null),
      if (authState.isSignedIn) ('Spotify', AudioSourceType.spotifyConnect),
      ('Radio Javan', AudioSourceType.radioJavan),
      ('YouTube Music', AudioSourceType.youtubeMusic),
      ('JioSaavn', AudioSourceType.jioSaavn),
      ('SoundCloud', AudioSourceType.soundCloud),
      ('Dailymotion', AudioSourceType.dailymotion),
      ('HearThis.at', AudioSourceType.hearThis),
      ('Internet Archive', AudioSourceType.archiveOrg),
      ('Audius', AudioSourceType.audius),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navSearch),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (MediaQuery.sizeOf(context).width < 960)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width >= 760
                          ? 540
                          : double.infinity,
                    ),
                    child: TextField(
                controller: _controller,
                textInputAction: TextInputAction.search,
                onSubmitted: _runSearch,
                decoration: InputDecoration(
                  hintText: l10n.searchHint,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_controller.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _controller.clear();
                            ref
                                .read(searchControllerProvider.notifier)
                                .search('');
                            setState(() {});
                          },
                        ),
                      IconButton(
                        tooltip: 'Run search',
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: () => _runSearch(_controller.text),
                      ),
                    ],
                  ),
                ),
                onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: filterOptions.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final (label, sourceType) = filterOptions[index];
                  final selected = searchState.filter == sourceType;
                  return ChoiceChip(
                    label: Text(label),
                    selected: selected,
                    onSelected: (_) {
                      ref
                          .read(searchControllerProvider.notifier)
                          .setFilter(sourceType);
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _buildBody(
                context,
                searchState,
                activePlayback.$1,
                activePlayback.$2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    SearchResultsState searchState,
    String? activeTrackId,
    AudioSourceType? activeSource,
  ) {
    final l10n = context.l10n;
    if (searchState.isSearching) {
      return MusifyLoadingState(
        message: l10n.t(
          'Searching across Spotify, YouTube Music, Radio Javan, and SoundCloud for "${searchState.query}"...',
          'در حال جستجوی «${searchState.query}» در اسپاتیفای، یوتیوب موزیک، رادیو جوان و ساندکلود...',
        ),
      );
    }

    if (searchState.error != null) {
      final isOfflineError = searchState.error == 'OFFLINE';
      if (isOfflineError) {
        return MusifyEmptyState(
          icon: Icons.wifi_off_rounded,
          title: l10n.t('You are offline', 'شما آفلاین هستید'),
          description: l10n.t(
            'Please check your internet connection and try again. Your downloaded songs are still playable in Library.',
            'لطفاً اتصال اینترنت خود را بررسی کرده و دوباره تلاش کنید. آهنگ‌های دانلودشده شما همچنان در کتابخانه قابل پخش هستند.',
          ),
          actionLabel: l10n.retry,
          onAction: () => _runSearch(searchState.query),
        );
      }
      return MusifyErrorState(
        title: l10n.t('Search failed', 'خطا در جستجو'),
        errorMessage: searchState.error!,
        retryLabel: l10n.retry,
        onRetry: () => _runSearch(searchState.query),
      );
    }

    if (searchState.query.isEmpty) {
      if (searchState.recentSearches.isEmpty) {
        return MusifyEmptyState(
          icon: Icons.manage_search_rounded,
          title: l10n.t('Search any track or artist', 'هر آهنگ یا هنرمندی را جستجو کنید'),
          description: l10n.t(
            'Query Spotify metadata along with YouTube Music, Radio Javan, and SoundCloud stream sources in one search.',
            'جستجوی هم‌زمان در کاتالوگ اسپاتیفای و منابع پخش یوتیوب موزیک، رادیو جوان و ساندکلود.',
          ),
        );
      }

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                context.l10n.recentSearches,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              TextButton(
                onPressed: () =>
                    ref.read(searchControllerProvider.notifier).clearRecent(),
                child: Text(context.l10n.clear),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: searchState.recentSearches.map((q) {
              return ActionChip(
                avatar: const Icon(Icons.history, size: 16),
                label: Text(q),
                onPressed: () => _runSearch(q),
              );
            }).toList(),
          ),
        ],
      );
    }

    final hasAnyResults = searchState.spotifyTracks.isNotEmpty ||
        searchState.fallbackCandidates.isNotEmpty ||
        searchState.spotifyArtists.isNotEmpty ||
        searchState.spotifyAlbums.isNotEmpty ||
        searchState.spotifyPlaylists.isNotEmpty;

    if (!hasAnyResults) {
      return MusifyEmptyState(
        icon: Icons.music_off_outlined,
        title: l10n.t(
          'No results for "${searchState.query}"',
          'نتیجه‌ای برای «${searchState.query}» پیدا نشد',
        ),
        description: l10n.t(
          'Try switching source filters or checking the track and artist spelling.',
          'فیلتر منبع را تغییر دهید یا املای نام آهنگ و هنرمند را بررسی کنید.',
        ),
        actionLabel: l10n.t('Search all sources', 'جستجو در همه منابع'),
        onAction: () =>
            ref.read(searchControllerProvider.notifier).setFilter(null),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 112),
      children: [
        if (searchState.spotifyTracks.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Text(
              l10n.t('Spotify Tracks', 'آهنگ‌های اسپاتیفای'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          ...List.generate(searchState.spotifyTracks.length, (index) {
            final isWide = MediaQuery.sizeOf(context).width >= 760;
            final track = searchState.spotifyTracks[index];
            final isActive = activeTrackId == track.id;
            return TrackTile(
              track: track,
              trackNumber: isWide ? index + 1 : null,
              showAlbumColumn: isWide,
              isActive: isActive,
              activeSource: isActive ? activeSource : null,
              onTap: () => ref
                  .read(playerProvider.notifier)
                  .playTracks(searchState.spotifyTracks, startIndex: index),
              onAddToQueue: () {
                ref.read(playerProvider.notifier).addToQueue(track);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(l10n.addedToQueue(track.title))),
                );
              },
              onInspectSources:
                  isActive ? () => showSourceInspectorSheet(context) : null,
            );
          }),
        ],
        if (searchState.fallbackCandidates.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 18, 8, 6),
            child: Text(
              l10n.directStreams,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          ...List.generate(searchState.fallbackCandidates.length, (index) {
            final cand = searchState.fallbackCandidates[index];
            final track = MusifyTrack.fromCandidate(cand);
            final isActive = activeTrackId == track.id;
            return TrackTile(
              track: track,
              isActive: isActive,
              activeSource: cand.source,
              onTap: () {
                final directList = searchState.fallbackCandidates
                    .map(MusifyTrack.fromCandidate)
                    .toList();
                ref
                    .read(playerProvider.notifier)
                    .playTracks(directList, startIndex: index);
              },
              onAddToQueue: () {
                ref.read(playerProvider.notifier).addToQueue(track);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(l10n.addedToQueue(track.title))),
                );
              },
            );
          }),
        ],
        if (searchState.spotifyArtists.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
            child: Text(
              l10n.filterArtists,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: searchState.spotifyArtists.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final artist = searchState.spotifyArtists[index];
                return SizedBox(
                  width: 104,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ArtistDetailScreen(artist: artist),
                        ),
                      );
                    },
                    child: Column(
                      children: [
                        ArtworkImage(
                          url: artist.imageUrl,
                          size: 94,
                          circular: true,
                          fallbackLabel: artist.name,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          artist.name,
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        if (searchState.spotifyAlbums.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
            child: Text(
              l10n.t('Spotify Albums', 'آلبوم‌های اسپاتیفای'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          SizedBox(
            height: 204,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: searchState.spotifyAlbums.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final album = searchState.spotifyAlbums[index];
                return SizedBox(
                  width: 140,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PlaylistDetailScreen(album: album),
                        ),
                      );
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ArtworkImage(
                          url: album.imageUrl,
                          size: 136,
                          borderRadius: AppTheme.radiusThumb,
                          fallbackLabel: album.name,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          album.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontSize: 13),
                        ),
                        Text(
                          album.artistName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        if (searchState.spotifyPlaylists.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
            child: Text(
              l10n.t('Spotify Playlists', 'فهرست‌های پخش اسپاتیفای'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          ...searchState.spotifyPlaylists.map((pl) {
            return ListTile(
              leading: ArtworkImage(
                url: pl.imageUrl,
                size: 48,
                fallbackLabel: pl.name,
              ),
              title: Text(pl.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(l10n.byOwner(pl.ownerName)),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PlaylistDetailScreen(playlist: pl),
                  ),
                );
              },
            );
          }),
        ],
      ],
    );
  }
}
