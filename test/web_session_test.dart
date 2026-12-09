import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musify/services/spotify/spotify_web_session_service.dart';
import 'package:musify/services/storage/app_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await AppStorageService.instance.clearSpotifySession();
  });

  test('SpotifyWebSessionService generates deterministic TOTP and decodes XOR secret', () {
    final secret =
        SpotifyWebSessionService.decodeXorSecret(r',7/*F("rLJ2oxaKL^f+E1xvP@N');
    final code1 = SpotifyWebSessionService.generateTotp(1796639299000, secret);
    final code2 = SpotifyWebSessionService.generateTotp(1796639299000, secret);
    expect(code1.length, 6);
    expect(code1, code2);
  });

  test('SpotifyWebSessionService accepts pasted /api/token JSON without Developer Client ID', () async {
    final mockHttp = MockClient((req) async {
      if (req.url.host == 'clienttoken.spotify.com') {
        return http.Response(
          jsonEncode({
            'granted_token': {
              'token': 'ct_mock_123',
              'expires_after_seconds': 3600,
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final service = SpotifyWebSessionService(httpClient: mockHttp);
    final tokens = await service.signInWithManualInput(
      jsonEncode({
        'accessToken': 'BQA_free_web_token_123456',
        'clientId': 'd8a5ed958d274c2e8ee717e6a4b0971d',
        'isAnonymous': false,
        'accessTokenExpirationTimestampMs':
            DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
      }),
    );

    expect(tokens.isAnonymous, isFalse);
    expect(tokens.accessToken, 'BQA_free_web_token_123456');
    expect(tokens.clientToken, 'ct_mock_123');
  });

  test('SpotifyWebSessionService extracts sp_dc from raw Cookie header and exchanges token', () async {
    String? seenCookie;
    final mockHttp = MockClient((req) async {
      if (req.url.path == '/api/server-time') {
        return http.Response(jsonEncode({'serverTime': 1796639300}), 200);
      }
      if (req.url.path == '/api/token') {
        seenCookie = req.headers['Cookie'];
        return http.Response(
          jsonEncode({
            'accessToken': 'BQA_cookie_exchanged_token',
            'clientId': 'd8a5ed958d274c2e8ee717e6a4b0971d',
            'isAnonymous': false,
            'accessTokenExpirationTimestampMs': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
          }),
          200,
        );
      }
      if (req.url.host == 'clienttoken.spotify.com') {
        return http.Response(
          jsonEncode({
            'granted_token': {
              'token': 'ct_mock_456',
              'expires_after_seconds': 3600,
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final service = SpotifyWebSessionService(httpClient: mockHttp);
    final tokens = await service.signInWithManualInput(
      'sp_t=abc; sp_dc=AQD_free_user_cookie_value_1234567890; sp_landing=xyz',
    );

    expect(seenCookie, 'sp_dc=AQD_free_user_cookie_value_1234567890');
    expect(tokens.accessToken, 'BQA_cookie_exchanged_token');
    expect(tokens.clientToken, 'ct_mock_456');
  });
}
