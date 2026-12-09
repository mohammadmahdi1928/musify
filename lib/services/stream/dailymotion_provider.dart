import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/stream_source.dart';

class DailymotionProvider {
  DailymotionProvider({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'application/json, text/plain, */*',
    'Referer': 'https://www.dailymotion.com/',
  };

  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async {
    final primary = await _queryDailymotion(query, limit: limit);
    if (primary.isNotEmpty) return primary;

    final alt = fallbackTitleOnly?.trim() ?? '';
    if (alt.isNotEmpty && alt.toLowerCase() != query.trim().toLowerCase()) {
      return _queryDailymotion(alt, limit: limit);
    }
    return const [];
  }

  Future<List<StreamCandidate>> _queryDailymotion(
    String query, {
    required int limit,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    try {
      final uri = Uri.https('api.dailymotion.com', '/videos', {
        'search': trimmed,
        'fields': 'id,title,duration,owner.screenname,thumbnail_480_url,url,status',
        'limit': '${limit + 2}',
      });
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return const [];
      final list = (decoded['list'] as List?) ?? const [];

      final candidates = <StreamCandidate>[];
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final id = (item['id'] ?? '').toString().trim();
        final title = (item['title'] ?? '').toString().trim();
        final durSec = (item['duration'] as num?)?.toInt() ?? 0;
        final status = (item['status'] ?? 'published').toString().toLowerCase();
        if (id.isEmpty || title.isEmpty || status != 'published') continue;
        // Strictly reject previews (< 55s) and long podcasts/DJ sets (> 12m).
        if (durSec < 55 || durSec > 720) continue;

        final owner = (item['owner.screenname'] ?? 'Dailymotion').toString().trim();
        final lowerOwner = owner.toLowerCase();
        final isOfficial = lowerOwner.contains('vevo') ||
            lowerOwner.contains('official') ||
            lowerOwner.contains('music') ||
            lowerOwner.contains('records') ||
            lowerOwner.contains('emi') ||
            lowerOwner.contains('sony') ||
            lowerOwner.contains('universal');

        candidates.add(
          StreamCandidate(
            source: AudioSourceType.dailymotion,
            sourceId: id,
            title: title,
            artist: owner.isEmpty ? 'Dailymotion' : owner,
            duration: Duration(seconds: durSec),
            matchScore: 0.0,
            artworkUrl: (item['thumbnail_480_url'] ?? '').toString().trim().isNotEmpty
                ? item['thumbnail_480_url'].toString().trim()
                : null,
            pageUrl: (item['url'] ?? '').toString().trim().isNotEmpty
                ? item['url'].toString().trim()
                : 'https://www.dailymotion.com/video/$id',
            isOfficialChannel: isOfficial,
          ),
        );
        if (candidates.length >= limit) break;
      }

      debugPrint('[MusifyDailymotion] Search "$trimmed": playable=${candidates.length}');
      return candidates;
    } catch (e) {
      debugPrint('[MusifyDailymotion] Search error: $e');
      return const [];
    }
  }

  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async {
    try {
      final metaUri = Uri.https(
        'www.dailymotion.com',
        '/player/metadata/video/${candidate.sourceId}',
      );
      final resp = await _http
          .get(metaUri, headers: _headers)
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200) {
        debugPrint('[MusifyDailymotion] Metadata HTTP ${resp.statusCode} for ${candidate.sourceId}');
        return null;
      }

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['error'] != null) {
        debugPrint('[MusifyDailymotion] Metadata error for ${candidate.sourceId}: ${decoded['error']}');
        return null;
      }

      final qualities = decoded['qualities'];
      if (qualities is! Map<String, dynamic>) return null;

      // Prefer lowest bandwidth HLS tier first (240/380/auto) since we only play audio.
      final preferredKeys = ['240', '380', 'auto', '480', '720'];
      final candidateUrls = <String>[];
      for (final key in preferredKeys) {
        final entries = qualities[key];
        if (entries is! List) continue;
        for (final entry in entries) {
          if (entry is! Map) continue;
          final url = (entry['url'] ?? '').toString().trim();
          final type = (entry['type'] ?? '').toString().toLowerCase();
          if (url.isNotEmpty &&
              (type.contains('mpegurl') || url.contains('.m3u8'))) {
            candidateUrls.add(url);
          }
        }
      }

      for (final hlsUrl in candidateUrls) {
        if (await _probeHls(hlsUrl)) {
          debugPrint('[MusifyDailymotion] Verified "${candidate.title}" -> $hlsUrl');
          return hlsUrl;
        }
      }
      return null;
    } catch (e) {
      debugPrint('[MusifyDailymotion] Resolve error for ${candidate.sourceId}: $e');
      return null;
    }
  }

  Future<bool> _probeHls(String url) async {
    try {
      final resp = await _http
          .get(Uri.parse(url), headers: _headers)
          .timeout(const Duration(seconds: 4));
      return resp.statusCode == 200 && resp.body.contains('#EXTM3U');
    } catch (_) {
      return false;
    }
  }
}
