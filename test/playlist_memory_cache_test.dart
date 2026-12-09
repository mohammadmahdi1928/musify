import 'package:flutter_test/flutter_test.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/services/storage/playlist_memory_cache.dart';

void main() {
  const sampleTracks = [
    MusifyTrack(
      id: 't1',
      title: 'Track 1',
      artists: ['Artist A'],
      duration: Duration(minutes: 3),
    ),
  ];

  test('caches opened playlists when device has ample RAM and clears on pressure', () async {
    final cache = PlaylistMemoryCache(
      observeMemoryPressure: false,
      memoryProbe: () async => {
        'totalMemMb': 8192,
        'availMemMb': 3200,
        'lowMemory': false,
      },
    );

    await cache.putTracks('playlist:p1', sampleTracks);
    expect(cache.maxEntries, 14);
    expect(cache.getTracks('playlist:p1')?.first.id, 't1');

    cache.didHaveMemoryPressure();
    expect(cache.entryCount, 0);
    expect(cache.getTracks('playlist:p1'), isNull);
  });

  test('disables playlist RAM caching on low-RAM or lowMemory devices', () async {
    final lowRamCache = PlaylistMemoryCache(
      observeMemoryPressure: false,
      memoryProbe: () async => {
        'totalMemMb': 1800,
        'availMemMb': 350,
        'lowMemory': false,
      },
    );

    await lowRamCache.putTracks('playlist:p1', sampleTracks);
    expect(lowRamCache.maxEntries, 0);
    expect(lowRamCache.getTracks('playlist:p1'), isNull);

    final lowMemFlagCache = PlaylistMemoryCache(
      observeMemoryPressure: false,
      memoryProbe: () async => {
        'totalMemMb': 4096,
        'availMemMb': 900,
        'lowMemory': true,
      },
    );

    await lowMemFlagCache.putTracks('playlist:p2', sampleTracks);
    expect(lowMemFlagCache.maxEntries, 0);
    expect(lowMemFlagCache.getTracks('playlist:p2'), isNull);
  });
}
