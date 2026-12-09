import 'package:flutter_test/flutter_test.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/models/stream_source.dart';
import 'package:musify/services/spotify/spotify_api_service.dart';
import 'package:musify/services/spotify/spotify_auth_service.dart';
import 'package:musify/services/storage/app_storage_service.dart';
import 'package:musify/services/stream/archive_org_provider.dart';
import 'package:musify/services/stream/audius_provider.dart';
import 'package:musify/services/stream/dailymotion_provider.dart';
import 'package:musify/services/stream/hearthis_provider.dart';
import 'package:musify/services/stream/jiosaavn_provider.dart';
import 'package:musify/services/stream/radio_javan_provider.dart';
import 'package:musify/services/stream/soundcloud_provider.dart';
import 'package:musify/services/stream/stream_resolver_service.dart';
import 'package:musify/services/stream/youtube_music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSpotifyApi extends SpotifyApiService {
  _FakeSpotifyApi({this.devices = const [], this.connectSucceeds = false})
      : super(auth: SpotifyAuthService());

  final List<SpotifyConnectDevice> devices;
  final bool connectSucceeds;

  @override
  Future<List<SpotifyConnectDevice>> getAvailableDevices() async => devices;

  @override
  Future<bool> startConnectPlayback(
    String spotifyUri, {
    String? deviceId,
  }) async =>
      connectSucceeds;
}

class _FakeYouTubeMusicProvider extends YouTubeMusicProvider {
  _FakeYouTubeMusicProvider(this.results, this.urlMap);

  final List<StreamCandidate> results;
  final Map<String, String> urlMap;
  int searchCalls = 0;
  int resolveCalls = 0;

  @override
  Future<List<StreamCandidate>> searchSongs(
    String query, {
    int limit = 8,
  }) async {
    searchCalls++;
    return results;
  }

  @override
  Future<String?> resolveAudioStreamUrl(String videoId) async {
    resolveCalls++;
    return urlMap[videoId];
  }
}

class _FakeRadioJavanProvider extends RadioJavanProvider {
  _FakeRadioJavanProvider(this.results);

  final List<StreamCandidate> results;
  int searchCalls = 0;

  @override
  Future<List<StreamCandidate>> searchSongs(
    String query, {
    String? fallbackTitleOnly,
    int limit = 8,
  }) async {
    searchCalls++;
    return results;
  }

  @override
  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async =>
      candidate.streamUrl;
}

class _FakeSoundCloudProvider extends SoundCloudProvider {
  _FakeSoundCloudProvider(this.results, this.urlMap);

  final List<StreamCandidate> results;
  final Map<String, String> urlMap;
  int searchCalls = 0;

  @override
  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 8,
    bool retryClientId = true,
  }) async {
    searchCalls++;
    return results;
  }

  @override
  Future<String?> resolveAudioStreamUrl(
    StreamCandidate candidate, {
    bool retryClientId = true,
  }) async =>
      urlMap[candidate.sourceId];
}

class _FakeAudiusProvider extends AudiusProvider {
  _FakeAudiusProvider(this.results);

  final List<StreamCandidate> results;

  @override
  Future<List<StreamCandidate>> searchTracks(
    String query, {
    int limit = 6,
  }) async =>
      results;

  @override
  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async =>
      candidate.streamUrl;
}

class _FakeArchiveOrgProvider extends ArchiveOrgProvider {
  _FakeArchiveOrgProvider(this.results);

  final List<StreamCandidate> results;

  @override
  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async =>
      results;

  @override
  Future<String?> resolveAudioStreamUrl(
    StreamCandidate candidate, {
    String? targetTitle,
  }) async =>
      candidate.streamUrl;
}

class _FakeHearThisProvider extends HearThisProvider {
  _FakeHearThisProvider(this.results);

  final List<StreamCandidate> results;

  @override
  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async =>
      results;

  @override
  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async =>
      candidate.streamUrl;
}

class _FakeJioSaavnProvider extends JioSaavnProvider {
  _FakeJioSaavnProvider(this.results);

  final List<StreamCandidate> results;

  @override
  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async =>
      results;

  @override
  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async =>
      candidate.streamUrl;
}

class _FakeDailymotionProvider extends DailymotionProvider {
  _FakeDailymotionProvider(this.results);

  final List<StreamCandidate> results;

  @override
  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async =>
      results;

  @override
  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async =>
      candidate.streamUrl;
}

void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await AppStorageService.instance.clearStreamMatchCache();
  });

  const sampleTrack = MusifyTrack(
    id: 'sp_track_123',
    title: 'Tasvir',
    artists: ['Shadmehr Aghili'],
    duration: Duration(minutes: 3, seconds: 55),
    spotifyUri: 'spotify:track:sp_track_123',
    previewUrl: 'https://p.scdn.co/mp3-preview/sample',
  );

  test('prefers Spotify Connect when an active device is available', () async {
    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(
        devices: const [
          SpotifyConnectDevice(
            id: 'dev_1',
            name: 'Desktop Spotify',
            type: 'Computer',
            isActive: true,
          ),
        ],
        connectSucceeds: true,
      ),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      audius: _FakeAudiusProvider(const []),
    );

    await AppStorageService.instance.setPreferSpotifyConnect(true);
    final resolved = await resolver.resolveForTrack(sampleTrack);
    expect(resolved.activeCandidate.source, AudioSourceType.spotifyConnect);
    expect(resolved.activeCandidate.matchNotes, contains('Desktop Spotify'));
  });

  test('prioritizes Radio Javan for Iranian tracks and early-exits without querying YT/SC/Audius', () async {
    final ytFake = _FakeYouTubeMusicProvider(
      const [
        StreamCandidate(
          source: AudioSourceType.youtubeMusic,
          sourceId: 'yt_1',
          title: 'Tasvir',
          artist: 'Shadmehr Aghili',
          duration: Duration(minutes: 3, seconds: 55),
          matchScore: 0,
          isOfficialChannel: true,
        ),
      ],
      const {'yt_1': 'https://cdn.yt.example/audio.m4a'},
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: ytFake,
      radioJavan: _FakeRadioJavanProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.radioJavan,
            sourceId: 'rj_1',
            title: 'Tasvir',
            artist: 'Shadmehr Aghili',
            duration: Duration(minutes: 3, seconds: 55),
            matchScore: 0,
            streamUrl: 'https://host.rj.example/tasvir.mp3',
            isOfficialChannel: true,
          ),
        ],
      ),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      audius: _FakeAudiusProvider(const []),
    );

    final resolved = await resolver.resolveForTrack(sampleTrack);
    expect(resolved.activeCandidate.source, AudioSourceType.radioJavan);
    expect(
      resolved.activeCandidate.streamUrl,
      'https://host.rj.example/tasvir.mp3',
    );
    // Early-exit guarantee: YouTube Music was never called!
    expect(ytFake.searchCalls, 0);
  });

  test('never plays 30s previews or short snippets when full sources fail', () async {
    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.youtubeMusic,
            sourceId: 'yt_short',
            title: 'Tasvir',
            artist: 'Shadmehr Aghili',
            duration: Duration(seconds: 28),
            matchScore: 0,
          ),
        ],
        const {'yt_short': 'https://cdn.yt.example/short.m4a'},
      ),
      radioJavan: _FakeRadioJavanProvider(const []),
      jioSaavn: _FakeJioSaavnProvider(const []),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
    );

    await expectLater(
      () => resolver.resolveForTrack(sampleTrack),
      throwsA(isA<StreamResolutionException>()),
    );
  });

  test('falls back to Audius full-track stream if other providers return empty', () async {
    const globalTrack = MusifyTrack(
      id: 'sp_global_1',
      title: 'Midnight City',
      artists: ['M83'],
      duration: Duration(minutes: 4, seconds: 3),
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      radioJavan: _FakeRadioJavanProvider(const []),
      jioSaavn: _FakeJioSaavnProvider(const []),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.audius,
            sourceId: 'au_1',
            title: 'Midnight City',
            artist: 'M83',
            duration: Duration(minutes: 4, seconds: 3),
            matchScore: 0,
            streamUrl: 'https://discoveryprovider.audius.co/v1/tracks/au_1/stream',
          ),
        ],
      ),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
    );

    final resolved = await resolver.resolveForTrack(globalTrack);
    expect(resolved.activeCandidate.source, AudioSourceType.audius);
    expect(
      resolved.activeCandidate.streamUrl,
      'https://discoveryprovider.audius.co/v1/tracks/au_1/stream',
    );
  });

  test('early-exits on YouTube Music for global track without querying SoundCloud', () async {
    const globalTrack = MusifyTrack(
      id: 'sp_global_fast',
      title: 'Midnight City',
      artists: ['M83'],
      duration: Duration(minutes: 4, seconds: 3),
    );
    final scFake = _FakeSoundCloudProvider(const [], const {});
    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.youtubeMusic,
            sourceId: 'yt_mc',
            title: 'Midnight City',
            artist: 'M83',
            duration: Duration(minutes: 4, seconds: 3),
            matchScore: 0,
            isOfficialChannel: true,
          ),
        ],
        const {'yt_mc': 'https://cdn.yt.example/mc.m4a'},
      ),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: scFake,
      jioSaavn: _FakeJioSaavnProvider(const []),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
    );

    final resolved = await resolver.resolveForTrack(globalTrack);
    expect(resolved.activeCandidate.source, AudioSourceType.youtubeMusic);
    expect(scFake.searchCalls, 0);
  });

  test('keeps Radio Javan last for foreign tracks and rejects wrong-artist Radio Javan matches', () async {
    const gothTrack = MusifyTrack(
      id: 'sp_goth',
      title: 'Goth',
      artists: ['Sidewalks and Skeletons'],
      duration: Duration(minutes: 3, seconds: 25),
    );
    final rjFake = _FakeRadioJavanProvider(
      const [
        StreamCandidate(
          source: AudioSourceType.radioJavan,
          sourceId: 'rj_bache',
          title: 'Bache Karajam',
          artist: 'Random Rapper',
          duration: Duration(minutes: 3, seconds: 25),
          matchScore: 0,
          streamUrl: 'https://host.rj.example/bache.m4a',
          isOfficialChannel: true,
        ),
      ],
    );

    // 1. Even if YT/SC/Audius return empty, wrong-artist Radio Javan track is rejected.
    final emptyResolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      jioSaavn: _FakeJioSaavnProvider(const []),
      radioJavan: rjFake,
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
    );

    await expectLater(
      () => emptyResolver.resolveForTrack(gothTrack),
      throwsA(isA<StreamResolutionException>()),
    );

    // 2. When YouTube Music succeeds for a foreign track, Radio Javan is never queried.
    final rjFake2 = _FakeRadioJavanProvider(rjFake.results);
    final ytResolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.youtubeMusic,
            sourceId: 'yt_goth',
            title: 'Goth',
            artist: 'Sidewalks and Skeletons',
            duration: Duration(minutes: 3, seconds: 25),
            matchScore: 0,
            isOfficialChannel: true,
          ),
        ],
        const {'yt_goth': 'https://cdn.yt.example/goth.m3u8'},
      ),
      radioJavan: rjFake2,
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      audius: _FakeAudiusProvider(const []),
    );

    final resolved = await ytResolver.resolveForTrack(gothTrack);
    expect(resolved.activeCandidate.source, AudioSourceType.youtubeMusic);
    expect(rjFake2.searchCalls, 0);
  });

  test('checks YouTube Music when Iranian track only has a low Radio Javan match score', () async {
    const misMatchedRjTrack = MusifyTrack(
      id: 'sp_ir_weak_rj',
      title: 'Khabe Khosh',
      artists: ['Shadmehr Aghili'],
      duration: Duration(minutes: 4, seconds: 0),
    );

    final ytFake = _FakeYouTubeMusicProvider(
      const [
        StreamCandidate(
          source: AudioSourceType.youtubeMusic,
          sourceId: 'yt_exact_ir',
          title: 'Khabe Khosh',
          artist: 'Shadmehr Aghili',
          duration: Duration(minutes: 4, seconds: 0),
          matchScore: 0,
          isOfficialChannel: true,
        ),
      ],
      const {'yt_exact_ir': 'http://127.0.0.1:8888/stream?token=ir'},
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: ytFake,
      radioJavan: _FakeRadioJavanProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.radioJavan,
            sourceId: 'rj_wrong_song',
            title: 'Unrelated Old Live Medley Remix',
            artist: 'Shadmehr Aghili',
            duration: Duration(minutes: 7, seconds: 30),
            matchScore: 0,
            streamUrl: 'https://host.rj.example/wrong.mp3',
          ),
        ],
      ),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      audius: _FakeAudiusProvider(const []),
    );

    final resolved = await resolver.resolveForTrack(misMatchedRjTrack);
    expect(ytFake.searchCalls, 1);
    expect(resolved.activeCandidate.source, AudioSourceType.youtubeMusic);
    expect(
      resolved.activeCandidate.streamUrl,
      'http://127.0.0.1:8888/stream?token=ir',
    );
  });

  test('drops sub-80% Radio Javan match and moves from YouTube Music to SoundCloud', () async {
    const iranTrackWith66Rj = MusifyTrack(
      id: 'sp_ir_66_rj',
      title: 'Eshghe Ziad',
      artists: ['Farzad Farzin'],
      duration: Duration(minutes: 4, seconds: 0),
    );

    final ytFake = _FakeYouTubeMusicProvider(const [], const {});
    final scFake = _FakeSoundCloudProvider(
      const [
        StreamCandidate(
          source: AudioSourceType.soundCloud,
          sourceId: 'sc_exact_ff',
          title: 'Eshghe Ziad',
          artist: 'Farzad Farzin',
          duration: Duration(minutes: 4, seconds: 0),
          matchScore: 0,
          isOfficialChannel: true,
        ),
      ],
      const {'sc_exact_ff': 'https://cf-media.sndcdn.com/eshghe_ziad.m4a'},
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: ytFake,
      radioJavan: _FakeRadioJavanProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.radioJavan,
            sourceId: 'rj_66_only',
            title: 'Biya Berim',
            artist: 'Farzad Farzin',
            duration: Duration(minutes: 4, seconds: 20),
            matchScore: 0,
            streamUrl: 'https://host.rj.example/partial66.mp3',
            isOfficialChannel: true,
          ),
        ],
      ),
      soundCloud: scFake,
      jioSaavn: _FakeJioSaavnProvider(const []),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
    );

    final resolved = await resolver.resolveForTrack(iranTrackWith66Rj);
    expect(ytFake.searchCalls, 1);
    expect(scFake.searchCalls, 1);
    expect(resolved.activeCandidate.source, AudioSourceType.soundCloud);
    expect(
      resolved.activeCandidate.streamUrl,
      'https://cf-media.sndcdn.com/eshghe_ziad.m4a',
    );
  });

  test('does not re-try already failed YouTube candidates during final sweep', () async {
    const track = MusifyTrack(
      id: 'sp_goth_no_dup',
      title: 'Goth',
      artists: ['Sidewalks and Skeletons'],
      duration: Duration(minutes: 3, seconds: 27),
    );

    final ytFake = _FakeYouTubeMusicProvider(
      const [
        StreamCandidate(
          source: AudioSourceType.youtubeMusic,
          sourceId: 'yt_fail_1',
          title: 'Goth',
          artist: 'Sidewalks and Skeletons',
          duration: Duration(minutes: 3, seconds: 27),
          matchScore: 0,
        ),
        StreamCandidate(
          source: AudioSourceType.youtubeMusic,
          sourceId: 'yt_fail_2',
          title: 'Goth (Official Audio)',
          artist: 'Sidewalks and Skeletons',
          duration: Duration(minutes: 3, seconds: 28),
          matchScore: 0,
        ),
      ],
      const {},
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: ytFake,
      jioSaavn: _FakeJioSaavnProvider(const []),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
    );

    await expectLater(
      resolver.resolveForTrack(track),
      throwsA(isA<StreamResolutionException>()),
    );
    expect(ytFake.resolveCalls, 2);
  });

  test('resolves Brother Louie via Internet Archive when YouTube and SoundCloud fail', () async {
    const brotherLouie = MusifyTrack(
      id: 'sp_brother_louie',
      title: "Brother Louie Mix '98 - Radio Edit",
      artists: ['Modern Talking'],
      duration: Duration(minutes: 3, seconds: 45),
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      jioSaavn: _FakeJioSaavnProvider(const []),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.archiveOrg,
            sourceId: '01.BrotherLouie',
            title: '01. Brother Louie',
            artist: 'Internet Archive',
            duration: Duration.zero,
            matchScore: 0,
            streamUrl: 'https://archive.org/download/01.BrotherLouie/01.Brother%20Louie.mp3',
          ),
        ],
      ),
    );

    final resolved = await resolver.resolveForTrack(brotherLouie);
    expect(resolved.activeCandidate.source, AudioSourceType.archiveOrg);
    expect(
      resolved.activeCandidate.streamUrl,
      'https://archive.org/download/01.BrotherLouie/01.Brother%20Louie.mp3',
    );
  });

  test('resolves track via HearThis.at full stream when earlier sources return empty', () async {
    const synthTrack = MusifyTrack(
      id: 'sp_hearthis_1',
      title: 'Innocence',
      artists: ['Sidewalks and Skeletons'],
      duration: Duration(minutes: 2, seconds: 55),
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      jioSaavn: _FakeJioSaavnProvider(const []),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      dailymotion: _FakeDailymotionProvider(const []),
      audius: _FakeAudiusProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      hearThis: _FakeHearThisProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.hearThis,
            sourceId: 'ht_1',
            title: 'Sidewalks and Skeletons - Innocence',
            artist: 'blue-cry-cry',
            duration: Duration(minutes: 2, seconds: 55),
            matchScore: 0,
            streamUrl: 'https://stream17.hearthis.at/84ad127cb11eb9f46b8859c66a7b6e95.mp3',
          ),
        ],
      ),
    );

    final resolved = await resolver.resolveForTrack(synthTrack);
    expect(resolved.activeCandidate.source, AudioSourceType.hearThis);
    expect(
      resolved.activeCandidate.streamUrl,
      'https://stream17.hearthis.at/84ad127cb11eb9f46b8859c66a7b6e95.mp3',
    );
  });

  test('rejects SoundCloud Hard Techno Edit for Empire Of The Sun and resolves official Dailymotion track', () async {
    const track = MusifyTrack(
      id: 'sp_empire_watp',
      title: 'We Are The People',
      artists: ['Empire Of The Sun'],
      duration: Duration(minutes: 4, seconds: 27),
    );

    // Seed stale cached techno edit to ensure cache re-scoring invalidates it too.
    await AppStorageService.instance.cacheTrackCandidate(
      track.id,
      const StreamCandidate(
        source: AudioSourceType.soundCloud,
        sourceId: 'sc_techno_edit',
        title: 'Empire Of The Sun - We Are The People (R3CKLES Hard Techno Edit)',
        artist: 'R3CKLES',
        duration: Duration(minutes: 4, seconds: 25),
        matchScore: 0.86,
        streamUrl: 'https://sc.example/techno_edit.m3u8',
      ),
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      jioSaavn: _FakeJioSaavnProvider(const []),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: _FakeSoundCloudProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.soundCloud,
            sourceId: 'sc_techno_edit',
            title: 'Empire Of The Sun - We Are The People (R3CKLES Hard Techno Edit)',
            artist: 'R3CKLES',
            duration: Duration(minutes: 4, seconds: 25),
            matchScore: 0,
          ),
          StreamCandidate(
            source: AudioSourceType.soundCloud,
            sourceId: 'sc_short_ver',
            title: 'Empire Of The Sun - We Are The People     # # # #    (Short version)',
            artist: 'Empire Of The Sun',
            duration: Duration(minutes: 2, seconds: 10),
            matchScore: 0,
          ),
          StreamCandidate(
            source: AudioSourceType.soundCloud,
            sourceId: 'sc_truncated_demo',
            title: 'Empire Of The Sun - We Are The People',
            artist: 'Empire Of The Sun',
            duration: Duration(minutes: 1, seconds: 35),
            matchScore: 0,
          ),
        ],
        const {
          'sc_techno_edit': 'https://sc.example/techno_edit.m3u8',
          'sc_short_ver': 'https://sc.example/short_ver.m3u8',
          'sc_truncated_demo': 'https://sc.example/demo.m3u8',
        },
      ),
      dailymotion: _FakeDailymotionProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.dailymotion,
            sourceId: 'x8official',
            title: 'Empire Of The Sun - We Are The People (Official Music Video)',
            artist: 'EmpireOfTheSunVEVO',
            duration: Duration(minutes: 4, seconds: 28),
            matchScore: 0,
            isOfficialChannel: true,
            streamUrl: 'https://dm.example/official.m3u8',
          ),
        ],
      ),
      hearThis: _FakeHearThisProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      audius: _FakeAudiusProvider(const []),
    );

    final resolved = await resolver.resolveForTrack(track);
    expect(resolved.activeCandidate.source, AudioSourceType.dailymotion);
    expect(resolved.activeCandidate.streamUrl, 'https://dm.example/official.m3u8');
  });

  test('resolves official 320kbps studio track via JioSaavn when YouTube fails', () async {
    const track = MusifyTrack(
      id: 'sp_jiosaavn_official',
      title: 'We Are The People',
      artists: ['Empire Of The Sun'],
      duration: Duration(minutes: 4, seconds: 27),
    );

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      jioSaavn: _FakeJioSaavnProvider(
        const [
          StreamCandidate(
            source: AudioSourceType.jioSaavn,
            sourceId: 'js_watp',
            title: 'We Are The People',
            artist: 'Empire Of The Sun',
            duration: Duration(minutes: 4, seconds: 27),
            matchScore: 0,
            isOfficialChannel: true,
            streamUrl: 'https://aac.saavncdn.com/123/watp_320.mp4',
          ),
        ],
      ),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: _FakeSoundCloudProvider(const [], const {}),
      dailymotion: _FakeDailymotionProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      audius: _FakeAudiusProvider(const []),
    );

    final resolved = await resolver.resolveForTrack(track);
    expect(resolved.activeCandidate.source, AudioSourceType.jioSaavn);
    expect(
      resolved.activeCandidate.streamUrl,
      'https://aac.saavncdn.com/123/watp_320.mp4',
    );
  });

  test('directCandidate resolves strictly from its known source without searching other providers', () async {
    const directYt = StreamCandidate(
      source: AudioSourceType.youtubeMusic,
      sourceId: 'direct_yt_1',
      title: 'Direct Search Hit',
      artist: 'Artist',
      duration: Duration(minutes: 3),
      matchScore: 1.0,
    );
    final track = MusifyTrack.fromCandidate(directYt);
    final scFake = _FakeSoundCloudProvider(const [], const {});

    final resolver = StreamResolverService(
      spotifyApi: _FakeSpotifyApi(),
      youtubeMusic: _FakeYouTubeMusicProvider(const [], const {}),
      jioSaavn: _FakeJioSaavnProvider(const []),
      radioJavan: _FakeRadioJavanProvider(const []),
      soundCloud: scFake,
      dailymotion: _FakeDailymotionProvider(const []),
      hearThis: _FakeHearThisProvider(const []),
      archiveOrg: _FakeArchiveOrgProvider(const []),
      audius: _FakeAudiusProvider(const []),
    );

    await expectLater(
      resolver.resolveForTrack(track),
      throwsA(
        isA<StreamResolutionException>().having(
          (e) => e.message,
          'message',
          contains('YouTube Music'),
        ),
      ),
    );
    expect(scFake.searchCalls, 0);
  });
}
