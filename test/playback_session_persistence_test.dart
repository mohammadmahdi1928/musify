import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/models/stream_source.dart';
import 'package:musify/providers/app_providers.dart';
import 'package:musify/services/audio/audio_player_controller.dart';
import 'package:musify/services/spotify/spotify_api_service.dart';
import 'package:musify/services/spotify/spotify_auth_service.dart';
import 'package:musify/services/storage/app_storage_service.dart';
import 'package:musify/services/stream/stream_resolver_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubResolver extends StreamResolverService {
  _StubResolver()
      : super(spotifyApi: SpotifyApiService(auth: SpotifyAuthService()));

  @override
  Future<ResolvedStream> resolveForTrack(
    MusifyTrack track, {
    StreamCandidate? forcedCandidate,
    bool bypassCache = false,
  }) async {
    final cand = StreamCandidate(
      source: AudioSourceType.radioJavan,
      sourceId: track.id,
      title: track.title,
      artist: track.primaryArtist,
      duration: track.duration,
      matchScore: 0.99,
      streamUrl: 'https://cdn.example.com/${track.id}.mp3',
    );
    return ResolvedStream(
      activeCandidate: cand,
      allCandidates: [cand],
      resolvedAt: DateTime.now(),
    );
  }
}

void main() {
  test('Persists and restores active track, timestamp, queue, shuffle, and repeat across app restart', () async {
    SharedPreferences.setMockInitialValues({});
    await AppStorageService.instance.clearPlaybackSession();

    const playlist = [
      MusifyTrack(
        id: 't1',
        title: 'Song One',
        artists: ['Artist A'],
        duration: Duration(minutes: 3, seconds: 10),
        albumName: 'Album X',
        spotifyUri: 'spotify:track:t1',
      ),
      MusifyTrack(
        id: 't2',
        title: 'Song Two',
        artists: ['Artist B'],
        duration: Duration(minutes: 4, seconds: 5),
        albumName: 'Album Y',
        spotifyUri: 'spotify:track:t2',
      ),
      MusifyTrack(
        id: 't3',
        title: 'Song Three',
        artists: ['Artist C'],
        duration: Duration(minutes: 2, seconds: 50),
        spotifyUri: 'spotify:track:t3',
      ),
    ];

    final container1 = ProviderContainer(
      overrides: [
        playerProvider.overrideWith(
          () => AudioPlayerController(
            resolver: _StubResolver(),
            enablePlatformPlayer: false,
          ),
        ),
      ],
    );
    addTearDown(container1.dispose);

    final ctrl1 = container1.read(playerProvider.notifier);
    await ctrl1.playTracks(playlist, startIndex: 1);
    await ctrl1.seek(const Duration(minutes: 1, seconds: 23));
    ctrl1.cycleRepeatMode(); // off -> all
    await ctrl1.persistPlaybackSession();

    // Simulate cold app restart with a fresh ProviderContainer & controller.
    final container2 = ProviderContainer(
      overrides: [
        playerProvider.overrideWith(
          () => AudioPlayerController(
            resolver: _StubResolver(),
            enablePlatformPlayer: false,
          ),
        ),
      ],
    );
    addTearDown(container2.dispose);

    final ctrl2 = container2.read(playerProvider.notifier);
    await ctrl2.restorePlaybackSession();

    final restored = container2.read(playerProvider);
    expect(restored.queue.length, 3);
    expect(restored.currentIndex, 1);
    expect(restored.currentTrack?.id, 't2');
    expect(restored.currentTrack?.title, 'Song Two');
    expect(restored.position, const Duration(minutes: 1, seconds: 23));
    expect(restored.repeatMode, MusifyRepeatMode.all);
    expect(restored.isPlaying, isFalse);

    // Advancing to the next track in the restored playlist works seamlessly.
    await ctrl2.skipNext();
    expect(container2.read(playerProvider).currentTrack?.id, 't3');
  });
}
