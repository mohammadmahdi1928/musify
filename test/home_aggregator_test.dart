import 'package:flutter_test/flutter_test.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/services/spotify/spotify_api_service.dart';
import 'package:musify/services/spotify/spotify_auth_service.dart';
import 'package:musify/services/spotify/spotify_home_aggregator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSpotifyApi extends SpotifyApiService {
  _MockSpotifyApi() : super(auth: SpotifyAuthService());

  @override
  Future<List<MusifyTrack>> getRecentlyPlayed({int limit = 20}) async => const [
        MusifyTrack(
          id: 'r1',
          title: 'Starboy',
          artists: ['The Weeknd'],
          duration: Duration(minutes: 3, seconds: 50),
        ),
      ];

  @override
  Future<List<MusifyPlaylist>> getUserPlaylists({
    String? currentUserId,
    int maxItems = 150,
  }) async =>
      const [
        MusifyPlaylist(
          id: 'pl_daily',
          name: 'Daily Mix 1',
          description: 'The Weeknd, Daft Punk',
          ownerName: 'Spotify',
          ownerId: 'spotify',
          isOwnedByCurrentUser: false,
          isMadeForYou: true,
          isDailyMix: true,
          trackCount: 30,
        ),
        MusifyPlaylist(
          id: 'pl_user',
          name: 'Road Trip',
          description: 'My custom mix',
          ownerName: 'Mahdi',
          ownerId: 'u1',
          isOwnedByCurrentUser: true,
          trackCount: 15,
        ),
      ];

  @override
  Future<List<MusifyArtist>> getTopArtists({
    String timeRange = 'short_term',
    int limit = 20,
  }) async =>
      const [
        MusifyArtist(id: 'a1', name: 'The Weeknd'),
        MusifyArtist(id: 'a2', name: 'Shadmehr Aghili'),
      ];

  @override
  Future<List<MusifyTrack>> getTopTracks({
    String timeRange = 'short_term',
    int limit = 20,
  }) async =>
      const [
        MusifyTrack(
          id: 't1',
          title: 'Blinding Lights',
          artists: ['The Weeknd'],
          duration: Duration(minutes: 3, seconds: 20),
        ),
      ];

  @override
  Future<List<MusifyTrack>> getArtistTopTracks(
    String artistId, {
    String market = 'from_token',
  }) async =>
      [
        MusifyTrack(
          id: 'at_$artistId',
          title: 'Top Song $artistId',
          artists: [artistId == 'a1' ? 'The Weeknd' : 'Shadmehr Aghili'],
          duration: const Duration(minutes: 3, seconds: 30),
        ),
      ];

  @override
  Future<List<MusifyAlbum>> getNewReleases({int limit = 20}) async => const [
        MusifyAlbum(
          id: 'alb1',
          name: 'After Hours',
          artistName: 'The Weeknd',
        ),
      ];

  @override
  Future<List<MusifyPlaylist>> getFeaturedPlaylists({int limit = 20}) {
    throw SpotifyApiException(403, 'Restricted on standard app');
  }

  @override
  Future<List<MusifyTrack>> getRecommendations({
    List<String> seedArtists = const [],
    List<String> seedTracks = const [],
    int limit = 20,
  }) {
    throw SpotifyApiException(404, 'Deprecated endpoint');
  }

  @override
  Future<List<MusifyAlbum>> getSavedAlbums({int limit = 30}) async => const [];
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });

  test('SpotifyHomeAggregator builds Daily Mixes and survives 403/404 browse endpoints', () async {
    final aggregator = SpotifyHomeAggregator(
      api: _MockSpotifyApi(),
      auth: SpotifyAuthService(),
    );

    const user = SpotifyUserProfile(id: 'u1', displayName: 'Mahdi');
    final feed = await aggregator.buildHomeFeed(user: user);

    expect(feed.sections, isNotEmpty);
    final ids = feed.sections.map((s) => s.id).toList();
    expect(ids, containsAll(['spotlight', 'quick_grid', 'made_for_you', 'recently_played', 'top_artists', 'top_tracks', 'albums']));

    final madeForYou =
        feed.sections.firstWhere((s) => s.id == 'made_for_you');
    expect(madeForYou.playlists.any((p) => p.name == 'Daily Mix 1'), isTrue);
  });
}
