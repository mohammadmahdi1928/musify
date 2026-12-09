import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../storage/app_storage_service.dart';

class SpotifyAuthException implements Exception {
  SpotifyAuthException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SpotifyPendingAuth {
  SpotifyPendingAuth({
    required this.clientId,
    required this.redirectUri,
    required this.codeVerifier,
    required this.state,
    required this.authorizeUrl,
  });

  final String clientId;
  final String redirectUri;
  final String codeVerifier;
  final String state;
  final Uri authorizeUrl;
}

class SpotifyAuthService {
  SpotifyAuthService({
    AppStorageService? storage,
    http.Client? httpClient,
  })  : _storage = storage ?? AppStorageService.instance,
        _http = httpClient ?? http.Client();

  static const int desktopCallbackPort = 43821;
  static const String desktopRedirectUri =
      'http://127.0.0.1:$desktopCallbackPort/callback';
  static const String mobileRedirectUri = 'musify://callback';

  static const List<String> scopes = [
    'user-read-private',
    'user-read-email',
    'user-read-recently-played',
    'user-top-read',
    'user-library-read',
    'user-library-modify',
    'playlist-read-private',
    'playlist-read-collaborative',
    'playlist-modify-public',
    'playlist-modify-private',
    'user-follow-read',
    'user-read-playback-state',
    'user-modify-playback-state',
    'user-read-currently-playing',
  ];

  final AppStorageService _storage;
  final http.Client _http;
  Completer<String?>? _refreshLock;

  static bool get isDesktop {
    if (kIsWeb) return false;
    return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  }

  String get defaultRedirectUri =>
      isDesktop ? desktopRedirectUri : mobileRedirectUri;

  SpotifyPendingAuth preparePkceAuth({
    required String clientId,
    String? customRedirectUri,
  }) {
    final verifier = _generateCodeVerifier();
    final challenge = _codeChallenge(verifier);
    final state = _generateRandomString(24);
    final redirectUri = customRedirectUri ?? defaultRedirectUri;

    final authorizeUrl = Uri.https('accounts.spotify.com', '/authorize', {
      'client_id': clientId.trim(),
      'response_type': 'code',
      'redirect_uri': redirectUri,
      'code_challenge_method': 'S256',
      'code_challenge': challenge,
      'state': state,
      'scope': scopes.join(' '),
      'show_dialog': 'true',
    });

    return SpotifyPendingAuth(
      clientId: clientId.trim(),
      redirectUri: redirectUri,
      codeVerifier: verifier,
      state: state,
      authorizeUrl: authorizeUrl,
    );
  }

  Future<void> authenticateWithPkce({
    required String clientId,
    void Function(SpotifyPendingAuth pending)? onPendingAuthCreated,
  }) async {
    final trimmedId = clientId.trim();
    if (trimmedId.isEmpty) {
      throw SpotifyAuthException('Spotify Client ID cannot be empty.');
    }
    await _storage.saveClientId(trimmedId);

    final pending = preparePkceAuth(clientId: trimmedId);
    onPendingAuthCreated?.call(pending);

    if (isDesktop) {
      await _authenticateDesktopLoopback(pending);
      return;
    }
    await _authenticateMobileDeepLink(pending);
  }

  Future<void> _authenticateDesktopLoopback(SpotifyPendingAuth pending) async {
    HttpServer? server;
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        desktopCallbackPort,
        shared: true,
      );
    } on SocketException catch (e) {
      throw SpotifyAuthException(
        'Could not bind local callback port $desktopCallbackPort: ${e.message}',
      );
    }

    try {
      final launched = await launchUrl(
        pending.authorizeUrl,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw SpotifyAuthException(
          'Unable to open browser for Spotify sign-in. Copy the auth URL from Settings.',
        );
      }

      Uri? callbackUri;
      await for (final request in server.timeout(const Duration(minutes: 4))) {
        if (request.uri.path == '/callback') {
          callbackUri = request.uri;
          final error = callbackUri.queryParameters['error'];
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.html
            ..write(_callbackHtml(success: error == null, error: error));
          await request.response.close();
          break;
        } else {
          request.response
            ..statusCode = HttpStatus.notFound
            ..write('Not found');
          await request.response.close();
        }
      }

      if (callbackUri == null) {
        throw SpotifyAuthException('Spotify authorization timed out.');
      }

      await completeAuthFromCallbackUri(callbackUri, pending);
    } on TimeoutException {
      throw SpotifyAuthException(
        'Spotify sign-in timed out after 4 minutes. Please try again.',
      );
    } finally {
      await server.close(force: true);
    }
  }

  Future<void> _authenticateMobileDeepLink(SpotifyPendingAuth pending) async {
    final appLinks = AppLinks();
    final completer = Completer<Uri>();
    late final StreamSubscription<Uri> sub;

    sub = appLinks.uriLinkStream.listen((uri) {
      if (uri.scheme == 'musify' && uri.host == 'callback') {
        if (!completer.isCompleted) {
          completer.complete(uri);
        }
      }
    });

    try {
      final launched = await launchUrl(
        pending.authorizeUrl,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw SpotifyAuthException(
          'Unable to open browser for Spotify login.',
        );
      }

      final uri = await completer.future.timeout(const Duration(minutes: 4));
      await completeAuthFromCallbackUri(uri, pending);
    } on TimeoutException {
      throw SpotifyAuthException(
        'Waiting for musify://callback timed out. You can paste the callback URL manually in Settings.',
      );
    } finally {
      await sub.cancel();
    }
  }

  Future<void> completeAuthFromCallbackUri(
    Uri callbackUri,
    SpotifyPendingAuth pending,
  ) async {
    final error = callbackUri.queryParameters['error'];
    if (error != null && error.isNotEmpty) {
      throw SpotifyAuthException('Spotify denied access: $error');
    }

    final returnedState = callbackUri.queryParameters['state'];
    if (returnedState != pending.state) {
      throw SpotifyAuthException('OAuth state mismatch. Please retry login.');
    }

    final code = callbackUri.queryParameters['code'];
    if (code == null || code.isEmpty) {
      throw SpotifyAuthException('Missing authorization code in callback.');
    }

    await _exchangeCodeForToken(
      clientId: pending.clientId,
      code: code,
      redirectUri: pending.redirectUri,
      codeVerifier: pending.codeVerifier,
    );
  }

  Future<void> _exchangeCodeForToken({
    required String clientId,
    required String code,
    required String redirectUri,
    required String codeVerifier,
  }) async {
    final resp = await _http
        .post(
          Uri.https('accounts.spotify.com', '/api/token'),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {
            'client_id': clientId,
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirectUri,
            'code_verifier': codeVerifier,
          },
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode != 200) {
      throw SpotifyAuthException(
        'Token exchange failed (${resp.statusCode}): ${_extractSpotifyError(resp.body)}',
      );
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final accessToken = data['access_token']?.toString() ?? '';
    final refreshToken = data['refresh_token']?.toString();
    final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 3600;

    if (accessToken.isEmpty) {
      throw SpotifyAuthException('Spotify returned an empty access token.');
    }

    await _storage.saveSpotifyTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
    );
  }

  Future<String?> getValidAccessToken({bool forceRefresh = false}) async {
    final token = await _storage.getAccessToken();
    final expiry = await _storage.getTokenExpiry();
    if (token == null || token.isEmpty) return null;

    final nearExpiry = expiry == null ||
        DateTime.now().isAfter(expiry.subtract(const Duration(seconds: 90)));

    if (!forceRefresh && !nearExpiry) {
      return token;
    }

    return refreshAccessToken();
  }

  Future<String?> refreshAccessToken() async {
    if (_refreshLock != null) {
      return _refreshLock!.future;
    }
    _refreshLock = Completer<String?>();
    try {
      final refreshToken = await _storage.getRefreshToken();
      final clientId = await _storage.getClientId();
      if (refreshToken == null ||
          refreshToken.isEmpty ||
          clientId == null ||
          clientId.isEmpty) {
        _refreshLock!.complete(null);
        return null;
      }

      final resp = await _http
          .post(
            Uri.https('accounts.spotify.com', '/api/token'),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {
              'grant_type': 'refresh_token',
              'refresh_token': refreshToken,
              'client_id': clientId,
            },
          )
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode != 200) {
        if (resp.statusCode == 400 || resp.statusCode == 401) {
          await _storage.clearSpotifySession();
        }
        _refreshLock!.complete(null);
        return null;
      }

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final newAccess = data['access_token']?.toString() ?? '';
      final newRefresh = data['refresh_token']?.toString();
      final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 3600;
      if (newAccess.isEmpty) {
        _refreshLock!.complete(null);
        return null;
      }

      await _storage.saveSpotifyTokens(
        accessToken: newAccess,
        refreshToken: newRefresh,
        expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
      );
      _refreshLock!.complete(newAccess);
      return newAccess;
    } catch (_) {
      _refreshLock!.complete(null);
      return null;
    } finally {
      _refreshLock = null;
    }
  }

  Future<void> signOut() => _storage.clearSpotifySession();

  String _generateCodeVerifier() => _generateRandomString(64);

  String _generateRandomString(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final rnd = Random.secure();
    return List.generate(length, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  String _codeChallenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  String _extractSpotifyError(String body) {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      return (json['error_description'] ?? json['error'] ?? body).toString();
    } catch (_) {
      return body;
    }
  }

  String _callbackHtml({required bool success, String? error}) {
    final title = success ? 'Connected to Musify' : 'Spotify Sign-In Failed';
    final detail = success
        ? 'Your Spotify account is now linked. You can close this tab and return to Musify.'
        : 'Spotify returned an error: ${error ?? "unknown"}. Return to Musify to try again.';
    return '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <title>$title</title>
  <style>
    body { font-family: system-ui, sans-serif; background: #111312; color: #ECEEEC; display: grid; place-items: center; min-height: 100vh; margin: 0; }
    .card { background: #1A1E1C; border: 1px solid #2D3530; border-radius: 16px; padding: 32px; max-width: 420px; text-align: center; }
    h1 { color: #2FD17E; margin: 0 0 12px; font-size: 22px; }
    p { color: #B5BEB7; line-height: 1.5; margin: 0; }
  </style>
</head>
<body>
  <div class="card">
    <h1>$title</h1>
    <p>$detail</p>
  </div>
</body>
</html>
''';
  }
}
