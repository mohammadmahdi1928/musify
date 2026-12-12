import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/models/stream_source.dart';
import 'package:musify/services/spotify/spotify_api_service.dart';
import 'package:musify/services/spotify/spotify_auth_service.dart';
import 'package:musify/services/storage/audio_cache_service.dart';
import 'package:musify/services/stream/stream_resolver_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DummyResolver extends StreamResolverService {
  _DummyResolver()
      : super(spotifyApi: SpotifyApiService(auth: SpotifyAuthService()));
}

void main() {
  test('Caches audio from URL, promotes to permanent download, and Clear Cache keeps downloads intact', () async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await Directory.systemTemp.createTemp('musify_cache_test_');
    addTearDown(() async {
      if (await tmpRoot.exists()) {
        await tmpRoot.delete(recursive: true);
      }
    });

    final fakeAudioBytes = List<int>.filled(64 * 1024, 42); // 64 KB
    final service = AudioCacheService(
      cacheDirOverride: Directory('${tmpRoot.path}/cache'),
      downloadsDirOverride: Directory('${tmpRoot.path}/docs'),
      httpClient: MockClient((req) async {
        return http.Response.bytes(fakeAudioBytes, 200);
      }),
    );

    const trackA = MusifyTrack(
      id: 'trk_a',
      title: 'Blinding Lights',
      artists: ['The Weeknd'],
      duration: Duration(minutes: 3, seconds: 20),
    );
    const trackB = MusifyTrack(
      id: 'trk_b',
      title: 'Tolou Kon',
      artists: ['Ebi'],
      duration: Duration(minutes: 5, seconds: 25),
    );

    await service.cacheFromUrl(
      track: trackA,
      url: 'https://cdn.example.com/a.m4a',
      source: AudioSourceType.youtubeMusic,
    );
    await service.cacheFromUrl(
      track: trackB,
      url: 'https://cdn.example.com/b.mp3',
      source: AudioSourceType.radioJavan,
    );

    final hitA = await service.getPlayableFile(trackA.id);
    expect(hitA, isNotNull);
    expect(hitA!.isDownloaded, isFalse);

    // Promote trackA from auto cache to permanent offline downloads (0 bytes downloaded).
    final promoted = await service.downloadTrack(
      trackA,
      resolver: _DummyResolver(),
    );
    expect(promoted, isTrue);
    expect(service.isDownloadedSync(trackA.id), isTrue);

    final statsBeforeClear = await service.getStats();
    expect(statsBeforeClear.downloadCount, 1);
    expect(statsBeforeClear.cacheCount, 1); // trackB remains in cache

    // Clear auto cache: trackB must be removed, trackA permanent download MUST stay!
    await service.clearAutoCache();

    final statsAfterClear = await service.getStats();
    expect(statsAfterClear.cacheCount, 0);
    expect(statsAfterClear.cacheBytes, 0);
    expect(statsAfterClear.downloadCount, 1);
    expect(await service.getPlayableFile(trackB.id), isNull);

    final permanentHit = await service.getPlayableFile(trackA.id);
    expect(permanentHit, isNotNull);
    expect(permanentHit!.isDownloaded, isTrue);

    final downloadedList = await service.getDownloadedTracks();
    expect(downloadedList.length, 1);
    expect(downloadedList.first.id, trackA.id);
  });
}
