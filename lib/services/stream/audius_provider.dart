import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/stream_source.dart';

class AudiusProvider {
  AudiusProvider({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const String _host = 'discoveryprovider.audius.co';
  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
    'Accept': 'application/json',
  };

  Future<List<StreamCandidate>> searchTracks(
    String query, {
    int limit = 6,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    try {
      final uri = Uri.https(_host, '/v1/tracks/search', {
        'query': trimmed,
        'app_name': 'musify',
      });
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (resp.statusCode != 200) return const [];

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = (decoded['data'] as List?) ?? const [];
      final candidates = <StreamCandidate>[];

      for (final raw in data) {
        if (raw is! Map<String, dynamic>) continue;
        final id = raw['id']?.toString() ?? '';
        final title = raw['title']?.toString().trim() ?? '';
        final user = (raw['user'] as Map?) ?? const {};
        final artist = (user['name'] ?? user['handle'] ?? 'Audius')
            .toString()
            .trim();
        final durationSec = (raw['duration'] as num?)?.toInt() ?? 0;
        final isStreamable = (raw['is_streamable'] as bool?) ?? true;
        if (id.isEmpty || title.isEmpty || !isStreamable || durationSec < 45) {
          continue;
        }

        final artwork = raw['artwork'] as Map<String, dynamic>?;
        final artUrl =
            (artwork?['480x480'] ?? artwork?['150x150'])?.toString();

        candidates.add(
          StreamCandidate(
            source: AudioSourceType.audius,
            sourceId: id,
            title: title,
            artist: artist,
            duration: Duration(seconds: durationSec),
            matchScore: 0.0,
            streamUrl: 'https://$_host/v1/tracks/$id/stream?app_name=musify',
            artworkUrl: artUrl,
            pageUrl: raw['permalink'] != null
                ? 'https://audius.co${raw['permalink']}'
                : null,
            isOfficialChannel: (user['is_verified'] as bool?) ?? false,
          ),
        );
        if (candidates.length >= limit) break;
      }

      return candidates;
    } catch (_) {
      return const [];
    }
  }

  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async {
    final url = candidate.streamUrl ??
        'https://$_host/v1/tracks/${candidate.sourceId}/stream?app_name=musify';
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['Range'] = 'bytes=0-1023';
      req.headers.addAll(_headers);
      final resp = await _http.send(req).timeout(const Duration(seconds: 6));
      await resp.stream.drain<void>();
      if (resp.statusCode == 200 || resp.statusCode == 206) {
        return url;
      }
    } catch (_) {}
    return null;
  }
}
