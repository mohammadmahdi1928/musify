import '../../models/music_models.dart';
import '../storage/taste_profile_service.dart';
import 'spotify_api_service.dart';
import 'spotify_auth_service.dart';

class SpotifyHomeAggregator {
  SpotifyHomeAggregator({
    required this.api,
    required this.auth,
    this.tasteProfile,
  });

  final SpotifyApiService api;
  final SpotifyAuthService auth;
  final TasteProfileService? tasteProfile;

  Future<HomeFeed> buildHomeFeed({required SpotifyUserProfile user}) async {
    final warnings = <String>[];

    final recentlyFuture = _safe(() => api.getRecentlyPlayed(limit: 20), <MusifyTrack>[]);
    final playlistsFuture =
        _safe(() => api.getUserPlaylists(currentUserId: user.id), <MusifyPlaylist>[]);
    final topArtistsFuture =
        _safe(() => api.getTopArtists(timeRange: 'short_term', limit: 15), <MusifyArtist>[]);
    final topTracksFuture =
        _safe(() => api.getTopTracks(timeRange: 'short_term', limit: 20), <MusifyTrack>[]);
    final newReleasesFuture =
        _safe(() => api.getNewReleases(limit: 14), <MusifyAlbum>[]);
    final featuredFuture =
        _safe(() => api.getFeaturedPlaylists(limit: 12), <MusifyPlaylist>[]);
    final savedAlbumsFuture =
        _safe(() => api.getSavedAlbums(limit: 12), <MusifyAlbum>[]);
    final pathfinderFuture = _fetchPathfinderHome(allowAnonymous: false);
    final localTasteTracksFuture = tasteProfile != null
        ? _safe(() => tasteProfile!.getTopListenedTracks(limit: 15), <MusifyTrack>[])
        : Future.value(<MusifyTrack>[]);
    final localTasteArtistsFuture = tasteProfile != null
        ? _safe(() => tasteProfile!.getTopArtists(limit: 4), <String>[])
        : Future.value(<String>[]);

    final results = await Future.wait([
      recentlyFuture,
      playlistsFuture,
      topArtistsFuture,
      topTracksFuture,
      newReleasesFuture,
      featuredFuture,
      savedAlbumsFuture,
      pathfinderFuture,
      localTasteTracksFuture,
      localTasteArtistsFuture,
    ]);

    final recentTracks = results[0] as List<MusifyTrack>;
    final userPlaylists = results[1] as List<MusifyPlaylist>;
    final topArtists = results[2] as List<MusifyArtist>;
    final topTracks = results[3] as List<MusifyTrack>;
    final newReleases = results[4] as List<MusifyAlbum>;
    final featured = results[5] as List<MusifyPlaylist>;
    final savedAlbums = results[6] as List<MusifyAlbum>;
    final pathfinderSections = results[7] as List<HomeSection>;
    final localTasteTracks = results[8] as List<MusifyTrack>;
    final localTasteArtists = results[9] as List<String>;

    final hasPathfinderData = pathfinderSections.isNotEmpty;
    final sections = <HomeSection>[];

    // 1. Spotlight hero pick
    final pfFirstPlaylist = pathfinderSections
        .expand((s) => s.playlists)
        .where((p) => p.isDailyMix || p.isMadeForYou)
        .firstOrNull;
    final savedMadeForYou = userPlaylists.where((p) => p.isMadeForYou).toList();
    final heroPlaylist = pfFirstPlaylist ?? savedMadeForYou.firstOrNull;

    if (heroPlaylist != null) {
      sections.add(
        HomeSection(
          id: 'spotlight',
          title: 'Jump back in',
          subtitle: 'From your personalized Spotify mixes',
          layout: HomeSectionLayout.spotlight,
          playlists: [heroPlaylist],
        ),
      );
    } else if (recentTracks.isNotEmpty) {
      sections.add(
        HomeSection(
          id: 'spotlight',
          title: 'Jump back in',
          subtitle: 'Last played on your Spotify account',
          layout: HomeSectionLayout.spotlight,
          tracks: [recentTracks.first],
        ),
      );
    }

    // 2. Quick picks 2-column compact grid
    final quickGridPlaylists = <MusifyPlaylist>[
      ...savedMadeForYou,
      ...userPlaylists.where((p) => !p.isMadeForYou),
    ].take(6).toList();

    if (quickGridPlaylists.isNotEmpty) {
      sections.add(
        HomeSection(
          id: 'quick_grid',
          title: 'Quick picks',
          layout: HomeSectionLayout.quickGrid,
          playlists: quickGridPlaylists,
        ),
      );
    }

    // 3. Personalized mixes built from the user's real Musify listening taste
    if (localTasteTracks.isNotEmpty || localTasteArtists.isNotEmpty) {
      final tastePlaylists = await _buildTastePlaylists(
        localTracks: localTasteTracks,
        localArtists: localTasteArtists,
        userId: user.id,
      );
      if (tastePlaylists.isNotEmpty) {
        sections.add(
          HomeSection(
            id: 'taste_recommendations',
            title: 'Suggested playlists from your taste',
            subtitle: 'Updated from tracks you listen to and shared with Spotify',
            layout: HomeSectionLayout.horizontalPlaylists,
            playlists: tastePlaylists,
          ),
        );
      }
    }

    // 4. Real Spotify Pathfinder v2 Home sections (Daily Mixes, Made For You, etc.)
    if (pathfinderSections.isNotEmpty) {
      sections.addAll(pathfinderSections);
    }

    // 4. Daily Mixes & Made For You supplement from saved mixes + top taste synthesis
    if (!hasPathfinderData) {
      final dailyMixes = <MusifyPlaylist>[...savedMadeForYou];
      if (dailyMixes.length < 3) {
        final synthesized = await _synthesizeDailyMixes(
          topArtists: topArtists,
          topTracks: topTracks,
          recentTracks: recentTracks,
        );
        for (final mix in synthesized) {
          if (!dailyMixes.any((p) => p.id == mix.id)) {
            dailyMixes.add(mix);
          }
        }
      }

      if (dailyMixes.isNotEmpty) {
        sections.add(
          HomeSection(
            id: 'made_for_you',
            title: 'Made for ${user.displayName}',
            subtitle: 'Built from your saved Daily Mixes and top Spotify artists',
            layout: HomeSectionLayout.horizontalPlaylists,
            playlists: dailyMixes,
          ),
        );
      }
    }

    // 5. Featured Spotify playlists (when available)
    if (featured.isNotEmpty) {
      sections.add(
        HomeSection(
          id: 'featured',
          title: 'Spotify Featured',
          layout: HomeSectionLayout.horizontalPlaylists,
          playlists: featured,
        ),
      );
    }

    // 6. Recently played tracks
    if (recentTracks.isNotEmpty) {
      sections.add(
        HomeSection(
          id: 'recently_played',
          title: 'Recently played',
          subtitle: 'Stream full tracks directly or via fallback sources',
          layout: HomeSectionLayout.trackList,
          tracks: recentTracks.take(10).toList(),
        ),
      );
    }

    // 7. Top Artists
    if (topArtists.isNotEmpty) {
      sections.add(
        HomeSection(
          id: 'top_artists',
          title: 'Your top artists',
          layout: HomeSectionLayout.artistStrip,
          artists: topArtists,
        ),
      );
    }

    // 8. Top Tracks on Repeat
    if (topTracks.isNotEmpty) {
      sections.add(
        HomeSection(
          id: 'top_tracks',
          title: 'On repeat lately',
          subtitle: 'Your most played Spotify tracks',
          layout: HomeSectionLayout.trackList,
          tracks: topTracks.take(10).toList(),
        ),
      );
    }

    // 9. New Releases / Saved Albums
    final albumsToShow = newReleases.isNotEmpty ? newReleases : savedAlbums;
    if (albumsToShow.isNotEmpty) {
      sections.add(
        HomeSection(
          id: 'albums',
          title: newReleases.isNotEmpty ? 'New releases' : 'Your saved albums',
          layout: HomeSectionLayout.albumShelf,
          albums: albumsToShow,
        ),
      );
    }

    return HomeFeed(
      sections: sections,
      hasPathfinderData: hasPathfinderData,
      fetchedAt: DateTime.now(),
      warnings: warnings,
    );
  }

  Future<List<MusifyPlaylist>> _buildTastePlaylists({
    required List<MusifyTrack> localTracks,
    required List<String> localArtists,
    required String userId,
  }) async {
    final playlists = <MusifyPlaylist>[];
    final seedIds = localTracks
        .map((t) => t.id)
        .where((id) => RegExp(r'^[A-Za-z0-9]{22}$').hasMatch(id))
        .take(3)
        .toList();

    if (seedIds.isNotEmpty) {
      final recs = await _safe(
        () => api.getRecommendations(seedTracks: seedIds, limit: 20),
        <MusifyTrack>[],
      );
      if (recs.isNotEmpty) {
        playlists.add(
          MusifyPlaylist(
            id: 'musify_taste_discover',
            name: 'Recommended Mix',
            description: localArtists.isNotEmpty
                ? 'Inspired by ${localArtists.take(3).join(', ')}'
                : 'Based on your recent listens',
            ownerName: 'For Your Taste',
            ownerId: userId,
            isOwnedByCurrentUser: false,
            isMadeForYou: true,
            isDailyMix: true,
            imageUrl: recs.first.artworkUrl ?? localTracks.firstOrNull?.artworkUrl,
            trackCount: recs.length,
            tracks: recs,
          ),
        );
      }
    }

    for (final artist in localArtists.take(2)) {
      final res = await _safe(
        () => api.search('$artist radio', currentUserId: userId),
        const SpotifySearchResult(),
      );
      if (res.playlists.isNotEmpty) {
        for (final pl in res.playlists.take(2)) {
          if (!playlists.any((p) => p.id == pl.id)) {
            playlists.add(pl);
          }
        }
      } else if (res.tracks.isNotEmpty) {
        playlists.add(
          MusifyPlaylist(
            id: 'musify_artist_mix_${artist.toLowerCase().replaceAll(' ', '_')}',
            name: '$artist Mix',
            description: 'Curated from your recent listening',
            ownerName: 'Musify Taste',
            ownerId: userId,
            isOwnedByCurrentUser: false,
            isMadeForYou: true,
            isDailyMix: true,
            imageUrl: res.tracks.first.artworkUrl,
            trackCount: res.tracks.length,
            tracks: res.tracks,
          ),
        );
      }
    }

    return playlists;
  }

  /// Guest / Anonymous Spotify Home feed (requires no login, no Client ID).
  Future<HomeFeed> buildAnonymousHomeFeed() async {
    final sections = await _fetchPathfinderHome(allowAnonymous: true);
    return HomeFeed(
      sections: sections,
      hasPathfinderData: sections.isNotEmpty,
      fetchedAt: DateTime.now(),
    );
  }

  Future<List<MusifyPlaylist>> _synthesizeDailyMixes({
    required List<MusifyArtist> topArtists,
    required List<MusifyTrack> topTracks,
    required List<MusifyTrack> recentTracks,
  }) async {
    final mixes = <MusifyPlaylist>[];
    if (topArtists.isEmpty && topTracks.isEmpty && recentTracks.isEmpty) {
      return mixes;
    }

    if (topArtists.isNotEmpty || topTracks.isNotEmpty) {
      try {
        final recTracks = await api.getRecommendations(
          seedArtists: topArtists.take(3).map((e) => e.id).toList(),
          seedTracks: topTracks.take(2).map((e) => e.id).toList(),
          limit: 20,
        );
        if (recTracks.isNotEmpty) {
          final artistSummary =
              topArtists.take(3).map((a) => a.name).join(', ');
          mixes.add(
            MusifyPlaylist(
              id: 'synth_discover_mix',
              name: 'Discover Mix',
              description: artistSummary.isEmpty
                  ? 'Personalized recommendations from your Spotify history'
                  : 'Inspired by $artistSummary',
              ownerName: 'Musify for You',
              ownerId: 'musify_mix',
              isOwnedByCurrentUser: false,
              isMadeForYou: true,
              isDailyMix: true,
              imageUrl: recTracks.first.artworkUrl,
              trackCount: recTracks.length,
              tracks: recTracks,
            ),
          );
        }
      } catch (_) {}
    }

    final artistClusters = <List<MusifyArtist>>[];
    for (var i = 0; i < topArtists.length && artistClusters.length < 3; i += 3) {
      artistClusters.add(topArtists.skip(i).take(3).toList());
    }

    for (var idx = 0; idx < artistClusters.length; idx++) {
      final cluster = artistClusters[idx];
      final collected = <MusifyTrack>[];
      final seenIds = <String>{};

      final artistTrackLists = await Future.wait(
        cluster.map(
          (a) => _safe(() => api.getArtistTopTracks(a.id), <MusifyTrack>[]),
        ),
      );
      for (final list in artistTrackLists) {
        for (final t in list.take(6)) {
          if (seenIds.add(t.id)) {
            collected.add(t);
          }
        }
      }

      if (collected.isEmpty && topTracks.isNotEmpty) {
        collected.addAll(topTracks.take(15));
      }

      if (collected.isNotEmpty) {
        final names = cluster.map((a) => a.name).join(', ');
        mixes.add(
          MusifyPlaylist(
            id: 'synth_daily_mix_${idx + 1}',
            name: 'Daily Mix ${idx + 1}',
            description: names,
            ownerName: 'Made for You',
            ownerId: 'musify_mix',
            isOwnedByCurrentUser: false,
            isMadeForYou: true,
            isDailyMix: true,
            imageUrl: cluster.first.imageUrl ?? collected.first.artworkUrl,
            trackCount: collected.length,
            tracks: collected,
          ),
        );
      }
    }

    if (mixes.isEmpty && (topTracks.isNotEmpty || recentTracks.isNotEmpty)) {
      final combined = <MusifyTrack>[...topTracks, ...recentTracks];
      final unique = <MusifyTrack>[];
      final ids = <String>{};
      for (final t in combined) {
        if (ids.add(t.id)) unique.add(t);
      }
      mixes.add(
        MusifyPlaylist(
          id: 'synth_daily_mix_1',
          name: 'Daily Mix 1',
          description: unique
              .take(3)
              .map((t) => t.primaryArtist)
              .where((s) => s.isNotEmpty)
              .join(', '),
          ownerName: 'Made for You',
          ownerId: 'musify_mix',
          isOwnedByCurrentUser: false,
          isMadeForYou: true,
          isDailyMix: true,
          imageUrl: unique.first.artworkUrl,
          trackCount: unique.length,
          tracks: unique,
        ),
      );
    }

    return mixes;
  }

  Future<List<HomeSection>> _fetchPathfinderHome({
    required bool allowAnonymous,
  }) async {
    try {
      final json = await api.webSession.pathfinderQuery(
        'home',
        {
          'includeHomeChapterVideoCards': false,
          'homeEndUserIntegration': 'INTEGRATION_WEB_PLAYER',
          'timeZone': DateTime.now().timeZoneName,
          'sp_t': '',
          'facet': '',
          'sectionItemsLimit': 12,
          'includeEpisodeContentRatingsV2': true,
        },
        allowAnonymous: allowAnonymous,
      );
      if (json == null) return const [];
      return _parsePathfinderHomeResponse(json);
    } catch (_) {
      return const [];
    }
  }

  List<HomeSection> _parsePathfinderHomeResponse(Map<String, dynamic> root) {
    final sections = <HomeSection>[];
    final items = ((root['data'] as Map?)?['home']?['sectionContainer']
            ?['sections']?['items'] as List?) ??
        const [];

    for (final rawSection in items) {
      if (rawSection is! Map<String, dynamic>) continue;
      final sectionData = rawSection['data'] as Map<String, dynamic>?;
      final titleObj = sectionData?['title'] as Map<String, dynamic>?;
      final title = (titleObj?['transformedLabel'] ??
              titleObj?['translatedBaseText'] ??
              titleObj?['text'] ??
              '')
          .toString()
          .trim();
      if (title.isEmpty) continue;

      final subtitleObj = sectionData?['subtitle'] as Map<String, dynamic>?;
      final subtitle = (subtitleObj?['transformedLabel'] ?? '').toString().trim();

      final sectionItems =
          ((rawSection['sectionItems'] as Map?)?['items'] as List?) ?? const [];
      final playlists = <MusifyPlaylist>[];
      final albums = <MusifyAlbum>[];
      final artists = <MusifyArtist>[];
      final tracks = <MusifyTrack>[];

      for (final item in sectionItems) {
        if (item is! Map<String, dynamic>) continue;
        final content =
            (item['content'] as Map?)?['data'] as Map<String, dynamic>?;
        if (content == null) continue;
        final typename = content['__typename']?.toString() ?? '';
        final uri = content['uri']?.toString() ?? '';
        final id = uri.split(':').last;
        if (id.isEmpty) continue;

        if (typename == 'Playlist') {
          final images =
              ((content['images'] as Map?)?['items'] as List?) ?? const [];
          final sources = images.isNotEmpty
              ? ((images.first as Map)['sources'] as List?)
              : null;
          final imageUrl = sources != null && sources.isNotEmpty
              ? (sources.last as Map)['url']?.toString()
              : null;
          final name = (content['name'] ?? 'Playlist').toString();
          final lower = name.toLowerCase();
          playlists.add(
            MusifyPlaylist(
              id: id,
              name: name,
              description: _stripHtml((content['description'] ?? '').toString()),
              ownerName:
                  ((content['ownerV2'] as Map?)?['data']?['name'] ?? 'Spotify')
                      .toString(),
              ownerId: 'spotify',
              isOwnedByCurrentUser: false,
              isMadeForYou: true,
              isDailyMix: lower.contains('daily mix') ||
                  lower.contains('discover weekly') ||
                  lower.contains('daylist') ||
                  lower.contains('release radar'),
              imageUrl: imageUrl,
              uri: uri,
            ),
          );
        } else if (typename == 'Album') {
          final cover =
              ((content['coverArt'] as Map?)?['sources'] as List?) ?? const [];
          final imageUrl = cover.isNotEmpty
              ? (cover.last as Map)['url']?.toString()
              : null;
          final albumArtists =
              ((content['artists'] as Map?)?['items'] as List?) ?? const [];
          final artistName = albumArtists
              .map(
                (a) =>
                    ((a as Map)['profile'] as Map?)?['name']?.toString() ?? '',
              )
              .where((s) => s.isNotEmpty)
              .join(', ');
          albums.add(
            MusifyAlbum(
              id: id,
              name: (content['name'] ?? 'Album').toString(),
              artistName: artistName.isEmpty ? 'Artist' : artistName,
              imageUrl: imageUrl,
              uri: uri,
            ),
          );
        } else if (typename == 'Artist') {
          final avatarSources = ((content['visuals'] as Map?)?['avatarImage']
                  ?['sources'] as List?) ??
              const [];
          final imageUrl = avatarSources.isNotEmpty
              ? (avatarSources.last as Map)['url']?.toString()
              : null;
          final name =
              ((content['profile'] as Map?)?['name'] ?? 'Artist').toString();
          artists.add(
            MusifyArtist(id: id, name: name, imageUrl: imageUrl),
          );
        } else if (typename == 'Track') {
          final album = content['albumOfTrack'] as Map<String, dynamic>?;
          final coverSources =
              ((album?['coverArt'] as Map?)?['sources'] as List?) ?? const [];
          final artUrl = coverSources.isNotEmpty
              ? (coverSources.last as Map)['url']?.toString()
              : null;
          final trackArtists =
              ((content['artists'] as Map?)?['items'] as List?) ?? const [];
          final artistNames = trackArtists
              .map(
                (a) =>
                    ((a as Map)['profile'] as Map?)?['name']?.toString() ?? '',
              )
              .where((s) => s.isNotEmpty)
              .toList();
          final durMs =
              ((content['duration'] as Map?)?['totalMilliseconds'] as num?)
                      ?.toInt() ??
                  0;
          tracks.add(
            MusifyTrack(
              id: id,
              title: (content['name'] ?? 'Track').toString(),
              artists: artistNames,
              duration: Duration(milliseconds: durMs),
              albumName: album?['name']?.toString(),
              artworkUrl: artUrl,
              spotifyUri: uri,
            ),
          );
        }
      }

      final secId = 'pf_${rawSection['uri'] ?? title}';
      if (playlists.isNotEmpty) {
        sections.add(
          HomeSection(
            id: secId,
            title: title,
            subtitle: subtitle.isEmpty ? 'Spotify Home' : subtitle,
            layout: HomeSectionLayout.horizontalPlaylists,
            playlists: playlists,
          ),
        );
      } else if (tracks.isNotEmpty) {
        sections.add(
          HomeSection(
            id: secId,
            title: title,
            subtitle: subtitle.isEmpty ? null : subtitle,
            layout: HomeSectionLayout.trackList,
            tracks: tracks,
          ),
        );
      } else if (artists.isNotEmpty) {
        sections.add(
          HomeSection(
            id: secId,
            title: title,
            layout: HomeSectionLayout.artistStrip,
            artists: artists,
          ),
        );
      } else if (albums.isNotEmpty) {
        sections.add(
          HomeSection(
            id: secId,
            title: title,
            layout: HomeSectionLayout.albumShelf,
            albums: albums,
          ),
        );
      }
    }

    return sections;
  }

  static String _stripHtml(String raw) {
    return raw.replaceAll(RegExp(r'<[^>]*>'), '').trim();
  }

  Future<T> _safe<T>(Future<T> Function() fn, T fallback) async {
    try {
      return await fn();
    } catch (_) {
      return fallback;
    }
  }
}
