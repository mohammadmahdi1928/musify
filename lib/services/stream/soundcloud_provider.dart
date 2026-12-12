import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/stream_source.dart';
import '../storage/app_storage_service.dart';

class SoundCloudProvider {
  SoundCloudProvider({
    AppStorageService? storage,
    http.Client? httpClient,
  })  : _storage = storage ?? AppStorageService.instance,
        _http = httpClient ?? http.Client();

  final AppStorageService _storage;
  final http.Client _http;
  String? _clientId;
  Future<String?>? _clientIdFuture;

  /// Pre-warms SoundCloud's public `client_id` in the background on startup so
  /// the very first SoundCloud search takes ~0.4s instead of 5-7s.
  void warmUp() {
    if (_clientId != null && _clientId!.isNotEmpty) return;
    unawaited(_getClientId());
  }

  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'application/json, text/plain, */*',
    'Origin': 'https://soundcloud.com',
    'Referer': 'https://soundcloud.com/',
  };

  Future<String?> _getClientId({bool forceRefresh = false}) {
    if (!forceRefresh && _clientId != null && _clientId!.isNotEmpty) {
      return Future<String?>.value(_clientId);
    }
    if (!forceRefresh && _clientIdFuture != null) {
      return _clientIdFuture!;
    }
    final fut = _fetchClientIdInternal(forceRefresh: forceRefresh);
    _clientIdFuture = fut;
    fut.whenComplete(() {
      if (_clientIdFuture == fut) _clientIdFuture = null;
    });
    return fut;
  }

  Future<String?> _fetchClientIdInternal({required bool forceRefresh}) async {
    if (!forceRefresh) {
      final cached = await _storage.getCachedSoundCloudClientId();
      if (cached != null && cached.isNotEmpty) {
        _clientId = cached;
        return _clientId;
      }
    }

    try {
      final homeResp = await _http
          .get(Uri.https('soundcloud.com', '/'), headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (homeResp.statusCode != 200) return null;

      final scriptMatches = RegExp(
        r'<script[^>]+src="(https://a-v2\.sndcdn\.com/assets/[^"]+\.js)"',
      ).allMatches(homeResp.body);

      final scriptUrls = scriptMatches.map((m) => m.group(1)!).toList().reversed.toList();
      // Scan scripts in parallel batches of 4 instead of 1-by-1 sequentially.
      for (var offset = 0; offset < scriptUrls.length && offset < 8; offset += 4) {
        final batch = scriptUrls.skip(offset).take(4).toList();
        final found = await _scanScriptBatchForClientId(batch);
        if (found != null) {
          _clientId = found;
          await _storage.cacheSoundCloudClientId(found);
          return found;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<String?> _scanScriptBatchForClientId(List<String> urls) async {
    final completer = Completer<String?>();
    var remaining = urls.length;
    if (remaining == 0) return null;
    for (final scriptUrl in urls) {
      () async {
        try {
          final jsResp = await _http
              .get(Uri.parse(scriptUrl), headers: _headers)
              .timeout(const Duration(seconds: 6));
          if (jsResp.statusCode != 200) return;
          final idMatch = RegExp(
            r'client_id\s*:\s*"([a-zA-Z0-9]{20,40})"',
          ).firstMatch(jsResp.body);
          if (idMatch != null && !completer.isCompleted) {
            completer.complete(idMatch.group(1));
          }
        } catch (_) {}
      }()
          .whenComplete(() {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      });
    }
    return completer.future;
  }

  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 8,
    bool retryClientId = true,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final clientId = await _getClientId();
    if (clientId == null || clientId.isEmpty) return const [];

    try {
      final uri = Uri.https('api-v2.soundcloud.com', '/search/tracks', {
        'q': trimmed,
        'client_id': clientId,
        'limit': '$limit',
        'offset': '0',
      });
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 6));

      if ((resp.statusCode == 401 || resp.statusCode == 403) && retryClientId) {
        debugPrint('[MusifySoundCloud] Search HTTP ${resp.statusCode}, refreshing client_id');
        await _getClientId(forceRefresh: true);
        return await searchTracks(
          query,
          fallbackTitleOnly: fallbackTitleOnly,
          limit: limit,
          retryClientId: false,
        );
      }
      if (resp.statusCode != 200) {
        debugPrint('[MusifySoundCloud] Search HTTP ${resp.statusCode} for "$trimmed"');
        return const [];
      }

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final collection = (decoded['collection'] as List?) ?? const [];
      final candidates = <StreamCandidate>[];

      for (final raw in collection) {
        if (raw is! Map<String, dynamic>) continue;
        final streamable = raw['streamable'] as bool? ?? true;
        final policy = (raw['policy'] ?? '').toString().toUpperCase();
        // Skip Go+ previews ("SNIP") or blocked tracks.
        if (!streamable || policy == 'SNIP' || policy == 'BLOCK') continue;

        final durationMs = (raw['duration'] as num?)?.toInt() ?? 0;
        final fullDurationMs = (raw['full_duration'] as num?)?.toInt() ?? 0;
        if (durationMs < 45000 ||
            (fullDurationMs > 0 && durationMs < (fullDurationMs * 0.6))) {
          // Skip 30s Go+ snippet tracks disguised without policy=SNIP.
          continue;
        }

        final transcodingUrl = _pickTranscodingUrl(raw);
        if (transcodingUrl == null) continue;

        final id = (raw['id'] ?? '').toString();
        final title = (raw['title'] ?? '').toString().trim();
        final user = (raw['user'] as Map?) ?? const {};
        final artist = (user['username'] ?? 'SoundCloud').toString().trim();
        final verified = (user['verified'] as bool?) ?? false;
        final trackAuth = (raw['track_authorization'] ?? '').toString();
        var artUrl = raw['artwork_url']?.toString();
        if (artUrl != null) {
          artUrl = artUrl.replaceAll('-large.', '-t500x500.');
        }

        if (id.isEmpty || title.isEmpty) continue;

        candidates.add(
          StreamCandidate(
            source: AudioSourceType.soundCloud,
            sourceId: id,
            title: title,
            artist: artist,
            duration: Duration(milliseconds: durationMs),
            matchScore: 0.0,
            artworkUrl: artUrl,
            pageUrl: raw['permalink_url']?.toString(),
            isOfficialChannel: verified,
            metadata: {
              'x-sc-transcoding': transcodingUrl,
              if (trackAuth.isNotEmpty) 'x-sc-track-auth': trackAuth,
            },
          ),
        );
      }

      debugPrint(
        '[MusifySoundCloud] Search "$trimmed": raw=${collection.length}, playable=${candidates.length}',
      );
      if (candidates.isEmpty &&
          fallbackTitleOnly != null &&
          fallbackTitleOnly.trim().isNotEmpty &&
          fallbackTitleOnly.trim().toLowerCase() != trimmed.toLowerCase()) {
        return await searchTracks(
          fallbackTitleOnly,
          limit: limit,
          retryClientId: retryClientId,
        );
      }
      return candidates;
    } catch (e) {
      debugPrint('[MusifySoundCloud] Search error for "$trimmed": $e');
      return const [];
    }
  }

  /// Picks only unencrypted `progressive` (MP3) or `hls` (unencrypted AAC/MP3)
  /// transcodings. Explicitly skips `cbc-encrypted-hls` and `ctr-encrypted-hls`
  /// which cannot be decoded directly by ExoPlayer.
  String? _pickTranscodingUrl(Map<String, dynamic> trackJson) {
    final media = trackJson['media'] as Map<String, dynamic>?;
    final transcodings = (media?['transcodings'] as List?) ?? const [];
    String? hlsUrl;

    for (final raw in transcodings) {
      if (raw is! Map<String, dynamic>) continue;
      final url = raw['url']?.toString();
      if (url == null || url.isEmpty) continue;
      final format = raw['format'] as Map<String, dynamic>?;
      final protocol = format?['protocol']?.toString() ?? '';
      if (protocol == 'progressive') {
        return url;
      }
      if (protocol == 'hls') {
        hlsUrl ??= url;
      }
    }
    return hlsUrl;
  }

  Future<String?> resolveAudioStreamUrl(
    StreamCandidate candidate, {
    bool retryClientId = true,
  }) async {
    final transcodingUrl = candidate.metadata['x-sc-transcoding'] ??
        candidate.headers['x-sc-transcoding'];
    if (transcodingUrl == null || transcodingUrl.isEmpty) return null;

    final clientId = await _getClientId();
    if (clientId == null || clientId.isEmpty) return null;

    final trackAuth = candidate.metadata['x-sc-track-auth'] ??
        candidate.headers['x-sc-track-auth'];

    try {
      final parsed = Uri.parse(transcodingUrl);
      final uri = parsed.replace(
        queryParameters: {
          ...parsed.queryParameters,
          'client_id': clientId,
          if (trackAuth != null && trackAuth.isNotEmpty)
            'track_authorization': trackAuth,
        },
      );
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));
      if ((resp.statusCode == 401 || resp.statusCode == 403) && retryClientId) {
        debugPrint('[MusifySoundCloud] Resolve HTTP ${resp.statusCode}, refreshing client_id');
        await _getClientId(forceRefresh: true);
        return await resolveAudioStreamUrl(candidate, retryClientId: false);
      }
      if (resp.statusCode != 200) {
        debugPrint('[MusifySoundCloud] Resolve HTTP ${resp.statusCode}');
        return null;
      }

      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      final finalUrl = json['url']?.toString();
      if (finalUrl != null && finalUrl.startsWith('http')) {
        if (await _verifyStreamReachable(finalUrl)) {
          debugPrint('[MusifySoundCloud] Verified "${candidate.title}" -> $finalUrl');
          return finalUrl;
        }
        debugPrint('[MusifySoundCloud] Stream URL unreachable: $finalUrl');
      }
    } catch (e) {
      debugPrint('[MusifySoundCloud] Resolve error: $e');
      return null;
    }
    return null;
  }

  Future<bool> _verifyStreamReachable(String url) async {
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['Range'] = 'bytes=0-1023';
      final resp =
          await _http.send(req).timeout(const Duration(milliseconds: 2500));
      await resp.stream.drain<void>();
      return resp.statusCode == 200 || resp.statusCode == 206;
    } catch (_) {
      return false;
    }
  }
}
