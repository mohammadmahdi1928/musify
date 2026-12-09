import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/stream_source.dart';

class HearThisProvider {
  HearThisProvider({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async {
    final primary = await _queryHearThis(query, limit: limit);
    if (primary.isNotEmpty) return primary;

    final alt = fallbackTitleOnly?.trim() ?? '';
    if (alt.isNotEmpty && alt.toLowerCase() != query.trim().toLowerCase()) {
      return _queryHearThis(alt, limit: limit);
    }
    return const [];
  }

  Future<List<StreamCandidate>> _queryHearThis(
    String query, {
    required int limit,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    try {
      final uri = Uri.https('api-v2.hearthis.at', '/search/', {
        't': trimmed,
        'count': '$limit',
      });
      final resp = await _http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];

      final decoded = jsonDecode(resp.body);
      if (decoded is! List) return const [];

      final candidates = <StreamCandidate>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final id = (item['id'] ?? '').toString().trim();
        final title = (item['title'] ?? '').toString().trim();
        final streamUrl = (item['stream_url'] ?? '').toString().trim();
        final durationSec =
            int.tryParse((item['duration'] ?? '').toString()) ?? 0;
        if (id.isEmpty ||
            title.isEmpty ||
            !streamUrl.startsWith('http') ||
            durationSec < 55) {
          continue;
        }

        final user = item['user'] as Map<String, dynamic>?;
        final artist =
            (user?['username'] ?? 'HearThis.at').toString().trim();
        final artUrl = (item['artwork_url'] ?? item['thumb'] ?? '').toString();

        candidates.add(
          StreamCandidate(
            source: AudioSourceType.hearThis,
            sourceId: id,
            title: title,
            artist: artist.isEmpty ? 'HearThis.at' : artist,
            duration: Duration(seconds: durationSec),
            matchScore: 0.0,
            streamUrl: streamUrl,
            artworkUrl: artUrl.startsWith('http') ? artUrl : null,
            pageUrl: item['permalink_url']?.toString(),
          ),
        );
      }

      debugPrint(
        '[MusifyHearThis] Search "$trimmed": playable=${candidates.length}',
      );
      return candidates;
    } catch (e) {
      debugPrint('[MusifyHearThis] Search error for "$trimmed": $e');
      return const [];
    }
  }

  Future<String?> resolveAudioStreamUrl(StreamCandidate candidate) async {
    final url = candidate.streamUrl;
    if (url == null || url.isEmpty) return null;
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['Range'] = 'bytes=0-4095';
      final resp = await _http.send(req).timeout(const Duration(seconds: 5));
      await resp.stream.drain<void>();
      if (resp.statusCode == 200 || resp.statusCode == 206) {
        return url;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
