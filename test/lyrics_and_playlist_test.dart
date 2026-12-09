import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/services/lyrics/lyrics_service.dart';
import 'package:musify/services/spotify/spotify_api_service.dart';
import 'package:musify/services/spotify/spotify_auth_service.dart';
import 'package:musify/services/spotify/spotify_web_session_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubSpotifyApi extends SpotifyApiService {
  _StubSpotifyApi({this.colorLyrics})
      : super(auth: SpotifyAuthService());

  final Map<String, dynamic>? colorLyrics;

  @override
  Future<Map<String, dynamic>?> fetchSpotifyColorLyrics(String trackId) async =>
      colorLyrics;
}

class _StubWebSession extends SpotifyWebSessionService {
  _StubWebSession();

  @override
  Future<SpotifyWebTokens?> getTokens({
    bool forceRefresh = false,
    bool allowAnonymous = true,
  }) async {
    return SpotifyWebTokens(
      accessToken: 'web_tok_123',
      clientToken: 'client_tok_456',
      clientId: 'cid',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      isAnonymous: false,
    );
  }

  @override
  Future<Map<String, dynamic>?> pathfinderQuery(
    String operationName,
    Map<String, dynamic> variables, {
    bool allowAnonymous = true,
    bool retryOnHashError = true,
  }) async {
    return const {'data': {}};
  }
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });

  test('LyricsService parses LRC timestamps accurately', () {
    const raw = '''
[00:12.50] Line two
[00:04.250] Line one
[01:02.00] Line three
''';
    final lines = LyricsService.parseLrc(raw);
    expect(lines.length, 3);
    expect(lines[0].text, 'Line one');
    expect(lines[0].time, const Duration(seconds: 4, milliseconds: 250));
    expect(lines[1].text, 'Line two');
    expect(lines[1].time, const Duration(seconds: 12, milliseconds: 500));
    expect(lines[2].text, 'Line three');
    expect(lines[2].time, const Duration(minutes: 1, seconds: 2));
  });

  test('LyricsService uses Spotify Color Lyrics first, then falls back to LRCLIB', () async {
    const track = MusifyTrack(
      id: '3z8h0TU7ReDPLIbEnYhWZb',
      title: 'We Are The People',
      artists: ['Empire Of The Sun'],
      duration: Duration(seconds: 267),
    );

    // 1. Spotify Color Lyrics available
    final spotifyService = LyricsService(
      spotifyApi: _StubSpotifyApi(
        colorLyrics: const {
          'lyrics': {
            'syncType': 'LINE_SYNCED',
            'lines': [
              {'startTimeMs': '15000', 'words': 'We can remember'},
              {'startTimeMs': '18500', 'words': 'Swimming in December'},
            ],
          },
        },
      ),
    );
    final spLyrics = await spotifyService.getLyricsForTrack(track);
    expect(spLyrics, isNotNull);
    expect(spLyrics!.sourceLabel, 'Spotify');
    expect(spLyrics.isSynced, isTrue);
    expect(spLyrics.lines.first.text, 'We can remember');

    // 2. Spotify returns null -> falls back to LRCLIB synced lyrics
    final mockHttp = MockClient((req) async {
      if (req.url.host == 'lrclib.net' && req.url.path == '/api/get') {
        return http.Response(
          jsonEncode({
            'trackName': 'We Are The People',
            'artistName': 'Empire Of The Sun',
            'duration': 267,
            'syncedLyrics': '[00:15.00] We can remember\n[00:18.50] Swimming in December',
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });
    final lrcService = LyricsService(
      spotifyApi: _StubSpotifyApi(colorLyrics: null),
      httpClient: mockHttp,
    );
    final lrcLyrics = await lrcService.getLyricsForTrack(track);
    expect(lrcLyrics, isNotNull);
    expect(lrcLyrics!.sourceLabel, 'LRCLIB');
    expect(lrcLyrics.isSynced, isTrue);
    expect(lrcLyrics.lines.length, 2);
  });

  test('SpotifyApiService.createPlaylist uses spclient playlist/v2 on Web Player sessions', () async {
    final calls = <String>[];
    Map<String, dynamic>? rootlistPayload;
    final mockHttp = MockClient((req) async {
      calls.add('${req.method} ${req.url.host}${req.url.path}');
      if (req.url.host == 'spclient.wg.spotify.com' &&
          req.url.path == '/playlist/v2/playlist') {
        return http.Response(
          jsonEncode({'uri': 'spotify:playlist:abc123newpl'}),
          200,
        );
      }
      if (req.url.host == 'spclient.wg.spotify.com' &&
          req.url.path.endsWith('/rootlist/changes')) {
        rootlistPayload = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'revision': 'rev_1'}), 200);
      }
      return http.Response('Forbidden', 403);
    });

    final api = SpotifyApiService(
      auth: SpotifyAuthService(),
      webSession: _StubWebSession(),
      httpClient: mockHttp,
    );

    final created = await api.createPlaylist(
      userId: 'user_xyz',
      name: 'Night Drive',
      description: 'Synced playlist',
    );
    expect(created.id, 'abc123newpl');
    expect(created.name, 'Night Drive');
    expect(created.isOwnedByCurrentUser, isTrue);
    expect(
      calls,
      contains('POST spclient.wg.spotify.com/playlist/v2/playlist'),
    );
    expect(
      calls,
      contains('POST spclient.wg.spotify.com/playlist/v2/user/user_xyz/rootlist/changes'),
    );
    expect(rootlistPayload, isNotNull);
    expect(rootlistPayload!.containsKey('info'), isFalse);
    final delta0 = (rootlistPayload!['deltas'] as List).first as Map<String, dynamic>;
    expect((delta0['info'] as Map)['source'], {'client': 'WEBPLAYER'});
  });

  test('getPlaylistTracks returns empty list for 0-track playlist without hitting REST 429', () async {
    var restCalls = 0;
    final mockHttp = MockClient((req) async {
      restCalls++;
      return http.Response('{"error":{"status":429,"message":"API rate limit exceeded"}}', 429);
    });

    final api = SpotifyApiService(
      auth: SpotifyAuthService(),
      webSession: _EmptyPlaylistWebSession(),
      httpClient: mockHttp,
    );

    final tracks = await api.getPlaylistTracks('empty_pl_123');
    expect(tracks, isEmpty);
    expect(restCalls, 0);
  });

  test('resolveSpotifyTrackUri matches direct-stream track via Pathfinder searchDesktop without REST 429', () async {
    var restCalls = 0;
    final mockHttp = MockClient((req) async {
      restCalls++;
      return http.Response('{"error":{"status":429,"message":"rate limit"}}', 429);
    });

    final api = SpotifyApiService(
      auth: SpotifyAuthService(),
      webSession: _SearchPathfinderWebSession(),
      httpClient: mockHttp,
    );

    const directRjTrack = MusifyTrack(
      id: 'radioJavan:12345',
      title: 'Tolou Kon',
      artists: ['Ebi'],
      duration: Duration(minutes: 5, seconds: 25),
    );

    final uri = await api.resolveSpotifyTrackUri(directRjTrack);
    expect(uri, 'spotify:track:4TolouKonSpotifyId1234');
    expect(restCalls, 0);
  });

  test('getArtistOverview parses Pathfinder queryArtistOverview topTracks and albums without REST 429', () async {
    var restCalls = 0;
    final mockHttp = MockClient((req) async {
      restCalls++;
      return http.Response('{"error":{"status":429}}', 429);
    });

    final api = SpotifyApiService(
      auth: SpotifyAuthService(),
      webSession: _ArtistOverviewWebSession(),
      httpClient: mockHttp,
    );

    final overview = await api.getArtistOverview(
      const MusifyArtist(id: 'artist_ebi', name: 'Ebi'),
    );
    expect(overview.artist.name, 'Ebi');
    expect(overview.monthlyListeners, 1250000);
    expect(overview.topTracks.length, 1);
    expect(overview.topTracks.first.title, 'Tolou Kon');
    expect(overview.albums.length, 1);
    expect(overview.albums.first.name, 'Tolou Kon Album');
    expect(restCalls, 0);
  });
}

class _ArtistOverviewWebSession extends _StubWebSession {
  @override
  Future<Map<String, dynamic>?> pathfinderQuery(
    String operationName,
    Map<String, dynamic> variables, {
    bool allowAnonymous = true,
    bool retryOnHashError = true,
  }) async {
    if (operationName == 'queryArtistOverview') {
      return {
        'data': {
          'artistUnion': {
            '__typename': 'Artist',
            'profile': {'name': 'Ebi'},
            'stats': {'monthlyListeners': 1250000, 'followers': 800000},
            'visuals': {
              'avatarImage': {
                'sources': [
                  {'url': 'https://i.scdn.co/image/ebi_avatar'},
                ],
              },
            },
            'discography': {
              'topTracks': {
                'items': [
                  {
                    'track': {
                      'uri': 'spotify:track:4TolouKonSpotifyId1234',
                      'name': 'Tolou Kon',
                      'artists': {
                        'items': [
                          {'profile': {'name': 'Ebi'}},
                        ],
                      },
                      'duration': {'totalMilliseconds': 325000},
                    },
                  },
                ],
              },
              'albums': {
                'items': [
                  {
                    'releases': {
                      'items': [
                        {
                          'id': 'alb_1',
                          'uri': 'spotify:album:alb_1',
                          'name': 'Tolou Kon Album',
                          'date': {'year': 1999},
                          'tracks': {'totalCount': 8},
                        },
                      ],
                    },
                  },
                ],
              },
            },
          },
        },
      };
    }
    return const {'data': {}};
  }
}

class _SearchPathfinderWebSession extends _StubWebSession {
  @override
  Future<Map<String, dynamic>?> pathfinderQuery(
    String operationName,
    Map<String, dynamic> variables, {
    bool allowAnonymous = true,
    bool retryOnHashError = true,
  }) async {
    if (operationName == 'searchDesktop') {
      return {
        'data': {
          'searchV2': {
            'tracksV2': {
              'items': [
                {
                  'item': {
                    'data': {
                      '__typename': 'Track',
                      'uri': 'spotify:track:4TolouKonSpotifyId1234',
                      'name': 'Tolou Kon',
                      'artists': {
                        'items': [
                          {'profile': {'name': 'Ebi'}},
                        ],
                      },
                      'duration': {'totalMilliseconds': 325000},
                    },
                  },
                },
              ],
            },
          },
        },
      };
    }
    return const {'data': {}};
  }
}

class _EmptyPlaylistWebSession extends _StubWebSession {
  @override
  Future<Map<String, dynamic>?> pathfinderQuery(
    String operationName,
    Map<String, dynamic> variables, {
    bool allowAnonymous = true,
    bool retryOnHashError = true,
  }) async {
    if (operationName == 'fetchPlaylist') {
      return {
        'data': {
          'playlistV2': {
            '__typename': 'Playlist',
            'content': {
              'totalCount': 0,
              'items': <dynamic>[],
            },
          },
        },
      };
    }
    return const {'data': {}};
  }
}
