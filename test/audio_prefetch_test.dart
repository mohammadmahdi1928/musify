import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/models/stream_source.dart';
import 'package:musify/providers/app_providers.dart';
import 'package:musify/services/audio/audio_player_controller.dart';
import 'package:musify/services/spotify/spotify_api_service.dart';
import 'package:musify/services/spotify/spotify_auth_service.dart';
import 'package:musify/services/stream/stream_resolver_service.dart';

class _CountingResolver extends StreamResolverService {
  _CountingResolver({
    this.delayPerTrack = Duration.zero,
    this.failTrackIds = const {},
  }) : super(spotifyApi: SpotifyApiService(auth: SpotifyAuthService()));

  final Duration delayPerTrack;
  final Set<String> failTrackIds;
  final Map<String, int> callCounts = {};
  final List<String> cancelledUrls = [];

  @override
  void cancelStreamDownload(String? url) {
    if (url != null) cancelledUrls.add(url);
  }

  @override
  Future<ResolvedStream> resolveForTrack(
    MusifyTrack track, {
    StreamCandidate? forcedCandidate,
    bool bypassCache = false,
  }) async {
    callCounts[track.id] = (callCounts[track.id] ?? 0) + 1;
    if (delayPerTrack > Duration.zero) {
      await Future<void>.delayed(delayPerTrack);
    }
    if (failTrackIds.contains(track.id)) {
      throw StreamResolutionException('Unavailable: ${track.title}');
    }
    final cand = StreamCandidate(
      source: AudioSourceType.radioJavan,
      sourceId: 'rj_${track.id}',
      title: track.title,
      artist: track.primaryArtist,
      duration: track.duration,
      matchScore: 0.96,
      streamUrl: 'https://host.rj.example/${track.id}.m4a',
    );
    return ResolvedStream(
      activeCandidate: cand,
      allCandidates: [cand],
      resolvedAt: DateTime.now(),
    );
  }
}

void main() {
  test('prefetches next track after 5s of playback and reuses it on skipNext', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final countingResolver = _CountingResolver();
    final container = ProviderContainer(
      overrides: [
        streamResolverServiceProvider.overrideWithValue(countingResolver),
        playerProvider.overrideWith(
          () => AudioPlayerController(enablePlatformPlayer: false),
        ),
      ],
    );
    addTearDown(container.dispose);

    const track1 = MusifyTrack(
      id: 't1',
      title: 'Song One',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 200),
    );
    const track2 = MusifyTrack(
      id: 't2',
      title: 'Song Two',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 180),
    );

    final controller = container.read(playerProvider.notifier);
    await controller.playTracks([track1, track2]);

    expect(countingResolver.callCounts['t1'], 1);
    expect(countingResolver.callCounts['t2'] ?? 0, 0);

    // First 2s (rapid track browsing) should NOT trigger prefetch yet.
    controller.handlePositionProgress(const Duration(seconds: 2));
    await Future<void>.delayed(Duration.zero);
    expect(countingResolver.callCounts['t2'] ?? 0, 0);

    // After 5s of playback -> immediately triggers background prefetch of t2.
    controller.handlePositionProgress(const Duration(seconds: 6));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(countingResolver.callCounts['t2'], 1);

    // Advancing to t2 consumes prefetched result with zero duplicate lookups.
    await controller.skipNext();
    expect(container.read(playerProvider).currentTrack?.id, 't2');
    expect(countingResolver.callCounts['t2'], 1);
  });

  test('duplicate completed playerState events advance only once to prefetched t2', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final countingResolver = _CountingResolver();
    final container = ProviderContainer(
      overrides: [
        streamResolverServiceProvider.overrideWithValue(countingResolver),
        playerProvider.overrideWith(
          () => AudioPlayerController(enablePlatformPlayer: false),
        ),
      ],
    );
    addTearDown(container.dispose);

    const track1 = MusifyTrack(
      id: 't1',
      title: 'Song One',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 120),
    );
    const track2 = MusifyTrack(
      id: 't2',
      title: 'Song Two',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 150),
    );
    const track3 = MusifyTrack(
      id: 't3',
      title: 'Song Three',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 160),
    );

    final controller = container.read(playerProvider.notifier);
    await controller.playTracks([track1, track2, track3]);

    // Prefetch t2 while t1 plays.
    controller.handlePositionProgress(const Duration(seconds: 8));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(countingResolver.callCounts['t2'], 1);

    // Simulate ExoPlayer/just_audio emitting completed twice in rapid succession
    // (e.g., playing:true + completed, then playing:false + completed).
    controller.handlePlayerStateChanged(
      PlayerState(true, ProcessingState.ready),
    );
    controller.handlePlayerStateChanged(
      PlayerState(true, ProcessingState.completed),
    );
    controller.handlePlayerStateChanged(
      PlayerState(false, ProcessingState.completed),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // Must land on prefetched t2 — NOT skip past t2 straight to t3!
    expect(container.read(playerProvider).currentTrack?.id, 't2');
    expect(countingResolver.callCounts['t2'], 1);
    expect(countingResolver.callCounts['t3'] ?? 0, 0);
  });

  test('skipNext while prefetch is in-flight reuses the in-flight resolution', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final countingResolver = _CountingResolver(
      delayPerTrack: const Duration(milliseconds: 40),
    );
    final container = ProviderContainer(
      overrides: [
        streamResolverServiceProvider.overrideWithValue(countingResolver),
        playerProvider.overrideWith(
          () => AudioPlayerController(enablePlatformPlayer: false),
        ),
      ],
    );
    addTearDown(container.dispose);

    const track1 = MusifyTrack(
      id: 't1',
      title: 'Song One',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 120),
    );
    const track2 = MusifyTrack(
      id: 't2',
      title: 'Song Two',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 150),
    );

    final controller = container.read(playerProvider.notifier);
    await controller.playTracks([track1, track2]);

    // Kick off prefetch for t2 (takes 40ms), then immediately skipNext after 10ms.
    controller.handlePositionProgress(const Duration(seconds: 6));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await controller.skipNext();

    expect(container.read(playerProvider).currentTrack?.id, 't2');
    expect(countingResolver.callCounts['t2'], 1);
  });

  test('auto-skips to next playable track when current track fails to resolve', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final countingResolver = _CountingResolver(failTrackIds: const {'t_bad'});
    final container = ProviderContainer(
      overrides: [
        streamResolverServiceProvider.overrideWithValue(countingResolver),
        playerProvider.overrideWith(
          () => AudioPlayerController(enablePlatformPlayer: false),
        ),
      ],
    );
    addTearDown(container.dispose);

    const badTrack = MusifyTrack(
      id: 't_bad',
      title: 'Broken Track',
      artists: ['Unknown'],
      duration: Duration(seconds: 120),
    );
    const goodTrack = MusifyTrack(
      id: 't_good',
      title: 'Working Track',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 180),
    );

    final controller = container.read(playerProvider.notifier);
    await controller.playTracks([badTrack, goodTrack]);
    await Future<void>.delayed(const Duration(milliseconds: 450));

    expect(container.read(playerProvider).currentTrack?.id, 't_good');
    expect(container.read(playerProvider).isPlaying, isTrue);
    expect(container.read(playerProvider).errorMessage, isNull);
  });

  test('Data Saver delays prefetch until 20s remaining and cancels prior download on skip', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final countingResolver = _CountingResolver();
    final container = ProviderContainer(
      overrides: [
        streamResolverServiceProvider.overrideWithValue(countingResolver),
        playerProvider.overrideWith(
          () => AudioPlayerController(enablePlatformPlayer: false),
        ),
      ],
    );
    addTearDown(container.dispose);

    const track1 = MusifyTrack(
      id: 't1',
      title: 'Song One',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 200),
    );
    const track2 = MusifyTrack(
      id: 't2',
      title: 'Song Two',
      artists: ['Shadmehr Aghili'],
      duration: Duration(seconds: 180),
    );

    final controller = container.read(playerProvider.notifier);
    controller.setDataSaverMode(true);
    await controller.playTracks([track1, track2]);

    // At 10s elapsed (190s remaining), Data Saver must NOT prefetch yet.
    controller.handlePositionProgress(const Duration(seconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(countingResolver.callCounts['t2'] ?? 0, 0);

    // At 185s elapsed (15s remaining <= 20s), Data Saver triggers prefetch.
    controller.handlePositionProgress(const Duration(seconds: 185));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(countingResolver.callCounts['t2'], 1);

    // Skipping to t2 cancels t1's background download under Data Saver.
    await controller.skipNext();
    expect(countingResolver.cancelledUrls, contains('https://host.rj.example/t1.m4a'));
  });
}
