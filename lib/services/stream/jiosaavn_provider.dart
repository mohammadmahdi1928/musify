import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/stream_source.dart';

class JioSaavnProvider {
  JioSaavnProvider({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'application/json, text/plain, */*',
    'Referer': 'https://www.jiosaavn.com/',
  };

  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async {
    final primary = await _querySaavn(query, limit: limit);
    if (primary.isNotEmpty) return primary;

    final alt = fallbackTitleOnly?.trim() ?? '';
    if (alt.isNotEmpty && alt.toLowerCase() != query.trim().toLowerCase()) {
      return _querySaavn(alt, limit: limit);
    }
    return const [];
  }

  Future<List<StreamCandidate>> _querySaavn(
    String query, {
    required int limit,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    try {
      final uri = Uri.https('www.jiosaavn.com', '/api.php', {
        '__call': 'search.getResults',
        '_format': 'json',
        '_marker': '0',
        'api_version': '4',
        'ctx': 'web6dot0',
        'n': '$limit',
        'p': '1',
        'q': trimmed,
      });

      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return const [];
      final results = (decoded['results'] as List?) ?? const [];

      final candidates = <StreamCandidate>[];
      for (final item in results) {
        if (item is! Map<String, dynamic>) continue;
        final moreInfo = (item['more_info'] as Map?) ?? const {};
        final id = (item['id'] ?? '').toString().trim();
        final title = _unescapeHtml((item['title'] ?? item['song'] ?? '').toString());
        final encUrl = (moreInfo['encrypted_media_url'] ?? '').toString().trim();
        final durSec = int.tryParse((moreInfo['duration'] ?? item['duration'] ?? '').toString()) ?? 0;

        if (id.isEmpty || title.isEmpty || encUrl.isEmpty) continue;
        // Strictly reject short clips/previews.
        if (durSec > 0 && durSec < 55) continue;

        final artistMap = (moreInfo['artistMap'] as Map?) ?? const {};
        final primaryArtists = (artistMap['primary_artists'] as List?) ?? const [];
        var artist = primaryArtists
            .whereType<Map>()
            .map((a) => _unescapeHtml((a['name'] ?? '').toString()))
            .where((name) => name.isNotEmpty)
            .join(', ');
        if (artist.isEmpty) {
          artist = _unescapeHtml((item['subtitle'] ?? '').toString()).split(' - ').first.trim();
        }
        if (artist.isEmpty) artist = 'JioSaavn';

        final rawImage = (item['image'] ?? '').toString().trim();
        final artUrl = rawImage.isEmpty
            ? null
            : rawImage.replaceAll('150x150', '500x500').replaceAll('50x50', '500x500');
        final has320 = (moreInfo['320kbps'] ?? '').toString().toLowerCase() == 'true';

        candidates.add(
          StreamCandidate(
            source: AudioSourceType.jioSaavn,
            sourceId: id,
            title: title,
            artist: artist,
            duration: Duration(seconds: durSec),
            matchScore: 0.0,
            artworkUrl: artUrl,
            pageUrl: (item['perma_url'] ?? '').toString().trim().isNotEmpty
                ? item['perma_url'].toString().trim()
                : null,
            isOfficialChannel: true,
            metadata: {
              'encUrl': encUrl,
              'has320': has320 ? '1' : '0',
            },
          ),
        );
        if (candidates.length >= limit) break;
      }

      debugPrint('[MusifyJioSaavn] Search "$trimmed": playable=${candidates.length}');
      return candidates;
    } catch (e) {
      debugPrint('[MusifyJioSaavn] Search error: $e');
      return const [];
    }
  }

  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async {
    final encUrl = candidate.metadata['encUrl'] ?? '';
    if (encUrl.isEmpty) return candidate.streamUrl;

    final preferredBitrate = candidate.metadata['has320'] == '1' ? '320' : '160';
    try {
      final authUri = Uri.https('www.jiosaavn.com', '/api.php', {
        '__call': 'song.generateAuthToken',
        'bitrate': preferredBitrate,
        'api_version': '4',
        '_format': 'json',
        'ctx': 'web6dot0',
        '_marker': '0',
        'url': encUrl,
      });
      final resp = await _http
          .get(authUri, headers: _headers)
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200) return null;

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return null;
      final authUrl = (decoded['auth_url'] ?? '').toString().trim();
      if (authUrl.isEmpty) return null;

      final parsed = Uri.tryParse(authUrl);
      if (parsed == null || parsed.path.isEmpty) return null;

      // Direct un-expiring AAC CDN URL (aac.saavncdn.com/<path>) supports clean
      // HTTP 206 byte-range streaming without signed CloudFront expiry or Referer locks.
      final directCdnCandidates = <String>[
        'https://aac.saavncdn.com${parsed.path}',
        if (parsed.path.contains('_320.mp4'))
          'https://aac.saavncdn.com${parsed.path.replaceAll('_320.mp4', '_160.mp4')}',
        if (!parsed.path.contains('_96.mp4'))
          'https://aac.saavncdn.com${parsed.path.replaceAll(RegExp(r'_(320|160)\.mp4'), '_96.mp4')}',
      ];

      for (final cdnUrl in directCdnCandidates) {
        if (await _probePlayable(cdnUrl)) {
          debugPrint('[MusifyJioSaavn] Verified "${candidate.title}" -> $cdnUrl');
          return cdnUrl;
        }
      }
      return null;
    } catch (e) {
      debugPrint('[MusifyJioSaavn] Resolve error for ${candidate.sourceId}: $e');
      return null;
    }
  }

  Future<bool> _probePlayable(String url) async {
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['Range'] = 'bytes=0-4095';
      final resp = await _http.send(req).timeout(const Duration(seconds: 4));
      await resp.stream.drain<void>();
      return resp.statusCode == 200 || resp.statusCode == 206;
    } catch (_) {
      return false;
    }
  }

  String _unescapeHtml(String input) {
    return input
        .replaceAll('&quot;', '"')
        .replaceAll('&#039;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
  }
}
