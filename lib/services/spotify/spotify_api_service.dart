import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/music_models.dart';
import 'spotify_auth_service.dart';
import 'spotify_web_session_service.dart';

class SpotifyApiException implements Exception {
  SpotifyApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => 'Spotify API ($statusCode): $message';
}

class SpotifySearchResult {
  const SpotifySearchResult({
    this.tracks = const [],
    this.artists = const [],
    this.albums = const [],
    this.playlists = const [],
  });

  final List<MusifyTrack> tracks;
  final List<MusifyArtist> artists;
  final List<MusifyAlbum> albums;
  final List<MusifyPlaylist> playlists;
}

class ArtistOverview {
  const ArtistOverview({
    required this.artist,
    this.headerImageUrl,
    this.monthlyListeners,
    this.followers,
    this.topTracks = const [],
    this.albums = const [],
    this.singles = const [],
  });

  final MusifyArtist artist;
  final String? headerImageUrl;
  final int? monthlyListeners;
  final int? followers;
  final List<MusifyTrack> topTracks;
  final List<MusifyAlbum> albums;
  final List<MusifyAlbum> singles;
}

class SpotifyConnectDevice {
  const SpotifyConnectDevice({
    required this.id,
    required this.name,
    required this.type,
    required this.isActive,
  });

  final String id;
  final String name;
  final String type;
  final bool isActive;
}

class SpotifyApiService {
  SpotifyApiService({
    required this.auth,
    SpotifyWebSessionService? webSession,
    http.Client? httpClient,
  })  : webSession = webSession ?? SpotifyWebSessionService(),
        _http = httpClient ?? http.Client();

  final SpotifyAuthService auth;
  final SpotifyWebSessionService webSession;
  final http.Client _http;

  Future<({String token, String? clientToken, bool isWebSession})?>
      _resolveCredentials({bool forceRefresh = false}) async {
    final oauthToken = await auth.getValidAccessToken(forceRefresh: forceRefresh);
    if (oauthToken != null && oauthToken.isNotEmpty) {
      return (token: oauthToken, clientToken: null, isWebSession: false);
    }

    final webTokens = await webSession.getTokens(
      forceRefresh: forceRefresh,
      allowAnonymous: false,
    );
    if (webTokens != null && !webTokens.isAnonymous) {
      return (
        token: webTokens.accessToken,
        clientToken: webTokens.clientToken,
        isWebSession: true,
      );
    }
    return null;
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool retryOnUnauthorized = true,
  }) async {
    final creds = await _resolveCredentials();
    if (creds == null) {
      throw SpotifyApiException(401, 'Not signed in to Spotify.');
    }

    final uri = Uri.https('api.spotify.com', '/v1$path', query);
    final headers = <String, String>{
      'Authorization': 'Bearer ${creds.token}',
      if (creds.clientToken != null && creds.clientToken!.isNotEmpty)
        'client-token': creds.clientToken!,
      if (creds.isWebSession) ...{
        'app-platform': 'WebPlayer',
        'User-Agent': SpotifyWebSessionService.desktopUserAgent,
      },
      if (body != null) 'Content-Type': 'application/json',
    };

    late final http.Response resp;
    final encodedBody = body == null ? null : jsonEncode(body);

    switch (method) {
      case 'GET':
        resp = await _http
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 12));
        break;
      case 'POST':
        resp = await _http
            .post(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 12));
        break;
      case 'PUT':
        resp = await _http
            .put(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 12));
        break;
      case 'DELETE':
        resp = await _http
            .delete(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 12));
        break;
      default:
        throw ArgumentError('Unsupported HTTP method: $method');
    }

    if (resp.statusCode == 401 && retryOnUnauthorized) {
      final refreshed = await _resolveCredentials(forceRefresh: true);
      if (refreshed != null) {
        return _requestJson(
          method,
          path,
          query: query,
          body: body,
          retryOnUnauthorized: false,
        );
      }
    }

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SpotifyApiException(
        resp.statusCode,
        _parseError(resp.body),
      );
    }

    if (resp.body.trim().isEmpty) return const {};
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  String _parseError(String body) {
    final trimmed = body.trim();
    if (trimmed.startsWith('<')) {
      final cleaned = trimmed
          .replaceAll(RegExp(r'<style[^>]*>.*?</style>', dotAll: true), ' ')
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return cleaned.isEmpty ? 'Spotify rejected this request.' : cleaned;
    }
    try {
      final json = jsonDecode(trimmed) as Map<String, dynamic>;
      final err = json['error'];
      if (err is Map<String, dynamic>) {
        return (err['message'] ?? trimmed).toString();
      }
      return (err ?? trimmed).toString();
    } catch (_) {
      return trimmed;
    }
  }

  Future<SpotifyUserProfile> getCurrentUser() async {
    try {
      final json = await _requestJson('GET', '/me');
      return SpotifyUserProfile.fromJson(json);
    } catch (e) {
      // Fallback to Pathfinder profileAttributes for Free Web Player sessions
      final pf = await webSession.pathfinderQuery(
        'profileAttributes',
        const {},
        allowAnonymous: false,
      );
      final profile = (pf?['data'] as Map?)?['me']?['profile'] as Map?;
      if (profile != null) {
        final uri = profile['uri']?.toString() ?? '';
        final username =
            (profile['username'] ?? uri.split(':').last).toString();
        final avatarSources =
            ((profile['avatar'] as Map?)?['sources'] as List?) ?? const [];
        final avatarUrl = avatarSources.isNotEmpty
            ? (avatarSources.last as Map)['url']?.toString()
            : null;
        return SpotifyUserProfile(
          id: username,
          displayName: (profile['name'] ?? username).toString(),
          imageUrl: avatarUrl,
          product: 'free',
        );
      }
      rethrow;
    }
  }

  Future<List<MusifyTrack>> getRecentlyPlayed({int limit = 20}) async {
    final json = await _requestJson(
      'GET',
      '/me/player/recently-played',
      query: {'limit': '$limit'},
    );
    final items = (json['items'] as List?) ?? const [];
    final seen = <String>{};
    final tracks = <MusifyTrack>[];
    for (final item in items) {
      final trackJson =
          (item as Map<String, dynamic>)['track'] as Map<String, dynamic>?;
      if (trackJson == null) continue;
      final track = MusifyTrack.fromSpotifyJson(trackJson);
      if (track.id.isNotEmpty && seen.add(track.id)) {
        tracks.add(track);
      }
    }
    return tracks;
  }

  Future<List<MusifyTrack>> getTopTracks({
    String timeRange = 'short_term',
    int limit = 20,
  }) async {
    final json = await _requestJson(
      'GET',
      '/me/top/tracks',
      query: {'time_range': timeRange, 'limit': '$limit'},
    );
    final items = (json['items'] as List?) ?? const [];
    return items
        .map((e) => MusifyTrack.fromSpotifyJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<MusifyArtist>> getTopArtists({
    String timeRange = 'short_term',
    int limit = 20,
  }) async {
    final json = await _requestJson(
      'GET',
      '/me/top/artists',
      query: {'time_range': timeRange, 'limit': '$limit'},
    );
    final items = (json['items'] as List?) ?? const [];
    return items
        .map((e) => MusifyArtist.fromSpotifyJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Fetches all playlists created or saved/followed by the user via REST v1
  /// or Pathfinder `libraryV3` (for Free Web Player sessions).
  Future<List<MusifyPlaylist>> getUserPlaylists({
    String? currentUserId,
    int maxItems = 150,
  }) async {
    final results = <MusifyPlaylist>[];
    final seenIds = <String>{};

    // For Web Player (sp_dc) sessions, Pathfinder libraryV3 reflects spclient
    // rootlist mutations (newly created playlists) immediately and avoids
    // burning api.spotify.com/v1 REST rate limits (429).
    final creds = await _resolveCredentials();
    if (creds?.isWebSession == true) {
      final pfPlaylists = await _fetchPathfinderLibraryPlaylists(
        currentUserId: currentUserId,
      );
      for (final pl in pfPlaylists) {
        if (seenIds.add(pl.id)) results.add(pl);
      }
      if (results.isNotEmpty) {
        return results;
      }
    }

    try {
      var offset = 0;
      const pageSize = 50;
      while (results.length < maxItems) {
        final json = await _requestJson(
          'GET',
          '/me/playlists',
          query: {'limit': '$pageSize', 'offset': '$offset'},
        );
        final items = (json['items'] as List?) ?? const [];
        for (final raw in items) {
          if (raw is Map<String, dynamic>) {
            final pl =
                MusifyPlaylist.fromSpotifyJson(raw, currentUserId: currentUserId);
            if (seenIds.add(pl.id)) results.add(pl);
          }
        }
        if (json['next'] == null || items.isEmpty) break;
        offset += items.length;
      }
    } catch (_) {
      // Fallback to Pathfinder libraryV3 below if not already fetched
    }

    if (results.isEmpty) {
      final pfPlaylists = await _fetchPathfinderLibraryPlaylists(
        currentUserId: currentUserId,
      );
      for (final pl in pfPlaylists) {
        if (seenIds.add(pl.id)) results.add(pl);
      }
    }

    return results;
  }

  Future<List<MusifyPlaylist>> _fetchPathfinderLibraryPlaylists({
    String? currentUserId,
  }) async {
    try {
      final pf = await webSession.pathfinderQuery(
        'libraryV3',
        const {
          'filters': ['Playlists'],
          'order': null,
          'textFilter': '',
          'features': ['LIKED_SONGS'],
          'limit': 100,
          'offset': 0,
          'flatten': true,
          'expandedFolders': <String>[],
          'folderUri': null,
          'includeFoldersWhenFlattening': true,
        },
        allowAnonymous: false,
      );
      final items = ((pf?['data'] as Map?)?['me']?['libraryV3']?['items']
              as List?) ??
          const [];
      final playlists = <MusifyPlaylist>[];

      for (final raw in items) {
        if (raw is! Map<String, dynamic>) continue;
        final itemData = (raw['item'] as Map?)?['data'] as Map<String, dynamic>?;
        if (itemData == null || itemData['__typename'] != 'Playlist') continue;
        final uri = itemData['uri']?.toString() ?? '';
        final id = uri.split(':').last;
        if (id.isEmpty) continue;

        final ownerData =
            (itemData['ownerV2'] as Map?)?['data'] as Map<String, dynamic>?;
        final ownerName = (ownerData?['name'] ?? 'Spotify').toString();
        final ownerUri = (ownerData?['uri'] ?? '').toString();
        final ownerId = ownerUri.split(':').last;
        final images =
            ((itemData['images'] as Map?)?['items'] as List?) ?? const [];
        final sources = images.isNotEmpty
            ? ((images.first as Map)['sources'] as List?)
            : null;
        final imageUrl = sources != null && sources.isNotEmpty
            ? (sources.first as Map)['url']?.toString()
            : null;
        final name = (itemData['name'] ?? 'Playlist').toString();
        final lower = name.toLowerCase();
        final trackCount =
            ((itemData['content'] as Map?)?['totalCount'] as num?)?.toInt() ??
                ((itemData['tracks'] as Map?)?['totalCount'] as num?)?.toInt() ??
                0;

        playlists.add(
          MusifyPlaylist(
            id: id,
            name: name,
            description: (itemData['description'] ?? '').toString(),
            ownerName: ownerName,
            ownerId: ownerId,
            isOwnedByCurrentUser:
                currentUserId != null && ownerId == currentUserId,
            isMadeForYou: ownerId == 'spotify' || lower.contains('daily mix'),
            isDailyMix: lower.contains('daily mix') ||
                lower.contains('discover weekly') ||
                lower.contains('daylist'),
            imageUrl: imageUrl,
            trackCount: trackCount,
            uri: uri,
          ),
        );
      }
      return playlists;
    } catch (_) {
      return const [];
    }
  }

  Future<List<MusifyTrack>> getPlaylistTracks(
    String playlistId, {
    int maxItems = 200,
  }) async {
    // 1. Try authenticated Pathfinder fetchPlaylist first (handles both empty
    // newly-created playlists and personalized mixes without hitting REST 429).
    var pfTracks = await _fetchPathfinderPlaylistTracks(
      playlistId,
      allowAnonymous: false,
      maxItems: maxItems,
    );
    if (pfTracks != null) return pfTracks;

    // 2. Try REST v1 /playlists/{id}/tracks (primarily for OAuth PKCE sessions)
    try {
      final tracks = <MusifyTrack>[];
      var offset = 0;
      const pageSize = 100;

      while (tracks.length < maxItems) {
        final json = await _requestJson(
          'GET',
          '/playlists/$playlistId/tracks',
          query: {'limit': '$pageSize', 'offset': '$offset'},
        );
        final items = (json['items'] as List?) ?? const [];
        for (final raw in items) {
          if (raw is! Map<String, dynamic>) continue;
          final trackJson = raw['track'] as Map<String, dynamic>?;
          if (trackJson == null || trackJson['type'] == 'episode') continue;
          tracks.add(MusifyTrack.fromSpotifyJson(trackJson));
        }
        if (json['next'] == null || items.isEmpty) break;
        offset += items.length;
      }
      return tracks;
    } catch (e) {
      // 3. If REST v1 returned 403/404/429, force-refresh web session + hashes
      // and retry Pathfinder fetchPlaylist (authenticated first, then anonymous).
      await webSession.refreshWebPlayerConstants();
      await webSession.getTokens(forceRefresh: true, allowAnonymous: false);
      pfTracks = await _fetchPathfinderPlaylistTracks(
        playlistId,
        allowAnonymous: false,
        maxItems: maxItems,
      );
      if (pfTracks != null) return pfTracks;

      pfTracks = await _fetchPathfinderPlaylistTracks(
        playlistId,
        allowAnonymous: true,
        maxItems: maxItems,
      );
      if (pfTracks != null) return pfTracks;
      rethrow;
    }
  }

  /// Returns `null` if Pathfinder failed/unavailable, or a list (possibly empty
  /// for a newly created 0-track playlist) when Spotify returned `playlistV2`.
  Future<List<MusifyTrack>?> _fetchPathfinderPlaylistTracks(
    String playlistId, {
    required bool allowAnonymous,
    int maxItems = 200,
  }) async {
    try {
      final tracks = <MusifyTrack>[];
      var offset = 0;
      const pageSize = 100;
      var gotValidPlaylist = false;

      while (tracks.length < maxItems) {
        final pf = await webSession.pathfinderQuery(
          'fetchPlaylist',
          {
            'uri': 'spotify:playlist:$playlistId',
            'offset': offset,
            'limit': pageSize,
            'enableWatchFeedEntrypoint': false,
            'includeEpisodeContentRatingsV2': true,
          },
          allowAnonymous: allowAnonymous,
        );
        final playlistV2 = (pf?['data'] as Map?)?['playlistV2'] as Map?;
        final content = playlistV2?['content'] as Map?;
        if (content == null) {
          break;
        }
        gotValidPlaylist = true;
        final items = (content['items'] as List?) ?? const [];
        if (items.isEmpty) break;

        for (final raw in items) {
          if (raw is! Map<String, dynamic>) continue;
          final itemData =
              (raw['itemV2'] as Map?)?['data'] as Map<String, dynamic>?;
          if (itemData == null || itemData['__typename'] != 'Track') continue;
          final parsed = _parsePathfinderTrack(itemData);
          if (parsed != null) tracks.add(parsed);
        }

        final totalCount = (content['totalCount'] as num?)?.toInt() ?? 0;
        offset += items.length;
        if (items.length < pageSize || (totalCount > 0 && offset >= totalCount)) {
          break;
        }
      }
      return gotValidPlaylist ? tracks : null;
    } catch (_) {
      return null;
    }
  }

  MusifyTrack? _parsePathfinderTrack(Map<String, dynamic> data) {
    final uri = data['uri']?.toString() ?? '';
    final id = uri.split(':').last;
    final name = data['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;

    final artists = ((data['artists'] as Map?)?['items'] as List?) ?? const [];
    final artistNames = <String>[
      for (final a in artists)
        if ((((a as Map)['profile'] as Map?)?['name']?.toString() ?? '')
            .isNotEmpty)
          ((a['profile'] as Map)['name']).toString(),
    ];
    if (artistNames.isEmpty) {
      for (final key in const ['firstArtist', 'otherArtists']) {
        final items = ((data[key] as Map?)?['items'] as List?) ?? const [];
        for (final a in items) {
          final n =
              (((a as Map)['profile'] as Map?)?['name']?.toString() ?? '').trim();
          if (n.isNotEmpty && !artistNames.contains(n)) {
            artistNames.add(n);
          }
        }
      }
    }

    final album = data['albumOfTrack'] as Map<String, dynamic>?;
    final coverSources =
        ((album?['coverArt'] as Map?)?['sources'] as List?) ?? const [];
    final artUrl = coverSources.isNotEmpty
        ? (coverSources.last as Map)['url']?.toString()
        : null;

    final durMs =
        ((data['trackDuration'] as Map?)?['totalMilliseconds'] as num?)?.toInt() ??
            ((data['duration'] as Map?)?['totalMilliseconds'] as num?)?.toInt() ??
            0;

    return MusifyTrack(
      id: id,
      title: name,
      artists: artistNames,
      duration: Duration(milliseconds: durMs),
      albumName: album?['name']?.toString(),
      albumId: album?['uri']?.toString().split(':').last,
      artworkUrl: artUrl,
      spotifyUri: uri,
    );
  }

  Future<List<MusifyTrack>> getSavedTracks({int limit = 100, int offset = 0}) async {
    final creds = await _resolveCredentials();
    if (creds?.isWebSession == true) {
      final pfTracks = await _fetchPathfinderLibraryTracks(
        limit: limit,
        offset: offset,
      );
      if (pfTracks != null) return pfTracks;
    }

    try {
      final json = await _requestJson(
        'GET',
        '/me/tracks',
        query: {'limit': '${limit > 50 ? 50 : limit}', 'offset': '$offset'},
      );
      final items = (json['items'] as List?) ?? const [];
      final tracks = <MusifyTrack>[];
      for (final raw in items) {
        if (raw is! Map<String, dynamic>) continue;
        final trackJson = raw['track'] as Map<String, dynamic>?;
        if (trackJson != null) {
          tracks.add(MusifyTrack.fromSpotifyJson(trackJson));
        }
      }
      if (tracks.isNotEmpty) return tracks;
    } catch (_) {}

    return (await _fetchPathfinderLibraryTracks(limit: limit, offset: offset)) ??
        const [];
  }

  Future<List<MusifyTrack>?> _fetchPathfinderLibraryTracks({
    required int limit,
    required int offset,
  }) async {
    try {
      final tracks = <MusifyTrack>[];
      var cursorOffset = offset;
      var gotValidPage = false;
      while (tracks.length < limit) {
        final batchSize = (limit - tracks.length).clamp(1, 50);
        final pf = await webSession.pathfinderQuery(
          'fetchLibraryTracks',
          {'offset': cursorOffset, 'limit': batchSize},
          allowAnonymous: false,
        );
        final page = (pf?['data'] as Map?)?['me']?['library']?['tracks']
            as Map<String, dynamic>?;
        if (page == null) break;
        gotValidPage = true;
        final items = (page['items'] as List?) ?? const [];
        if (items.isEmpty) break;

        for (final raw in items) {
          if (raw is! Map<String, dynamic>) continue;
          final wrapper = raw['track'] as Map<String, dynamic>?;
          if (wrapper == null) continue;
          final rawData = (wrapper['data'] as Map<String, dynamic>?) ?? wrapper;
          final uri =
              (rawData['uri'] ?? wrapper['_uri'] ?? raw['_uri'] ?? '').toString();
          final merged = uri.isNotEmpty &&
                  (rawData['uri'] == null || rawData['uri'].toString().isEmpty)
              ? <String, dynamic>{...rawData, 'uri': uri}
              : rawData;
          final parsed = _parsePathfinderTrack(merged);
          if (parsed != null) tracks.add(parsed);
        }

        cursorOffset += items.length;
        final totalLength = (page['totalLength'] as num?)?.toInt() ?? 0;
        if (items.length < batchSize ||
            (totalLength > 0 && cursorOffset >= totalLength)) {
          break;
        }
      }
      return gotValidPage ? tracks : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<MusifyAlbum>> getSavedAlbums({int limit = 30}) async {
    final json = await _requestJson(
      'GET',
      '/me/albums',
      query: {'limit': '$limit'},
    );
    final items = (json['items'] as List?) ?? const [];
    final albums = <MusifyAlbum>[];
    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final albumJson = raw['album'] as Map<String, dynamic>?;
      if (albumJson != null) {
        albums.add(MusifyAlbum.fromSpotifyJson(albumJson));
      }
    }
    return albums;
  }

  Future<List<MusifyTrack>> getAlbumTracks(MusifyAlbum album) async {
    try {
      final pf = await webSession.pathfinderQuery(
        'getAlbum',
        {
          'uri': 'spotify:album:${album.id}',
          'locale': '',
          'offset': 0,
          'limit': 50,
        },
        allowAnonymous: true,
      );
      final items = ((pf?['data'] as Map?)?['albumUnion']?['tracksV2']
              ?['items'] as List?) ??
          const [];
      if (items.isNotEmpty) {
        final tracks = <MusifyTrack>[];
        for (final raw in items) {
          if (raw is! Map<String, dynamic>) continue;
          final trackMap = raw['track'] as Map<String, dynamic>?;
          if (trackMap == null) continue;
          final parsed = _parsePathfinderTrack({
            ...trackMap,
            'albumOfTrack': {
              'name': album.name,
              'uri': 'spotify:album:${album.id}',
              if (album.imageUrl != null)
                'coverArt': {
                  'sources': [
                    {'url': album.imageUrl},
                  ],
                },
            },
          });
          if (parsed != null) tracks.add(parsed);
        }
        if (tracks.isNotEmpty) return tracks;
      }
    } catch (_) {}

    final json = await _requestJson(
      'GET',
      '/albums/${album.id}/tracks',
      query: {'limit': '50'},
    );
    final items = (json['items'] as List?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(
          (e) => MusifyTrack.fromSpotifyJson(
            e,
            fallbackArtworkUrl: album.imageUrl,
            fallbackAlbumName: album.name,
            fallbackAlbumId: album.id,
          ),
        )
        .toList();
  }

  Future<List<MusifyArtist>> getFollowedArtists({int limit = 30}) async {
    final creds = await _resolveCredentials();
    if (creds?.isWebSession == true) {
      try {
        final pf = await webSession.pathfinderQuery(
          'libraryV3',
          {
            'filters': const ['Artists'],
            'order': null,
            'textFilter': '',
            'features': const ['LIKED_SONGS'],
            'limit': limit,
            'offset': 0,
            'flatten': true,
            'expandedFolders': const <String>[],
            'folderUri': null,
            'includeFoldersWhenFlattening': true,
          },
          allowAnonymous: false,
        );
        final items = ((pf?['data'] as Map?)?['me']?['libraryV3']?['items']
                as List?) ??
            const [];
        final artists = <MusifyArtist>[];
        for (final raw in items) {
          if (raw is! Map) continue;
          final data = (raw['item'] as Map?)?['data'] as Map<String, dynamic>?;
          if (data == null || data['__typename'] != 'Artist') continue;
          final uri = data['uri']?.toString() ?? '';
          final id = uri.split(':').last;
          final name =
              ((data['profile'] as Map?)?['name'] ?? '').toString().trim();
          if (id.isEmpty || name.isEmpty) continue;
          final sources = (((data['visuals'] as Map?)?['avatarImage']
                  as Map?)?['sources'] as List?) ??
              const [];
          final img = sources.isNotEmpty
              ? (sources.first as Map)['url']?.toString()
              : null;
          artists.add(MusifyArtist(id: id, name: name, imageUrl: img));
        }
        if (artists.isNotEmpty) return artists;
      } catch (_) {}
    }

    final json = await _requestJson(
      'GET',
      '/me/following',
      query: {'type': 'artist', 'limit': '$limit'},
    );
    final artistsObj = json['artists'] as Map<String, dynamic>?;
    final items = (artistsObj?['items'] as List?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(MusifyArtist.fromSpotifyJson)
        .toList();
  }

  /// Fetches full artist overview (top tracks, albums, singles, stats) via
  /// Pathfinder `queryArtistOverview` without hitting REST v1 rate limits.
  Future<ArtistOverview> getArtistOverview(MusifyArtist seed) async {
    try {
      final pf = await webSession.pathfinderQuery(
        'queryArtistOverview',
        {
          'uri': 'spotify:artist:${seed.id}',
          'locale': '',
          'preReleaseV2': false,
          'includeMusicVideoPreviews': false,
        },
        allowAnonymous: true,
      );
      final union = (pf?['data'] as Map?)?['artistUnion'] as Map?;
      if (union != null && union['__typename'] != 'NotFound') {
        final profile = union['profile'] as Map?;
        final stats = union['stats'] as Map?;
        final visuals = union['visuals'] as Map?;
        final discography = union['discography'] as Map?;

        final name =
            (profile?['name']?.toString().trim().isNotEmpty == true)
                ? profile!['name'].toString().trim()
                : seed.name;

        final avatarSources =
            ((visuals?['avatarImage'] as Map?)?['sources'] as List?) ??
                const [];
        final avatarUrl = avatarSources.isNotEmpty
            ? (avatarSources.first as Map)['url']?.toString()
            : seed.imageUrl;

        final headerSources =
            ((visuals?['headerImage'] as Map?)?['sources'] as List?) ??
                const [];
        final headerUrl = headerSources.isNotEmpty
            ? (headerSources.first as Map)['url']?.toString()
            : null;

        final topTracks = <MusifyTrack>[];
        final rawTop =
            ((discography?['topTracks'] as Map?)?['items'] as List?) ??
                const [];
        for (final entry in rawTop) {
          if (entry is! Map) continue;
          final trackMap = entry['track'] as Map<String, dynamic>?;
          if (trackMap == null) continue;
          final parsed = _parsePathfinderTrack(trackMap);
          if (parsed != null) topTracks.add(parsed);
        }

        List<MusifyAlbum> parseReleaseGroups(dynamic section) {
          final result = <MusifyAlbum>[];
          final seen = <String>{};
          final groups = ((section as Map?)?['items'] as List?) ?? const [];
          for (final g in groups) {
            if (g is! Map) continue;
            final releases = ((g['releases'] as Map?)?['items'] as List?) ??
                [if (g['uri'] != null) g];
            for (final rel in releases) {
              if (rel is! Map) continue;
              final uri = (rel['uri'] ?? '').toString();
              final id = (rel['id'] ?? uri.split(':').last).toString();
              final title = (rel['name'] ?? '').toString().trim();
              if (id.isEmpty || title.isEmpty || !seen.add(id)) continue;
              final coverSources =
                  ((rel['coverArt'] as Map?)?['sources'] as List?) ?? const [];
              final coverUrl = coverSources.isNotEmpty
                  ? (coverSources.first as Map)['url']?.toString()
                  : null;
              final year = ((rel['date'] as Map?)?['year'])?.toString();
              final total =
                  ((rel['tracks'] as Map?)?['totalCount'] as num?)?.toInt() ??
                      0;
              result.add(
                MusifyAlbum(
                  id: id,
                  name: title,
                  artistName: name,
                  imageUrl: coverUrl,
                  releaseDate: year,
                  totalTracks: total,
                ),
              );
            }
          }
          return result;
        }

        final albums = parseReleaseGroups(discography?['albums']);
        final singles = parseReleaseGroups(discography?['singles']);
        final popularReleases =
            parseReleaseGroups(discography?['popularReleasesAlbums']);
        final mergedAlbums = albums.isNotEmpty ? albums : popularReleases;

        return ArtistOverview(
          artist: MusifyArtist(
            id: seed.id,
            name: name,
            imageUrl: avatarUrl,
            genres: seed.genres,
          ),
          headerImageUrl: headerUrl,
          monthlyListeners: (stats?['monthlyListeners'] as num?)?.toInt(),
          followers: (stats?['followers'] as num?)?.toInt(),
          topTracks: topTracks,
          albums: mergedAlbums,
          singles: singles,
        );
      }
    } catch (e) {
      debugPrint('[MusifyArtist] queryArtistOverview error: $e');
    }

    // Fallback: try top tracks via REST or Pathfinder search by artist name
    try {
      final top = await getArtistTopTracks(seed.id);
      if (top.isNotEmpty) {
        return ArtistOverview(artist: seed, topTracks: top);
      }
    } catch (_) {}

    final searchRes = await search(seed.name, limit: 15);
    return ArtistOverview(
      artist: seed,
      topTracks: searchRes.tracks,
      albums: searchRes.albums,
    );
  }

  Future<List<MusifyTrack>> getArtistTopTracks(
    String artistId, {
    String market = 'from_token',
  }) async {
    final json = await _requestJson(
      'GET',
      '/artists/$artistId/top-tracks',
      query: {'market': market},
    );
    final items = (json['tracks'] as List?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(MusifyTrack.fromSpotifyJson)
        .toList();
  }

  Future<List<MusifyAlbum>> getNewReleases({int limit = 20}) async {
    final json = await _requestJson(
      'GET',
      '/browse/new-releases',
      query: {'limit': '$limit'},
    );
    final albumsObj = json['albums'] as Map<String, dynamic>?;
    final items = (albumsObj?['items'] as List?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(MusifyAlbum.fromSpotifyJson)
        .toList();
  }

  Future<List<MusifyPlaylist>> getFeaturedPlaylists({int limit = 20}) async {
    final json = await _requestJson(
      'GET',
      '/browse/featured-playlists',
      query: {'limit': '$limit'},
    );
    final playlistsObj = json['playlists'] as Map<String, dynamic>?;
    final items = (playlistsObj?['items'] as List?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map((e) => MusifyPlaylist.fromSpotifyJson(e))
        .toList();
  }

  Future<List<MusifyTrack>> getRecommendations({
    List<String> seedArtists = const [],
    List<String> seedTracks = const [],
    int limit = 20,
  }) async {
    if (seedArtists.isEmpty && seedTracks.isEmpty) return const [];
    final query = <String, String>{'limit': '$limit'};
    if (seedArtists.isNotEmpty) {
      query['seed_artists'] = seedArtists.take(3).join(',');
    }
    if (seedTracks.isNotEmpty) {
      query['seed_tracks'] = seedTracks.take(2).join(',');
    }
    final json = await _requestJson('GET', '/recommendations', query: query);
    final items = (json['tracks'] as List?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(MusifyTrack.fromSpotifyJson)
        .toList();
  }

  Future<SpotifySearchResult> search(
    String query, {
    int limit = 15,
    String? currentUserId,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const SpotifySearchResult();

    final creds = await _resolveCredentials();
    if (creds?.isWebSession == true) {
      final pfResult = await _searchViaPathfinder(
        trimmed,
        limit: limit,
        currentUserId: currentUserId,
      );
      if (pfResult != null &&
          (pfResult.tracks.isNotEmpty ||
              pfResult.artists.isNotEmpty ||
              pfResult.albums.isNotEmpty ||
              pfResult.playlists.isNotEmpty)) {
        return pfResult;
      }
    }

    try {
      final json = await _requestJson(
        'GET',
        '/search',
        query: {
          'q': trimmed,
          'type': 'track,artist,album,playlist',
          'limit': '$limit',
        },
      );

      final trackItems =
          ((json['tracks'] as Map?)?['items'] as List?) ?? const [];
      final artistItems =
          ((json['artists'] as Map?)?['items'] as List?) ?? const [];
      final albumItems =
          ((json['albums'] as Map?)?['items'] as List?) ?? const [];
      final playlistItems =
          ((json['playlists'] as Map?)?['items'] as List?) ?? const [];

      return SpotifySearchResult(
        tracks: trackItems
            .whereType<Map<String, dynamic>>()
            .map(MusifyTrack.fromSpotifyJson)
            .toList(),
        artists: artistItems
            .whereType<Map<String, dynamic>>()
            .map(MusifyArtist.fromSpotifyJson)
            .toList(),
        albums: albumItems
            .whereType<Map<String, dynamic>>()
            .map(MusifyAlbum.fromSpotifyJson)
            .toList(),
        playlists: playlistItems
            .whereType<Map<String, dynamic>>()
            .map(
              (e) => MusifyPlaylist.fromSpotifyJson(
                e,
                currentUserId: currentUserId,
              ),
            )
            .toList(),
      );
    } catch (_) {
      final pfFallback = await _searchViaPathfinder(
        trimmed,
        limit: limit,
        currentUserId: currentUserId,
        allowAnonymous: true,
      );
      if (pfFallback != null) return pfFallback;
      rethrow;
    }
  }

  Future<SpotifySearchResult?> _searchViaPathfinder(
    String query, {
    int limit = 15,
    String? currentUserId,
    bool allowAnonymous = false,
  }) async {
    try {
      final variables = <String, dynamic>{
        'searchTerm': query,
        'offset': 0,
        'limit': limit,
        'numberOfTopResults': 5,
        'includeAudiobooks': false,
        'includeArtistHasConcertsField': false,
        'includePreReleases': false,
        'includeAlbumPreReleases': false,
        'includeAuthors': false,
        'includeEpisodeContentRatingsV2': false,
        'isPrefix': null,
        'sectionFilters': const ['GENERIC'],
      };

      var pf = await webSession.pathfinderQuery(
        'searchDesktop',
        variables,
        allowAnonymous: allowAnonymous,
      );
      var root = (pf?['data'] as Map?)?['searchV2'] as Map? ??
          (pf?['data'] as Map?)?['search'] as Map?;

      if (root == null) {
        pf = await webSession.pathfinderQuery(
          'searchTracks',
          {
            'searchTerm': query,
            'offset': 0,
            'limit': limit,
            'numberOfTopResults': 5,
            'includeAudiobooks': false,
            'includeArtistHasConcertsField': false,
            'includePreReleases': false,
            'includeAlbumPreReleases': false,
            'includeAuthors': false,
            'includeEpisodeContentRatingsV2': false,
          },
          allowAnonymous: allowAnonymous,
        );
        root = (pf?['data'] as Map?)?['searchV2'] as Map? ??
            (pf?['data'] as Map?)?['search'] as Map?;
      }
      if (root == null) return null;

      final tracks = <MusifyTrack>[];
      final trackSection =
          (root['tracksV2'] as Map?) ?? (root['tracks'] as Map?);
      final rawTracks = (trackSection?['items'] as List?) ?? const [];
      for (final raw in rawTracks) {
        if (raw is! Map) continue;
        final item = raw['item'] as Map? ?? raw;
        final data = item['data'] as Map<String, dynamic>? ??
            (item is Map<String, dynamic> ? item : null);
        if (data == null) continue;
        final parsed = _parsePathfinderTrack(data);
        if (parsed != null) tracks.add(parsed);
      }

      final artists = <MusifyArtist>[];
      final artistSection =
          (root['artists'] as Map?) ?? (root['artistsV2'] as Map?);
      final rawArtists = (artistSection?['items'] as List?) ?? const [];
      for (final raw in rawArtists) {
        if (raw is! Map) continue;
        final data = raw['data'] as Map<String, dynamic>?;
        if (data == null) continue;
        final uri = data['uri']?.toString() ?? '';
        final id = uri.split(':').last;
        final name =
            ((data['profile'] as Map?)?['name'] ?? '').toString().trim();
        if (id.isEmpty || name.isEmpty) continue;
        final sources =
            (((data['visuals'] as Map?)?['avatarImage'] as Map?)?['sources']
                    as List?) ??
                const [];
        final img = sources.isNotEmpty
            ? (sources.first as Map)['url']?.toString()
            : null;
        artists.add(MusifyArtist(id: id, name: name, imageUrl: img));
      }

      final albums = <MusifyAlbum>[];
      final albumSection =
          (root['albumsV2'] as Map?) ?? (root['albums'] as Map?);
      final rawAlbums = (albumSection?['items'] as List?) ?? const [];
      for (final raw in rawAlbums) {
        if (raw is! Map) continue;
        final data = raw['data'] as Map<String, dynamic>?;
        if (data == null) continue;
        final uri = data['uri']?.toString() ?? '';
        final id = uri.split(':').last;
        final name = (data['name'] ?? '').toString().trim();
        if (id.isEmpty || name.isEmpty) continue;
        final albumArtists =
            ((data['artists'] as Map?)?['items'] as List?) ?? const [];
        final artistName = albumArtists.isNotEmpty
            ? (((albumArtists.first as Map)['profile'] as Map?)?['name'] ??
                    'Unknown Artist')
                .toString()
            : 'Unknown Artist';
        final sources =
            ((data['coverArt'] as Map?)?['sources'] as List?) ?? const [];
        final img = sources.isNotEmpty
            ? (sources.first as Map)['url']?.toString()
            : null;
        final year = ((data['date'] as Map?)?['year'])?.toString();
        albums.add(
          MusifyAlbum(
            id: id,
            name: name,
            artistName: artistName,
            imageUrl: img,
            releaseDate: year,
          ),
        );
      }

      final playlists = <MusifyPlaylist>[];
      final plSection =
          (root['playlists'] as Map?) ?? (root['playlistsV2'] as Map?);
      final rawPls = (plSection?['items'] as List?) ?? const [];
      for (final raw in rawPls) {
        if (raw is! Map) continue;
        final data = raw['data'] as Map<String, dynamic>?;
        if (data == null) continue;
        final uri = data['uri']?.toString() ?? '';
        final id = uri.split(':').last;
        final name = (data['name'] ?? '').toString().trim();
        if (id.isEmpty || name.isEmpty) continue;
        final ownerData =
            (data['ownerV2'] as Map?)?['data'] as Map<String, dynamic>?;
        final ownerName = (ownerData?['name'] ?? 'Spotify').toString();
        final ownerUri = (ownerData?['uri'] ?? '').toString();
        final ownerId = ownerUri.split(':').last;
        final images =
            ((data['images'] as Map?)?['items'] as List?) ?? const [];
        final sources = images.isNotEmpty
            ? ((images.first as Map)['sources'] as List?)
            : null;
        final img = sources != null && sources.isNotEmpty
            ? (sources.first as Map)['url']?.toString()
            : null;
        playlists.add(
          MusifyPlaylist(
            id: id,
            name: name,
            description: (data['description'] ?? '').toString(),
            ownerName: ownerName,
            ownerId: ownerId,
            isOwnedByCurrentUser:
                currentUserId != null && ownerId == currentUserId,
            imageUrl: img,
            uri: uri,
          ),
        );
      }

      return SpotifySearchResult(
        tracks: tracks,
        artists: artists,
        albums: albums,
        playlists: playlists,
      );
    } catch (e) {
      debugPrint('[MusifySpotify] _searchViaPathfinder error: $e');
      return null;
    }
  }

  Future<bool> checkSavedTrack(String trackId) async {
    final creds = await _resolveCredentials();
    if (creds == null) return false;

    if (creds.isWebSession) {
      try {
        final pf = await webSession.pathfinderQuery(
          'areEntitiesInLibrary',
          {
            'uris': ['spotify:track:$trackId'],
          },
          allowAnonymous: false,
        );
        final lookups = ((pf?['data'] as Map?)?['lookup'] as List?) ?? const [];
        if (lookups.isNotEmpty && lookups.first is Map) {
          final saved = ((lookups.first as Map)['data'] as Map?)?['saved'];
          if (saved is bool) return saved;
        }
      } catch (_) {}
    }

    final uri = Uri.https(
      'api.spotify.com',
      '/v1/me/tracks/contains',
      {'ids': trackId},
    );
    final resp = await _http.get(
      uri,
      headers: {
        'Authorization': 'Bearer ${creds.token}',
        if (creds.clientToken != null && creds.clientToken!.isNotEmpty)
          'client-token': creds.clientToken!,
      },
    ).timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return false;
    final list = jsonDecode(resp.body) as List;
    return list.isNotEmpty && list.first == true;
  }

  Future<void> setTrackSaved(String trackId, {required bool saved}) async {
    final creds = await _resolveCredentials();
    if (creds == null) {
      throw SpotifyApiException(401, 'Not signed in to Spotify.');
    }

    // For Free Web Player sessions, use Pathfinder library mutations so we don't hit
    // REST /v1/me/tracks 429 rate limits.
    if (creds.isWebSession) {
      final op = saved ? 'addToLibrary' : 'removeFromLibrary';
      final vars = <String, dynamic>{
        'libraryItemUris': ['spotify:track:$trackId'],
        if (saved) 'interactionId': null,
      };
      final pf = await webSession.pathfinderQuery(
        op,
        vars,
        allowAnonymous: false,
      );
      if (pf != null) {
        final errors = pf['errors'] as List?;
        if (errors == null || errors.isEmpty) {
          return;
        }
        final msg = (errors.first as Map?)?['message']?.toString() ??
            'Spotify refused updating Liked Songs.';
        throw SpotifyApiException(400, msg);
      }
    }

    await _requestJson(
      saved ? 'PUT' : 'DELETE',
      '/me/tracks',
      query: {'ids': trackId},
    );
  }

  Future<MusifyPlaylist> createPlaylist({
    required String userId,
    required String name,
    String description = '',
    bool isPublic = false,
  }) async {
    final cleanName = name.trim();
    final cleanDesc = description.trim();
    final creds = await _resolveCredentials();

    if (creds == null) {
      throw SpotifyApiException(401, 'Not signed in to Spotify.');
    }

    // 1. For Web Player (sp_dc) sessions, create via Spotify's internal spclient
    // playlist/v2 endpoint (same endpoint open.spotify.com uses, avoids REST 403/429).
    String? spclientError;
    int? spclientStatus;
    if (creds.isWebSession) {
      final res = await _createPlaylistViaSpclient(
        userId: userId,
        name: cleanName,
        description: cleanDesc,
        token: creds.token,
        clientToken: creds.clientToken,
      );
      if (res.playlist != null) {
        return res.playlist!;
      }
      spclientError = res.error;
      spclientStatus = res.statusCode;
    }

    // 2. Fallback to official REST endpoints (/me/playlists, then /users/{id}/playlists).
    try {
      final json = await _requestJson(
        'POST',
        '/me/playlists',
        body: {
          'name': cleanName,
          'description': cleanDesc,
          'public': isPublic,
        },
      );
      return MusifyPlaylist.fromSpotifyJson(json, currentUserId: userId);
    } catch (_) {
      try {
        final json = await _requestJson(
          'POST',
          '/users/$userId/playlists',
          body: {
            'name': cleanName,
            'description': cleanDesc,
            'public': isPublic,
          },
        );
        return MusifyPlaylist.fromSpotifyJson(json, currentUserId: userId);
      } catch (_) {
        // Never mask the real spclient error with REST 429 on Web Player sessions.
        if (creds.isWebSession && spclientError != null) {
          throw SpotifyApiException(
            spclientStatus ?? 500,
            spclientError,
          );
        }
        rethrow;
      }
    }
  }

  String? _cachedSpclientHost;

  Future<String?> _resolveRegionalSpclientHost() async {
    if (_cachedSpclientHost != null) return _cachedSpclientHost;
    try {
      final resp = await _http
          .get(Uri.https('apresolve.spotify.com', '/', {'type': 'spclient'}))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final list = (data is Map ? data['spclient'] : null) as List?;
        if (list != null && list.isNotEmpty) {
          final raw = list.first.toString().split(':').first.trim();
          if (raw.isNotEmpty) {
            _cachedSpclientHost = raw;
            return raw;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Map<String, String> _spclientHeaders({
    required String token,
    String? clientToken,
  }) {
    return <String, String>{
      'Authorization': 'Bearer $token',
      if (clientToken != null && clientToken.isNotEmpty)
        'client-token': clientToken,
      'spotify-app-version': SpotifyWebSessionService.webClientVersion,
      'app-platform': 'WebPlayer',
      'Accept': 'application/json',
      'Accept-Language': 'en',
      'Content-Type': 'application/json;charset=UTF-8',
      'User-Agent': SpotifyWebSessionService.desktopUserAgent,
      'Origin': 'https://open.spotify.com',
      'Referer': 'https://open.spotify.com/',
    };
  }

  Future<({MusifyPlaylist? playlist, String? error, int? statusCode})>
      _createPlaylistViaSpclient({
    required String userId,
    required String name,
    required String description,
    required String token,
    String? clientToken,
    bool retryOnUnauthorized = true,
  }) async {
    try {
      final headers = _spclientHeaders(token: token, clientToken: clientToken);
      final values = <String, dynamic>{
        'name': name,
        if (description.isNotEmpty) 'description': description,
      };
      final createBody = jsonEncode({
        'ops': [
          {
            'kind': 'UPDATE_LIST_ATTRIBUTES',
            'updateListAttributes': {
              'newAttributes': {
                'values': values,
              },
            },
          },
        ],
      });

      var activeHost = 'spclient.wg.spotify.com';
      var createResp = await _http
          .post(
            Uri.https(activeHost, '/playlist/v2/playlist'),
            headers: headers,
            body: createBody,
          )
          .timeout(const Duration(seconds: 10));

      if (createResp.statusCode == 401 && retryOnUnauthorized) {
        final refreshed = await _resolveCredentials(forceRefresh: true);
        if (refreshed != null && refreshed.isWebSession) {
          return await _createPlaylistViaSpclient(
            userId: userId,
            name: name,
            description: description,
            token: refreshed.token,
            clientToken: refreshed.clientToken,
            retryOnUnauthorized: false,
          );
        }
      }

      if (createResp.statusCode < 200 || createResp.statusCode >= 300) {
        final regional = await _resolveRegionalSpclientHost();
        if (regional != null && regional != activeHost) {
          activeHost = regional;
          createResp = await _http
              .post(
                Uri.https(activeHost, '/playlist/v2/playlist'),
                headers: headers,
                body: createBody,
              )
              .timeout(const Duration(seconds: 10));
        }
      }

      final createSnippet = createResp.body.length > 180
          ? createResp.body.substring(0, 180)
          : createResp.body;
      debugPrint(
        '[MusifyPlaylist] spclient($activeHost) create status=${createResp.statusCode} body=$createSnippet',
      );
      if (createResp.statusCode < 200 || createResp.statusCode >= 300) {
        return (
          playlist: null,
          error: 'spclient create (${createResp.statusCode}): $createSnippet',
          statusCode: createResp.statusCode,
        );
      }

      final data = jsonDecode(createResp.body);
      if (data is! Map<String, dynamic>) {
        return (
          playlist: null,
          error: 'spclient create returned non-JSON body',
          statusCode: 500,
        );
      }
      final uri = (data['uri'] ?? '').toString().trim();
      if (!uri.startsWith('spotify:playlist:')) {
        return (
          playlist: null,
          error: 'spclient create returned no playlist URI',
          statusCode: 500,
        );
      }
      final playlistId = uri.split(':').last;
      if (playlistId.isEmpty) {
        return (
          playlist: null,
          error: 'spclient create returned empty playlist ID',
          statusCode: 500,
        );
      }

      // Resolve immutable username for rootlist path (profileAttributes is authoritative).
      var username = userId.trim();
      try {
        final pf = await webSession.pathfinderQuery(
          'profileAttributes',
          const {},
          allowAnonymous: false,
        );
        final pfUsername =
            ((pf?['data'] as Map?)?['me']?['profile']?['username'] ?? '')
                .toString()
                .trim();
        if (pfUsername.isNotEmpty) {
          username = pfUsername;
        }
      } catch (_) {}

      // Attach newly created playlist to user's Spotify rootlist.
      // Spotify's protobuf-JSON requires `info` INSIDE `deltas[0]`.
      final nowMs = DateTime.now().millisecondsSinceEpoch.toString();
      final rootlistBody = jsonEncode({
        'deltas': [
          {
            'ops': [
              {
                'kind': 'ADD',
                'add': {
                  'items': [
                    {
                      'uri': uri,
                      'attributes': {
                        'timestamp': nowMs,
                      },
                    },
                  ],
                  'addFirst': true,
                },
              },
            ],
            'info': {
              'source': {'client': 'WEBPLAYER'},
            },
          },
        ],
      });

      final rootlistResp = await _http
          .post(
            Uri.https(
              activeHost,
              '/playlist/v2/user/${Uri.encodeComponent(username)}/rootlist/changes',
            ),
            headers: headers,
            body: rootlistBody,
          )
          .timeout(const Duration(seconds: 10));

      final rootSnippet = rootlistResp.body.length > 180
          ? rootlistResp.body.substring(0, 180)
          : rootlistResp.body;
      debugPrint(
        '[MusifyPlaylist] rootlist/changes($activeHost) user=$username status=${rootlistResp.statusCode} body=$rootSnippet',
      );

      var attached = false;
      if (rootlistResp.statusCode >= 200 && rootlistResp.statusCode < 300) {
        try {
          final parsed = jsonDecode(rootlistResp.body);
          if (parsed is Map && (parsed['revision'] ?? '').toString().isNotEmpty) {
            attached = true;
          }
        } catch (_) {}
      }

      if (!attached) {
        // Fallback: try Pathfinder addToLibrary before giving up on spclient
        try {
          final pfAdd = await webSession.pathfinderQuery(
            'addToLibrary',
            {
              'uris': [uri],
            },
            allowAnonymous: false,
          );
          debugPrint('[MusifyPlaylist] addToLibrary fallback result=$pfAdd');
          if (pfAdd != null && (pfAdd['errors'] as List?)?.isEmpty != false) {
            attached = true;
          }
        } catch (e) {
          debugPrint('[MusifyPlaylist] addToLibrary fallback error: $e');
        }
      }

      if (!attached) {
        return (
          playlist: null,
          error:
              'rootlist/changes (${rootlistResp.statusCode}): $rootSnippet',
          statusCode: rootlistResp.statusCode,
        );
      }

      return (
        playlist: MusifyPlaylist(
          id: playlistId,
          name: name,
          description: description,
          ownerId: username,
          ownerName: username,
          trackCount: 0,
          isOwnedByCurrentUser: true,
          uri: uri,
        ),
        error: null,
        statusCode: 200,
      );
    } catch (e) {
      debugPrint('[MusifyPlaylist] _createPlaylistViaSpclient error: $e');
      return (playlist: null, error: 'spclient error: $e', statusCode: 500);
    }
  }

  /// Fetches Spotify's Color Lyrics JSON for [trackId] when signed in.
  /// Returns `null` cleanly if unavailable or restricted on Free accounts.
  Future<Map<String, dynamic>?> fetchSpotifyColorLyrics(String trackId) async {
    final creds = await _resolveCredentials();
    if (creds == null) return null;
    try {
      final uri = Uri.https(
        'spclient.wg.spotify.com',
        '/color-lyrics/v2/track/$trackId',
        {
          'format': 'json',
          'vocalRemoval': 'false',
          'market': 'from_token',
        },
      );
      final resp = await _http
          .get(
            uri,
            headers: {
              'Authorization': 'Bearer ${creds.token}',
              if (creds.clientToken != null && creds.clientToken!.isNotEmpty)
                'client-token': creds.clientToken!,
              'app-platform': 'WebPlayer',
              'Accept': 'application/json',
              'User-Agent': SpotifyWebSessionService.desktopUserAgent,
              'Origin': 'https://open.spotify.com',
              'Referer': 'https://open.spotify.com/',
            },
          )
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200 || resp.body.isEmpty) return null;
      final decoded = jsonDecode(resp.body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// Resolves a single Spotify track by ID via Pathfinder `getTrack` (works
  /// even for signed-out receivers via anonymous Pathfinder, avoiding REST 429).
  Future<MusifyTrack?> getTrackById(String trackId) async {
    final cleanId = trackId.trim();
    if (cleanId.isEmpty) return null;
    try {
      final pf = await webSession.pathfinderQuery(
        'getTrack',
        {'uri': 'spotify:track:$cleanId'},
        allowAnonymous: true,
      );
      final union = (pf?['data'] as Map?)?['trackUnion'] as Map<String, dynamic>?;
      if (union != null && union['__typename'] != 'NotFound') {
        final parsed = _parsePathfinderTrack(union);
        if (parsed != null) return parsed;
      }
    } catch (e) {
      debugPrint('[MusifySpotify] getTrackById Pathfinder error: $e');
    }
    try {
      final json = await _requestJson('GET', '/tracks/$cleanId');
      return MusifyTrack.fromSpotifyJson(json);
    } catch (_) {
      return null;
    }
  }

  /// Resolves a `spotify:track:...` URI for [track], searching Spotify via
  /// Pathfinder (rate-limit-safe) if the track originated from a direct
  /// non-Spotify stream search (e.g. Radio Javan, YouTube Music, SoundCloud).
  Future<String?> resolveSpotifyTrackUri(MusifyTrack track) async {
    if (track.spotifyUri != null &&
        track.spotifyUri!.startsWith('spotify:track:')) {
      return track.spotifyUri;
    }
    if (RegExp(r'^[A-Za-z0-9]{22}$').hasMatch(track.id)) {
      return 'spotify:track:${track.id}';
    }

    final cleanTitle = track.title
        .replaceAll(RegExp(r'\s*[\(\[].*?[\)\]]'), '')
        .trim();
    final artist = track.primaryArtist.trim();
    final queries = <String>[
      if (artist.isNotEmpty && cleanTitle.isNotEmpty) '$artist $cleanTitle',
      if (artist.isNotEmpty && track.title.trim() != cleanTitle)
        '$artist ${track.title.trim()}',
      if (cleanTitle.isNotEmpty) cleanTitle,
    ];

    for (final q in queries) {
      try {
        final res = await search(q, limit: 5);
        for (final hit in res.tracks) {
          if (hit.spotifyUri != null &&
              hit.spotifyUri!.startsWith('spotify:track:')) {
            debugPrint(
              '[MusifyPlaylist] Matched "${track.title}" -> ${hit.spotifyUri} (query="$q")',
            );
            return hit.spotifyUri;
          }
          if (RegExp(r'^[A-Za-z0-9]{22}$').hasMatch(hit.id)) {
            final uri = 'spotify:track:${hit.id}';
            debugPrint(
              '[MusifyPlaylist] Matched "${track.title}" -> $uri (query="$q")',
            );
            return uri;
          }
        }
      } catch (e) {
        debugPrint('[MusifyPlaylist] resolveSpotifyTrackUri("$q") error: $e');
      }
    }
    return null;
  }

  Future<void> addTracksToPlaylist(
    String playlistId,
    List<String> trackUris,
  ) async {
    if (trackUris.isEmpty) return;
    final creds = await _resolveCredentials();
    if (creds?.isWebSession == true) {
      // 1. Try Pathfinder addToPlaylist
      try {
        final pf = await webSession.pathfinderQuery(
          'addToPlaylist',
          {
            'playlistItemUris': trackUris,
            'playlistUri': 'spotify:playlist:$playlistId',
            'newPosition': {
              'moveType': 'BOTTOM_OF_PLAYLIST',
              'fromUid': null,
            },
          },
          allowAnonymous: false,
        );
        final typename = ((pf?['data'] as Map?)?['addItemsToPlaylist']
                as Map?)?['__typename']
            ?.toString();
        debugPrint('[MusifyPlaylist] pathfinder addToPlaylist typename=$typename');
        if (pf != null &&
            (pf['errors'] as List?)?.isEmpty != false &&
            (typename == null || typename == 'AddItemsToPlaylistPayload')) {
          return;
        }
      } catch (e) {
        debugPrint('[MusifyPlaylist] pathfinder addToPlaylist error: $e');
      }

      // 2. Fallback to spclient /playlist/v2/playlist/{id}/changes
      try {
        final nowMs = DateTime.now().millisecondsSinceEpoch.toString();
        final resp = await _http
            .post(
              Uri.https(
                'spclient.wg.spotify.com',
                '/playlist/v2/playlist/$playlistId/changes',
              ),
              headers: _spclientHeaders(
                token: creds!.token,
                clientToken: creds.clientToken,
              ),
              body: jsonEncode({
                'deltas': [
                  {
                    'ops': [
                      {
                        'kind': 'ADD',
                        'add': {
                          'items': trackUris
                              .map(
                                (u) => {
                                  'uri': u,
                                  'attributes': {'timestamp': nowMs},
                                },
                              )
                              .toList(),
                          'addLast': true,
                        },
                      },
                    ],
                    'info': {
                      'source': {'client': 'WEBPLAYER'},
                    },
                  },
                ],
                'wantSyncResult': true,
              }),
            )
            .timeout(const Duration(seconds: 10));
        debugPrint(
          '[MusifyPlaylist] spclient addTracks status=${resp.statusCode}',
        );
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          return;
        }
      } catch (e) {
        debugPrint('[MusifyPlaylist] spclient addTracks error: $e');
      }
    }
    await _requestJson(
      'POST',
      '/playlists/$playlistId/tracks',
      body: {'uris': trackUris},
    );
  }

  Future<List<SpotifyConnectDevice>> getAvailableDevices() async {
    try {
      final json = await _requestJson('GET', '/me/player/devices');
      final devices = (json['devices'] as List?) ?? const [];
      return devices.whereType<Map<String, dynamic>>().map((d) {
        return SpotifyConnectDevice(
          id: (d['id'] ?? '').toString(),
          name: (d['name'] ?? 'Spotify Device').toString(),
          type: (d['type'] ?? 'Computer').toString(),
          isActive: (d['is_active'] as bool?) ?? false,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> startConnectPlayback(
    String spotifyUri, {
    String? deviceId,
  }) async {
    try {
      await _requestJson(
        'PUT',
        '/me/player/play',
        query: deviceId != null ? {'device_id': deviceId} : null,
        body: {
          'uris': [spotifyUri],
        },
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
