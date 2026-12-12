import 'stream_source.dart';

class MusifyArtist {
  const MusifyArtist({
    required this.id,
    required this.name,
    this.imageUrl,
    this.genres = const [],
    this.followersCount,
  });

  final String id;
  final String name;
  final String? imageUrl;
  final List<String> genres;
  final int? followersCount;

  factory MusifyArtist.fromSpotifyJson(Map<String, dynamic> json) {
    final images = (json['images'] as List?) ?? const [];
    final firstImage = images.isNotEmpty ? (images.first as Map?) : null;
    final followers = json['followers'] as Map?;
    return MusifyArtist(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Unknown Artist').toString(),
      imageUrl: firstImage?['url']?.toString(),
      genres: ((json['genres'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      followersCount: followers?['total'] as int?,
    );
  }
}

class MusifyAlbum {
  const MusifyAlbum({
    required this.id,
    required this.name,
    required this.artistName,
    this.artistId,
    this.imageUrl,
    this.releaseDate,
    this.totalTracks = 0,
    this.uri,
  });

  final String id;
  final String name;
  final String artistName;
  final String? artistId;
  final String? imageUrl;
  final String? releaseDate;
  final int totalTracks;
  final String? uri;

  factory MusifyAlbum.fromSpotifyJson(Map<String, dynamic> json) {
    final images = (json['images'] as List?) ?? const [];
    final firstImage = images.isNotEmpty ? (images.first as Map?) : null;
    final artists = (json['artists'] as List?) ?? const [];
    final firstArtist = artists.isNotEmpty ? (artists.first as Map?) : null;
    final artistNames = artists
        .map((a) => (a as Map)['name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .join(', ');

    return MusifyAlbum(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Unknown Album').toString(),
      artistName: artistNames.isEmpty ? 'Unknown Artist' : artistNames,
      artistId: firstArtist?['id']?.toString(),
      imageUrl: firstImage?['url']?.toString(),
      releaseDate: json['release_date']?.toString(),
      totalTracks: (json['total_tracks'] as int?) ?? 0,
      uri: json['uri']?.toString(),
    );
  }
}

class MusifyTrack {
  const MusifyTrack({
    required this.id,
    required this.title,
    required this.artists,
    required this.duration,
    this.albumName,
    this.albumId,
    this.artworkUrl,
    this.previewUrl,
    this.spotifyUri,
    this.isrc,
    this.explicit = false,
    this.originSource = AudioSourceType.spotifyConnect,
    this.directCandidate,
  });

  final String id;
  final String title;
  final List<String> artists;
  final Duration duration;
  final String? albumName;
  final String? albumId;
  final String? artworkUrl;
  final String? previewUrl;
  final String? spotifyUri;
  final String? isrc;
  final bool explicit;
  final AudioSourceType originSource;
  final StreamCandidate? directCandidate;

  String get artistDisplay =>
      artists.isEmpty ? 'Unknown Artist' : artists.join(', ');

  String get primaryArtist => artists.isEmpty ? '' : artists.first;

  factory MusifyTrack.fromSpotifyJson(
    Map<String, dynamic> json, {
    String? fallbackArtworkUrl,
    String? fallbackAlbumName,
    String? fallbackAlbumId,
  }) {
    final album = json['album'] as Map<String, dynamic>?;
    final albumImages = (album?['images'] as List?) ?? const [];
    final art = albumImages.isNotEmpty
        ? (albumImages.first as Map)['url']?.toString()
        : fallbackArtworkUrl;

    final artistsList = ((json['artists'] as List?) ?? const [])
        .map((a) => (a as Map)['name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();

    final externalIds = json['external_ids'] as Map<String, dynamic>?;
    final durationMs = (json['duration_ms'] as num?)?.toInt() ?? 0;

    return MusifyTrack(
      id: (json['id'] ?? json['uri'] ?? '').toString(),
      title: (json['name'] ?? 'Untitled Track').toString(),
      artists: artistsList,
      duration: Duration(milliseconds: durationMs),
      albumName: album?['name']?.toString() ?? fallbackAlbumName,
      albumId: album?['id']?.toString() ?? fallbackAlbumId,
      artworkUrl: art,
      previewUrl: json['preview_url']?.toString(),
      spotifyUri: json['uri']?.toString(),
      isrc: externalIds?['isrc']?.toString(),
      explicit: (json['explicit'] as bool?) ?? false,
      originSource: AudioSourceType.spotifyConnect,
    );
  }

  factory MusifyTrack.fromCandidate(StreamCandidate candidate) {
    return MusifyTrack(
      id: '${candidate.source.name}:${candidate.sourceId}',
      title: candidate.title,
      artists: [candidate.artist],
      duration: candidate.duration,
      artworkUrl: candidate.artworkUrl,
      originSource: candidate.source,
      directCandidate: candidate,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'artists': artists,
      'durationMs': duration.inMilliseconds,
      'albumName': albumName,
      'albumId': albumId,
      'artworkUrl': artworkUrl,
      'previewUrl': previewUrl,
      'spotifyUri': spotifyUri,
      'isrc': isrc,
      'explicit': explicit,
      'originSource': originSource.storageKey,
      if (directCandidate != null)
        'directCandidate': {
          'source': directCandidate!.source.storageKey,
          'sourceId': directCandidate!.sourceId,
          'title': directCandidate!.title,
          'artist': directCandidate!.artist,
          'durationMs': directCandidate!.duration.inMilliseconds,
          'matchScore': directCandidate!.matchScore,
          'artworkUrl': directCandidate!.artworkUrl,
          'pageUrl': directCandidate!.pageUrl,
          'isOfficialChannel': directCandidate!.isOfficialChannel,
          'matchNotes': directCandidate!.matchNotes,
        },
    };
  }

  factory MusifyTrack.fromJson(Map<String, dynamic> json) {
    StreamCandidate? direct;
    final dc = json['directCandidate'];
    if (dc is Map) {
      final src = AudioSourceTypeLabel.fromStorageKey(dc['source']?.toString());
      if (src != null) {
        direct = StreamCandidate(
          source: src,
          sourceId: (dc['sourceId'] ?? '').toString(),
          title: (dc['title'] ?? '').toString(),
          artist: (dc['artist'] ?? '').toString(),
          duration: Duration(
            milliseconds: (dc['durationMs'] as num?)?.toInt() ?? 0,
          ),
          matchScore: (dc['matchScore'] as num?)?.toDouble() ?? 0.0,
          artworkUrl: dc['artworkUrl']?.toString(),
          pageUrl: dc['pageUrl']?.toString(),
          isOfficialChannel: (dc['isOfficialChannel'] as bool?) ?? false,
          matchNotes: (dc['matchNotes'] ?? '').toString(),
        );
      }
    }

    final origin = AudioSourceTypeLabel.fromStorageKey(
          json['originSource']?.toString(),
        ) ??
        AudioSourceType.spotifyConnect;

    return MusifyTrack(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Untitled Track').toString(),
      artists: ((json['artists'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((s) => s.isNotEmpty)
          .toList(),
      duration: Duration(
        milliseconds: (json['durationMs'] as num?)?.toInt() ?? 0,
      ),
      albumName: json['albumName']?.toString(),
      albumId: json['albumId']?.toString(),
      artworkUrl: json['artworkUrl']?.toString(),
      previewUrl: json['previewUrl']?.toString(),
      spotifyUri: json['spotifyUri']?.toString(),
      isrc: json['isrc']?.toString(),
      explicit: (json['explicit'] as bool?) ?? false,
      originSource: origin,
      directCandidate: direct,
    );
  }
}

class MusifyPlaylist {
  const MusifyPlaylist({
    required this.id,
    required this.name,
    required this.description,
    required this.ownerName,
    required this.ownerId,
    required this.isOwnedByCurrentUser,
    this.isMadeForYou = false,
    this.isDailyMix = false,
    this.imageUrl,
    this.trackCount = 0,
    this.uri,
    this.tracks = const [],
  });

  final String id;
  final String name;
  final String description;
  final String ownerName;
  final String ownerId;
  final bool isOwnedByCurrentUser;
  final bool isMadeForYou;
  final bool isDailyMix;
  final String? imageUrl;
  final int trackCount;
  final String? uri;
  final List<MusifyTrack> tracks;

  factory MusifyPlaylist.fromSpotifyJson(
    Map<String, dynamic> json, {
    String? currentUserId,
  }) {
    final images = (json['images'] as List?) ?? const [];
    final firstImage = images.isNotEmpty ? (images.first as Map?) : null;
    final owner = (json['owner'] as Map?) ?? const {};
    final ownerId = (owner['id'] ?? '').toString();
    final ownerName = (owner['display_name'] ?? ownerId).toString();
    final name = (json['name'] ?? 'Playlist').toString();
    final lowerName = name.toLowerCase();
    final tracksObj = json['tracks'] as Map?;

    final isSpotifyOwned = ownerId == 'spotify';
    final isDaily = lowerName.contains('daily mix') ||
        lowerName.contains('daylist') ||
        lowerName.contains('discover weekly') ||
        lowerName.contains('release radar') ||
        lowerName.contains('on repeat');

    return MusifyPlaylist(
      id: (json['id'] ?? '').toString(),
      name: name,
      description: _stripHtml((json['description'] ?? '').toString()),
      ownerName: ownerName.isEmpty ? 'Spotify' : ownerName,
      ownerId: ownerId,
      isOwnedByCurrentUser:
          currentUserId != null && ownerId == currentUserId,
      isMadeForYou: isSpotifyOwned || isDaily,
      isDailyMix: isDaily,
      imageUrl: firstImage?['url']?.toString(),
      trackCount: (tracksObj?['total'] as int?) ?? 0,
      uri: json['uri']?.toString(),
    );
  }

  static String _stripHtml(String raw) {
    return raw.replaceAll(RegExp(r'<[^>]*>'), '').trim();
  }
}

class SpotifyUserProfile {
  const SpotifyUserProfile({
    required this.id,
    required this.displayName,
    this.email,
    this.imageUrl,
    this.product,
    this.country,
  });

  final String id;
  final String displayName;
  final String? email;
  final String? imageUrl;
  final String? product;
  final String? country;

  bool get isPremium => product?.toLowerCase() == 'premium';

  factory SpotifyUserProfile.fromJson(Map<String, dynamic> json) {
    final images = (json['images'] as List?) ?? const [];
    final firstImage = images.isNotEmpty ? (images.first as Map?) : null;
    return SpotifyUserProfile(
      id: (json['id'] ?? '').toString(),
      displayName: (json['display_name'] ?? json['id'] ?? 'Spotify User').toString(),
      email: json['email']?.toString(),
      imageUrl: firstImage?['url']?.toString(),
      product: json['product']?.toString(),
      country: json['country']?.toString(),
    );
  }
}

enum HomeSectionLayout {
  spotlight,
  quickGrid,
  horizontalPlaylists,
  trackList,
  artistStrip,
  albumShelf,
}

class HomeSection {
  const HomeSection({
    required this.id,
    required this.title,
    required this.layout,
    this.subtitle,
    this.playlists = const [],
    this.tracks = const [],
    this.artists = const [],
    this.albums = const [],
  });

  final String id;
  final String title;
  final String? subtitle;
  final HomeSectionLayout layout;
  final List<MusifyPlaylist> playlists;
  final List<MusifyTrack> tracks;
  final List<MusifyArtist> artists;
  final List<MusifyAlbum> albums;
}

class HomeFeed {
  const HomeFeed({
    required this.sections,
    required this.hasPathfinderData,
    required this.fetchedAt,
    this.warnings = const [],
  });

  final List<HomeSection> sections;
  final bool hasPathfinderData;
  final DateTime fetchedAt;
  final List<String> warnings;
}
