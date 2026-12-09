import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/stream_source.dart';

class RadioJavanProvider {
  RadioJavanProvider({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'application/json, text/plain, */*',
    'Referer': 'https://play.radiojavan.com/',
  };

  Future<List<StreamCandidate>> searchSongs(
    String query, {
    String? fallbackTitleOnly,
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    var hits = await _queryEndpoints(trimmed, limit: limit);
    if (hits.isEmpty &&
        fallbackTitleOnly != null &&
        fallbackTitleOnly.trim().isNotEmpty &&
        fallbackTitleOnly.trim().toLowerCase() != trimmed.toLowerCase()) {
      hits = await _queryEndpoints(fallbackTitleOnly.trim(), limit: limit);
    }
    return hits;
  }

  Future<List<StreamCandidate>> _queryEndpoints(
    String query, {
    required int limit,
  }) async {
    final endpoints = [
      Uri.https('play.radiojavan.com', '/api/p/search', {'query': query}),
      Uri.https('www.radiojavan.com', '/api/p/search', {'query': query}),
    ];

    for (final uri in endpoints) {
      try {
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) continue;

        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) continue;

        final combinedRaw = <Map<String, dynamic>>[];
        for (final key in ['mp3s', 'songs', 'top', 'tracks']) {
          final list = decoded[key];
          if (list is List) {
            for (final item in list) {
              if (item is Map<String, dynamic>) {
                combinedRaw.add(item);
              }
            }
          }
        }

        final candidates = <StreamCandidate>[];
        final seenIds = <String>{};
        for (final item in combinedRaw) {
          final parsed = _parseSongJson(item);
          if (parsed != null && seenIds.add(parsed.sourceId)) {
            candidates.add(parsed);
            if (candidates.length >= limit) break;
          }
        }
        // Server responded cleanly (even if empty); skip mirror host for this query.
        return candidates;
      } catch (_) {
        continue;
      }
    }
    return const [];
  }

  StreamCandidate? _parseSongJson(Map<String, dynamic> item) {
    final type = item['type']?.toString().toLowerCase();
    if (type != null && type != 'mp3' && type != 'song' && type.isNotEmpty) {
      return null;
    }

    final id = (item['id'] ?? item['permlink'] ?? '').toString();
    final title = (item['song'] ?? item['title'] ?? item['name'] ?? '')
        .toString()
        .trim();
    final artist = (item['artist'] ?? '').toString().trim();
    if (id.isEmpty || title.isEmpty || artist.isEmpty) return null;

    final durationSec = (item['duration'] as num?)?.round() ?? 0;
    final streamUrl = _pickBestStreamUrl(item);
    final photo =
        (item['photo'] ?? item['thumbnail'] ?? item['photo_player'])?.toString();
    final permlink = item['permlink']?.toString();

    return StreamCandidate(
      source: AudioSourceType.radioJavan,
      sourceId: id,
      title: title,
      artist: artist,
      duration: Duration(seconds: durationSec),
      matchScore: 0.0,
      streamUrl: streamUrl,
      artworkUrl: photo,
      pageUrl: permlink != null && permlink.isNotEmpty
          ? 'https://play.radiojavan.com/song/$permlink'
          : 'https://play.radiojavan.com',
      isOfficialChannel: true,
      headers: _headers,
    );
  }

  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async {
    // Try upgrading to 320kbps hq_link quickly; fall back immediately to
    // the already-returned 256kbps `link` if details call is slow.
    try {
      final resp = await _http
          .get(
            Uri.https('play.radiojavan.com', '/api/p/mp3', {'id': candidate.sourceId}),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map<String, dynamic>) {
          final url = _pickBestStreamUrl(decoded);
          if (url != null) return url;
        }
      }
    } catch (_) {}

    if (candidate.streamUrl != null && candidate.streamUrl!.startsWith('http')) {
      return candidate.streamUrl;
    }
    return null;
  }

  String? _pickBestStreamUrl(Map<String, dynamic> json) {
    for (final key in ['hq_link', 'link', 'lq_link', 'hls_link']) {
      final val = json[key]?.toString();
      if (val != null && val.startsWith('http')) {
        return val;
      }
    }
    return null;
  }
}
