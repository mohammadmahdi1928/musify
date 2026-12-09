import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/services/spotify/spotify_api_service.dart';
import 'package:musify/services/spotify/spotify_auth_service.dart';
import 'package:musify/services/spotify/spotify_web_session_service.dart';
import 'package:musify/services/storage/app_storage_service.dart';
import 'package:musify/services/storage/taste_profile_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppStorageService.instance.saveSpDcCookie('fake_sp_dc_cookie_val');
    await AppStorageService.instance.saveWebSession(
      accessToken: 'web_tok_123',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      clientId: 'd8a5ed958d274c2e8ee717e6a4b0971d',
    );
  });

  test('getSavedTracks parses Pathfinder fetchLibraryTracks _uri and setTrackSaved uses addToLibrary without hitting REST 429', () async {
    final opsCalled = <String>[];
    final restCalls = <String>[];

    final mockHttp = MockClient((req) async {
      if (req.url.host == 'clienttoken.spotify.com') {
        return http.Response(
          jsonEncode({'granted_token': {'token': 'ct_tok_1'}}),
          200,
        );
      }
      if (req.url.host == 'api-partner.spotify.com' &&
          req.url.path == '/pathfinder/v2/query') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final op = body['operationName'].toString();
        opsCalled.add(op);

        if (op == 'fetchLibraryTracks') {
          return http.Response(
            jsonEncode({
              'data': {
                'me': {
                  'library': {
                    'tracks': {
                      'totalLength': 1,
                      'items': [
                        {
                          'track': {
                            '_uri': 'spotify:track:4uLU6hMCjMI75M1A2tKUQC',
                            'data': {
                              'name': 'Never Gonna Give You Up',
                              'artists': {
                                'items': [
                                  {
                                    'profile': {'name': 'Rick Astley'},
                                  },
                                ],
                              },
                              'albumOfTrack': {
                                'name': 'Whenever You Need Somebody',
                                'uri': 'spotify:album:123456',
                                'coverArt': {
                                  'sources': [
                                    {'url': 'https://i.scdn.co/image/rick'},
                                  ],
                                },
                              },
                              'duration': {'totalMilliseconds': 213573},
                            },
                          },
                        },
                      ],
                    },
                  },
                },
              },
            }),
            200,
          );
        }

        if (op == 'addToLibrary' || op == 'areEntitiesInLibrary') {
          return http.Response(
            jsonEncode({
              'data': {
                'lookup': [
                  {
                    'data': {'saved': true},
                  },
                ],
              },
            }),
            200,
          );
        }
      }

      if (req.url.host == 'api.spotify.com') {
        restCalls.add('${req.method} ${req.url.path}');
        return http.Response('{"error":{"status":429}}', 429);
      }

      return http.Response('{}', 200);
    });

    final webSession = SpotifyWebSessionService(httpClient: mockHttp);
    final api = SpotifyApiService(
      auth: SpotifyAuthService(httpClient: mockHttp),
      webSession: webSession,
      httpClient: mockHttp,
    );

    final liked = await api.getSavedTracks(limit: 50);
    expect(liked.length, 1);
    expect(liked.first.id, '4uLU6hMCjMI75M1A2tKUQC');
    expect(liked.first.title, 'Never Gonna Give You Up');
    expect(liked.first.artists.first, 'Rick Astley');

    final isSaved = await api.checkSavedTrack('4uLU6hMCjMI75M1A2tKUQC');
    expect(isSaved, isTrue);

    await api.setTrackSaved('4uLU6hMCjMI75M1A2tKUQC', saved: true);
    expect(opsCalled, containsAll(['fetchLibraryTracks', 'areEntitiesInLibrary', 'addToLibrary']));
    expect(restCalls, isEmpty);
  });

  test('TasteProfileService records listens and aggregates top tracks and artists', () async {
    final taste = TasteProfileService();
    const t1 = MusifyTrack(
      id: '3n3Ppam7vgaVa1iaRUc9Lp',
      title: 'Mr. Brightside',
      artists: ['The Killers'],
      duration: Duration(minutes: 3, seconds: 42),
      spotifyUri: 'spotify:track:3n3Ppam7vgaVa1iaRUc9Lp',
    );
    const t2 = MusifyTrack(
      id: 'rj_shadmehr_1',
      title: 'Tasvir',
      artists: ['Shadmehr Aghili'],
      duration: Duration(minutes: 3, seconds: 55),
    );

    await taste.recordListen(t1);
    await taste.recordListen(t1);
    await taste.recordListen(t2);

    final topTracks = await taste.getTopListenedTracks();
    final topArtists = await taste.getTopArtists();
    expect(topTracks.first.id, '3n3Ppam7vgaVa1iaRUc9Lp');
    expect(topArtists.first, 'The Killers');
    expect(topArtists, contains('Shadmehr Aghili'));
  });
}
