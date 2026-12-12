import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../storage/app_storage_service.dart';

class SpotifyWebAuthException implements Exception {
  SpotifyWebAuthException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SpotifyWebTokens {
  const SpotifyWebTokens({
    required this.accessToken,
    required this.clientToken,
    required this.clientId,
    required this.isAnonymous,
    required this.expiresAt,
  });

  final String accessToken;
  final String clientToken;
  final String clientId;
  final bool isAnonymous;
  final DateTime expiresAt;
}

class _TotpSecretSpec {
  const _TotpSecretSpec({required this.version, required this.rawSecret});
  final int version;
  final String rawSecret;
}

class SpotifyWebSessionService {
  SpotifyWebSessionService({
    AppStorageService? storage,
    http.Client? httpClient,
  })  : _storage = storage ?? AppStorageService.instance,
        _http = httpClient ?? http.Client();

  final AppStorageService _storage;
  final http.Client _http;

  static const String desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String webClientVersion = '1.2.52.442.g3a7a8858';

  static final List<_TotpSecretSpec> _defaultTotpSecrets = [
    const _TotpSecretSpec(version: 61, rawSecret: r',7/*F("rLJ2oxaKL^f+E1xvP@N'),
    const _TotpSecretSpec(version: 60, rawSecret: r'OmE{ZA.J^":0FG\Uz?[@WW'),
    const _TotpSecretSpec(
      version: 59,
      rawSecret: r'{iOFn;4}<1PFYKPV?5{%u14]M>/V0hDH',
    ),
  ];

  static final Map<String, String> _defaultHashes = {
    'home': 'e8cedfc1aa7cc8bad7a83a3f39456164fbca7eb92dd626640a5910991ec898c0',
    'libraryV3':
        '83c39c86ce0bd2f045ba068154ef1bf7a75483951fa1c7f1bf28a77b9540f38c',
    'fetchLibraryTracks':
        '087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240',
    'addToLibrary':
        '896ebcb47815681340860d121cb5d494e157e2a78d3950385cd54e0393c67148',
    'removeFromLibrary':
        '896ebcb47815681340860d121cb5d494e157e2a78d3950385cd54e0393c67148',
    'areEntitiesInLibrary':
        '134337999233cc6fdd6b1e6dbf94841409f04a946c5c7b744b09ba0dfe5a85ed',
    'addToPlaylist':
        'b907ad6b088d5bf7680fa81198996d58398c2d55dfcdf59fcc959e0be98a418a',
    'fetchEntitiesForRecentlyPlayed':
        'cf5d2e94ffd82788470788ae1f6090cc3e9e774fb8fd383580634c6e6f50f7be',
    'fetchPlaylist':
        '9d10e82a075b6d371a5a8161fc8b1b802ca55971d52bb79d127a0251a432c57e',
    'getAlbum':
        '0b6ce3511e1b02e4a40fa95440f992acbe85080eb308af9194322d708fc1914f',
    'profileAttributes':
        '08ffb4730af3746e04a8301396f20875dbbce10c75243803091a9274eacc8ac0',
    'getTrack':
        'e7b1bf4e95cb3d733d48b442f93006e9712fd504e8b88d7a82e6e3bac9306a6b',
    'queryArtistOverview':
        'eafb1620d783ece118e72fbfede2b0064483e029d3c1aafafa1c2de0e25a89e7',
    'searchDesktop':
        'dd4baf2c2759133c5422531bda654eadd8363589991778e0496abb8b9d9a40bc',
    'searchTracks':
        'b02683192a98dde7966b5e6655a79eeb62713eab703eda9902c932818dd52751',
  };

  List<_TotpSecretSpec>? _scrapedSecrets;
  Map<String, String> _runtimeHashes = Map<String, String>.from(_defaultHashes);
  SpotifyWebTokens? _cachedTokens;
  Completer<SpotifyWebTokens?>? _tokenLock;

  /// Parses raw `sp_dc` cookie, a full Cookie header (`...; sp_dc=...; ...`),
  /// or an `/api/token` JSON string pasted by the user.
  Future<SpotifyWebTokens> signInWithManualInput(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw SpotifyWebAuthException('Paste your sp_dc cookie or session JSON.');
    }

    // Case 1: User pasted /api/token JSON directly
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed) as Map<String, dynamic>;
        final token = decoded['accessToken']?.toString() ?? '';
        final cid = decoded['clientId']?.toString() ??
            'd8a5ed958d274c2e8ee717e6a4b0971d';
        final expMs =
            (decoded['accessTokenExpirationTimestampMs'] as num?)?.toInt();
        final isAnon = (decoded['isAnonymous'] as bool?) ?? false;
        if (token.isEmpty || isAnon) {
          throw SpotifyWebAuthException(
            'That JSON does not contain a signed-in Spotify accessToken.',
          );
        }
        final expiresAt = expMs != null
            ? DateTime.fromMillisecondsSinceEpoch(expMs)
            : DateTime.now().add(const Duration(minutes: 50));
        await _storage.saveWebSession(
          accessToken: token,
          expiresAt: expiresAt,
          clientId: cid,
        );
        final ct = await _ensureClientToken(cid);
        final tokens = SpotifyWebTokens(
          accessToken: token,
          clientToken: ct,
          clientId: cid,
          isAnonymous: false,
          expiresAt: expiresAt,
        );
        _cachedTokens = tokens;
        return tokens;
      } catch (e) {
        if (e is SpotifyWebAuthException) rethrow;
      }
    }

    // Case 2: Cookie string or raw sp_dc value
    var spDc = trimmed;
    final match = RegExp(r'(?:^|;\s*)sp_dc=([^;\s]+)').firstMatch(trimmed);
    if (match != null) {
      spDc = match.group(1)!.trim();
    }
    spDc = spDc.replaceAll('"', '').trim();
    if (spDc.length < 20) {
      throw SpotifyWebAuthException(
        'That does not look like a valid sp_dc cookie value.',
      );
    }

    await _storage.saveSpDcCookie(spDc);
    _cachedTokens = null;
    final tokens = await getTokens(forceRefresh: true, allowAnonymous: false);
    if (tokens == null || tokens.isAnonymous) {
      await _storage.saveSpDcCookie(null);
      throw SpotifyWebAuthException(
        'Spotify rejected the sp_dc cookie or TOTP exchange failed. Try signing in via browser again.',
      );
    }
    return tokens;
  }

  /// Stores a live token captured directly from an in-app WebView session.
  Future<SpotifyWebTokens> completeWebViewTokenCapture({
    required String accessToken,
    required String clientId,
    DateTime? expiresAt,
    String? spDcCookie,
  }) async {
    if (spDcCookie != null && spDcCookie.trim().isNotEmpty) {
      await _storage.saveSpDcCookie(spDcCookie.trim());
    }
    final exp = expiresAt ?? DateTime.now().add(const Duration(minutes: 50));
    await _storage.saveWebSession(
      accessToken: accessToken,
      expiresAt: exp,
      clientId: clientId,
    );
    final ct = await _ensureClientToken(clientId);
    final tokens = SpotifyWebTokens(
      accessToken: accessToken,
      clientToken: ct,
      clientId: clientId,
      isAnonymous: false,
      expiresAt: exp,
    );
    _cachedTokens = tokens;
    return tokens;
  }

  /// Desktop (Windows/macOS/Linux): launches Edge or Chrome in app-mode with
  /// local CDP debugging so the user signs into their normal FREE Spotify
  /// account in a clean popup window, and Musify automatically reads the
  /// HttpOnly `sp_dc` cookie without requiring DevTools, Client ID, or Premium.
  Future<SpotifyWebTokens> signInViaDesktopBrowser({
    Duration timeout = const Duration(minutes: 4),
  }) async {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      throw SpotifyWebAuthException(
        'Desktop browser capture is only supported on Windows, Linux, and macOS.',
      );
    }

    final browserPath = _findChromiumBinary();
    if (browserPath == null) {
      throw SpotifyWebAuthException(
        'Could not find Microsoft Edge or Google Chrome on this computer. Use the sp_dc cookie option below.',
      );
    }

    // Pick a fresh ephemeral local port so stale browser processes never collide.
    final probeSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final debugPort = probeSocket.port;
    await probeSocket.close();

    final tempProfileDir = await Directory.systemTemp.createTemp('musify_sp_auth_');
    Process? process;

    try {
      process = await Process.start(
        browserPath,
        [
          '--remote-debugging-port=$debugPort',
          '--user-data-dir=${tempProfileDir.path}',
          '--no-first-run',
          '--no-default-browser-check',
          '--disable-sync',
          '--disable-extensions',
          '--window-size=540,760',
          '--new-window',
          'https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F',
        ],
      );
      // CRITICAL on Windows: drain stdout/stderr so the OS pipe buffer never
      // fills up and deadlocks Chromium/Edge into a blank frozen window.
      unawaited(process.stdout.drain<void>().catchError((_) {}));
      unawaited(process.stderr.drain<void>().catchError((_) {}));

      final deadline = DateTime.now().add(timeout);
      String? capturedSpDc;

      while (DateTime.now().isBefore(deadline)) {
        if (await _hasProcessExited(process)) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 1000));
        capturedSpDc = await _tryReadSpDcFromCdp(debugPort);
        if (capturedSpDc != null && capturedSpDc.isNotEmpty) {
          break;
        }
      }

      if (capturedSpDc == null || capturedSpDc.isEmpty) {
        throw SpotifyWebAuthException(
          'Spotify login window closed before sign-in completed. Please try again or paste sp_dc manually.',
        );
      }

      return await signInWithManualInput(capturedSpDc);
    } finally {
      try {
        process?.kill();
      } catch (_) {}
      try {
        if (await tempProfileDir.exists()) {
          await tempProfileDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  Future<bool> _hasProcessExited(Process process) async {
    try {
      await process.exitCode.timeout(const Duration(milliseconds: 20));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  String? _findChromiumBinary() {
    if (Platform.isWindows) {
      final candidates = [
        r'C:\Program Files\Google\Chrome\Application\chrome.exe',
        r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',
        '${Platform.environment['LOCALAPPDATA'] ?? ''}\\Google\\Chrome\\Application\\chrome.exe',
        r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
        r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
      ];
      for (final path in candidates) {
        if (path.isNotEmpty && File(path).existsSync()) {
          return path;
        }
      }
    } else if (Platform.isMacOS) {
      const candidates = [
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) return path;
      }
    } else if (Platform.isLinux) {
      const candidates = [
        '/usr/bin/google-chrome',
        '/usr/bin/chromium',
        '/usr/bin/chromium-browser',
        '/usr/bin/microsoft-edge',
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) return path;
      }
    }
    return null;
  }

  Future<String?> _tryReadSpDcFromCdp(int port) async {
    try {
      final resp = await _http
          .get(Uri.parse('http://127.0.0.1:$port/json'))
          .timeout(const Duration(seconds: 2));
      if (resp.statusCode != 200) return null;
      final targets = jsonDecode(resp.body) as List;
      String? wsUrl;
      for (final t in targets) {
        if (t is Map<String, dynamic>) {
          final url = t['url']?.toString() ?? '';
          if (url.contains('spotify.com')) {
            wsUrl = t['webSocketDebuggerUrl']?.toString();
            if (wsUrl != null) break;
          }
        }
      }
      if (wsUrl == null || wsUrl.isEmpty) return null;

      final ws = await WebSocket.connect(wsUrl).timeout(
        const Duration(seconds: 3),
      );
      try {
        ws.add(jsonEncode({'id': 1, 'method': 'Network.getAllCookies'}));
        await for (final msg in ws.timeout(const Duration(seconds: 3))) {
          final decoded = jsonDecode(msg.toString()) as Map<String, dynamic>;
          if (decoded['id'] == 1) {
            final cookies =
                ((decoded['result'] as Map?)?['cookies'] as List?) ?? const [];
            for (final c in cookies) {
              if (c is Map<String, dynamic> &&
                  c['name'] == 'sp_dc' &&
                  (c['domain']?.toString().contains('spotify.com') ?? false)) {
                final val = c['value']?.toString();
                if (val != null && val.isNotEmpty) return val;
              }
            }
            break;
          }
        }
      } finally {
        await ws.close();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<SpotifyWebTokens?> getTokens({
    bool forceRefresh = false,
    bool allowAnonymous = true,
  }) async {
    final spDc = await _storage.getSpDcCookie();
    final hasSpDc = spDc != null && spDc.isNotEmpty;

    if (!forceRefresh &&
        _cachedTokens != null &&
        DateTime.now().isBefore(
          _cachedTokens!.expiresAt.subtract(const Duration(seconds: 90)),
        )) {
      if ((!_cachedTokens!.isAnonymous || (!hasSpDc && allowAnonymous))) {
        return _cachedTokens;
      }
    }

    if (!forceRefresh) {
      final stored = await _storage.getWebSession();
      if (stored != null &&
          stored.expiresAt != null &&
          DateTime.now().isBefore(
            stored.expiresAt!.subtract(const Duration(seconds: 90)),
          )) {
        final cid = stored.clientId ?? 'd8a5ed958d274c2e8ee717e6a4b0971d';
        final ct = await _ensureClientToken(cid);
        _cachedTokens = SpotifyWebTokens(
          accessToken: stored.token,
          clientToken: ct,
          clientId: cid,
          isAnonymous: !hasSpDc,
          expiresAt: stored.expiresAt!,
        );
        if (!_cachedTokens!.isAnonymous || (!hasSpDc && allowAnonymous)) {
          return _cachedTokens;
        }
      }
    }

    if (_tokenLock != null) {
      return _tokenLock!.future;
    }
    _tokenLock = Completer<SpotifyWebTokens?>();

    try {
      final spDc = await _storage.getSpDcCookie();
      if ((spDc == null || spDc.isEmpty) && !allowAnonymous) {
        _tokenLock!.complete(null);
        return null;
      }

      var result = await _fetchWebToken(spDc: spDc);
      if (result == null) {
        // Refresh TOTP secrets dynamically from live web-player bundle and retry.
        await refreshWebPlayerConstants();
        result = await _fetchWebToken(spDc: spDc);
      }

      _cachedTokens = result;
      if (result != null && !result.isAnonymous) {
        await _storage.saveWebSession(
          accessToken: result.accessToken,
          expiresAt: result.expiresAt,
          clientId: result.clientId,
        );
      }
      _tokenLock!.complete(result);
      return result;
    } catch (_) {
      _tokenLock!.complete(null);
      return null;
    } finally {
      _tokenLock = null;
    }
  }

  Future<SpotifyWebTokens?> _fetchWebToken({String? spDc}) async {
    try {
      final timeResp = await _http
          .get(
            Uri.https('open.spotify.com', '/api/server-time'),
            headers: {'User-Agent': desktopUserAgent},
          )
          .timeout(const Duration(seconds: 8));
      if (timeResp.statusCode != 200) return null;
      final serverTimeSec =
          ((jsonDecode(timeResp.body) as Map)['serverTime'] as num?)?.toInt();
      if (serverTimeSec == null) return null;

      final clientMs = DateTime.now().millisecondsSinceEpoch;
      final serverMs = serverTimeSec * 1000;
      final secrets = _scrapedSecrets ?? _defaultTotpSecrets;

      for (final spec in secrets) {
        final secretBytes = decodeXorSecret(spec.rawSecret);
        final totpClient = generateTotp(clientMs, secretBytes);
        final totpServer = generateTotp(serverMs, secretBytes);

        final uri = Uri.https('open.spotify.com', '/api/token', {
          'reason': spDc != null && spDc.isNotEmpty ? 'transport' : 'init',
          'productType': 'web-player',
          'totp': totpClient,
          'totpServer': totpServer,
          'totpVer': '${spec.version}',
        });

        final headers = <String, String>{
          'User-Agent': desktopUserAgent,
          'Origin': 'https://open.spotify.com',
          'Referer': 'https://open.spotify.com/',
          if (spDc != null && spDc.isNotEmpty) 'Cookie': 'sp_dc=${spDc.trim()}',
        };

        final resp = await _http
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode != 200) continue;

        final json = jsonDecode(resp.body) as Map<String, dynamic>;
        final accessToken = json['accessToken']?.toString() ?? '';
        final clientId = json['clientId']?.toString() ??
            'd8a5ed958d274c2e8ee717e6a4b0971d';
        final isAnon = (json['isAnonymous'] as bool?) ?? true;
        final expMs =
            (json['accessTokenExpirationTimestampMs'] as num?)?.toInt();
        if (accessToken.isEmpty) continue;

        final ct = await _ensureClientToken(clientId);
        return SpotifyWebTokens(
          accessToken: accessToken,
          clientToken: ct,
          clientId: clientId,
          isAnonymous: isAnon,
          expiresAt: expMs != null
              ? DateTime.fromMillisecondsSinceEpoch(expMs)
              : DateTime.now().add(const Duration(minutes: 45)),
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String> _ensureClientToken(String clientId) async {
    final cached = await _storage.getValidClientToken();
    if (cached != null) return cached;

    try {
      final resp = await _http
          .post(
            Uri.https('clienttoken.spotify.com', '/v1/clienttoken'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'User-Agent': desktopUserAgent,
            },
            body: jsonEncode({
              'client_data': {
                'client_version': webClientVersion,
                'client_id': clientId,
                'js_sdk_data': {
                  'device_brand': 'unknown',
                  'device_model': 'unknown',
                  'os': 'windows',
                  'os_version': 'NT 10.0',
                  'device_id': 'musify-web-client-01',
                  'device_type': 'computer',
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final granted = data['granted_token'] as Map<String, dynamic>?;
        final token = granted?['token']?.toString() ?? '';
        final ttl = (granted?['expires_after_seconds'] as num?)?.toInt() ?? 3600;
        if (token.isNotEmpty) {
          await _storage.saveClientToken(
            token,
            DateTime.now().add(Duration(seconds: ttl)),
          );
          return token;
        }
      }
    } catch (_) {}
    return '';
  }

  Future<Map<String, dynamic>?> pathfinderQuery(
    String operationName,
    Map<String, dynamic> variables, {
    bool allowAnonymous = true,
    bool retryOnHashError = true,
  }) async {
    final tokens = await getTokens(allowAnonymous: allowAnonymous);
    if (tokens == null) return null;

    final hash = _runtimeHashes[operationName] ?? _defaultHashes[operationName];
    if (hash == null || hash.isEmpty) return null;

    final resp = await _http
        .post(
          Uri.https('api-partner.spotify.com', '/pathfinder/v2/query'),
          headers: {
            'Authorization': 'Bearer ${tokens.accessToken}',
            if (tokens.clientToken.isNotEmpty)
              'client-token': tokens.clientToken,
            'Content-Type': 'application/json',
            'app-platform': 'WebPlayer',
            'User-Agent': desktopUserAgent,
            'Origin': 'https://open.spotify.com',
            'Referer': 'https://open.spotify.com/',
          },
          body: jsonEncode({
            'operationName': operationName,
            'variables': variables,
            'extensions': {
              'persistedQuery': {
                'version': 1,
                'sha256Hash': hash,
              },
            },
          }),
        )
        .timeout(const Duration(seconds: 12));

    if (resp.statusCode == 401) {
      final refreshed = await getTokens(
        forceRefresh: true,
        allowAnonymous: allowAnonymous,
      );
      if (refreshed != null && retryOnHashError) {
        return pathfinderQuery(
          operationName,
          variables,
          allowAnonymous: allowAnonymous,
          retryOnHashError: false,
        );
      }
      return null;
    }

    if ((resp.statusCode == 400 || resp.statusCode == 412) && retryOnHashError) {
      if (resp.body.contains('PersistedQueryNotFound')) {
        await refreshWebPlayerConstants();
        return pathfinderQuery(
          operationName,
          variables,
          allowAnonymous: allowAnonymous,
          retryOnHashError: false,
        );
      }
    }

    if (resp.statusCode != 200) return null;
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  /// Dynamically scrapes the latest TOTP secret array & GraphQL hashes
  /// from Spotify's active web-player JS bundle on open.spotify.com.
  Future<void> refreshWebPlayerConstants() async {
    try {
      final homeResp = await _http
          .get(
            Uri.https('open.spotify.com', '/'),
            headers: {'User-Agent': desktopUserAgent},
          )
          .timeout(const Duration(seconds: 10));
      if (homeResp.statusCode != 200) return;

      final bundleMatch = RegExp(
        r'https://open\.spotifycdn\.com/cdn/build/web-player/web-player\.[a-f0-9]+\.js',
      ).firstMatch(homeResp.body);
      if (bundleMatch == null) return;

      final jsResp = await _http
          .get(
            Uri.parse(bundleMatch.group(0)!),
            headers: {'User-Agent': desktopUserAgent},
          )
          .timeout(const Duration(seconds: 15));
      if (jsResp.statusCode != 200) return;
      final js = jsResp.body;

      // Update persisted GraphQL query and mutation hashes
      final updatedHashes = Map<String, String>.from(_runtimeHashes);
      for (final m in RegExp(
        r'\("([a-zA-Z0-9_]+)","(?:query|mutation)","([a-f0-9]{64})"',
      ).allMatches(js)) {
        updatedHashes[m.group(1)!] = m.group(2)!;
      }

      // Also inspect the lazy search routes chunk for searchDesktop/searchTracks hashes.
      final searchChunkId =
          RegExp(r'(\d+):"xpui-routes-search"').firstMatch(js)?.group(1);
      if (searchChunkId != null) {
        final chunkHash =
            RegExp('$searchChunkId:"([a-f0-9]{8})"').firstMatch(js)?.group(1);
        if (chunkHash != null) {
          try {
            final chunkResp = await _http
                .get(
                  Uri.parse(
                    'https://open.spotifycdn.com/cdn/build/web-player/xpui-routes-search.$chunkHash.js',
                  ),
                  headers: {'User-Agent': desktopUserAgent},
                )
                .timeout(const Duration(seconds: 10));
            if (chunkResp.statusCode == 200) {
              for (final m in RegExp(
                r'"([a-zA-Z0-9_]*[Ss]earch[a-zA-Z0-9_]*)","query","([a-f0-9]{64})"',
              ).allMatches(chunkResp.body)) {
                updatedHashes[m.group(1)!] = m.group(2)!;
              }
            }
          } catch (_) {}
        }
      }
      _runtimeHashes = updatedHashes;

      // Update TOTP secrets if present
      final totpMatches = RegExp(
        r'''\{secret:(['"])(.*?)\1,version:(\d+)\}''',
      ).allMatches(js);
      final parsedSecrets = <_TotpSecretSpec>[];
      for (final m in totpMatches) {
        final raw = m.group(2)!.replaceAll(r'\\', r'\');
        final ver = int.tryParse(m.group(3)!);
        if (ver != null && raw.isNotEmpty) {
          parsedSecrets.add(_TotpSecretSpec(version: ver, rawSecret: raw));
        }
      }
      if (parsedSecrets.isNotEmpty) {
        _scrapedSecrets = parsedSecrets;
      }
    } catch (_) {}
  }

  static List<int> decodeXorSecret(String raw) {
    final mapped = <int>[];
    for (var i = 0; i < raw.length; i++) {
      mapped.add(raw.codeUnitAt(i) ^ ((i % 33) + 9));
    }
    return utf8.encode(mapped.join());
  }

  static String generateTotp(int timestampMs, List<int> secretBytes) {
    final counter = timestampMs ~/ 30000;
    final counterBytes = Uint8List(8);
    var v = counter;
    for (var i = 7; i >= 0; i--) {
      counterBytes[i] = v & 0xff;
      v >>= 8;
    }
    final digest = Hmac(sha1, secretBytes).convert(counterBytes).bytes;
    final offset = digest[digest.length - 1] & 0x0f;
    final binary = ((digest[offset] & 0x7f) << 24) |
        ((digest[offset + 1] & 0xff) << 16) |
        ((digest[offset + 2] & 0xff) << 8) |
        (digest[offset + 3] & 0xff);
    return (binary % 1000000).toString().padLeft(6, '0');
  }
}
