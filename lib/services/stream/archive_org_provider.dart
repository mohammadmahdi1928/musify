import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/utils/string_normalizer.dart';
import '../../models/stream_source.dart';

class ArchiveOrgProvider {
  ArchiveOrgProvider({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  Future<List<StreamCandidate>> searchTracks(
    String query, {
    String? fallbackTitleOnly,
    int limit = 6,
  }) async {
    final primary = await _queryArchive(query, limit: limit);
    if (primary.isNotEmpty) return primary;

    final alt = fallbackTitleOnly?.trim() ?? '';
    if (alt.isNotEmpty && alt.toLowerCase() != query.trim().toLowerCase()) {
      return _queryArchive(alt, limit: limit);
    }
    return const [];
  }

  Future<List<StreamCandidate>> _queryArchive(
    String query, {
    required int limit,
  }) async {
    final terms = _safeLuceneTerms(query);
    if (terms.isEmpty) return const [];

    try {
      final solrQuery =
          '(${terms.join(' AND ')}) AND mediatype:(audio)';
      final uri = Uri.https('archive.org', '/advancedsearch.php', {
        'q': solrQuery,
        'fl[]': 'identifier,title,creator,subject',
        'sort[]': 'downloads desc',
        'rows': '$limit',
        'output': 'json',
      });

      final resp = await _http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final docs =
          ((decoded['response'] as Map?)?['docs'] as List?) ?? const [];

      final results = <StreamCandidate>[];
      for (final doc in docs) {
        if (doc is! Map<String, dynamic>) continue;
        final id = (doc['identifier'] ?? '').toString().trim();
        final rawTitle = doc['title'];
        final title = (rawTitle is List ? rawTitle.firstOrNull : rawTitle)
                ?.toString()
                .trim() ??
            '';
        final rawCreator = doc['creator'] ?? doc['subject'];
        final artist =
            (rawCreator is List ? rawCreator.firstOrNull : rawCreator)
                    ?.toString()
                    .trim() ??
                '';
        if (id.isEmpty || title.isEmpty) continue;

        results.add(
          StreamCandidate(
            source: AudioSourceType.archiveOrg,
            sourceId: id,
            title: title,
            artist: artist.isEmpty ? 'Internet Archive' : artist,
            duration: Duration.zero,
            matchScore: 0.0,
            artworkUrl: 'https://archive.org/services/img/$id',
            pageUrl: 'https://archive.org/details/$id',
            metadata: {'archiveTargetQuery': query},
          ),
        );
      }

      debugPrint(
        '[MusifyArchive] Search "${terms.join(' ')}": hits=${results.length}',
      );
      return results;
    } catch (e) {
      debugPrint('[MusifyArchive] Search error: $e');
      return const [];
    }
  }

  Future<String?> resolveAudioStreamUrl(
    StreamCandidate candidate, {
    String? targetTitle,
  }) async {
    try {
      final metaResp = await _http
          .get(
            Uri.https('archive.org', '/metadata/${candidate.sourceId}'),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 5));
      if (metaResp.statusCode != 200) return null;

      final decoded = jsonDecode(metaResp.body) as Map<String, dynamic>;
      final files = (decoded['files'] as List?) ?? const [];
      final desired = (targetTitle ??
              candidate.metadata['archiveTargetQuery'] ??
              candidate.title)
          .toLowerCase();
      final desiredTokens = StringNormalizer.tokenize(desired);

      final audioFiles = <({String name, double secs, int rank})>[];
      for (final f in files) {
        if (f is! Map<String, dynamic>) continue;
        final name = (f['name'] ?? '').toString();
        final lower = name.toLowerCase();
        if (!lower.endsWith('.mp3') &&
            !lower.endsWith('.m4a') &&
            !lower.endsWith('.ogg') &&
            !lower.endsWith('.flac')) {
          continue;
        }
        final secs = double.tryParse((f['length'] ?? '').toString()) ?? 0;
        if (secs > 0 && secs < 55) {
          // Reject short clips/previews strictly.
          continue;
        }

        final labelText = '${f['title'] ?? ''} $name'.toLowerCase();
        final desiredVariants = StringNormalizer.extractVariants(desired);
        final fileVariants = StringNormalizer.extractVariants(labelText);
        const blockedVariants = {
          'instrumental',
          'karaoke',
          'slowed',
          'reverb',
          'sped up',
          'speed up',
          'spedup',
          'nightcore',
          'remix',
          'cover',
          '8d',
          'chipmunk',
          'mashup',
          'bootleg',
        };
        final hasUnwantedVariant = fileVariants.any(
          (v) => blockedVariants.contains(v) && !desiredVariants.contains(v),
        );
        if (hasUnwantedVariant) {
          continue;
        }
        final fileTokens = StringNormalizer.tokenize(labelText);
        var overlap = 0;
        for (final t in desiredTokens) {
          if (fileTokens.contains(t)) overlap++;
        }
        final extBonus = lower.endsWith('.mp3') || lower.endsWith('.m4a') ? 2 : 0;
        final remixPenalty =
            fileVariants.isNotEmpty && desiredVariants.isEmpty ? -5 : 0;
        audioFiles.add((
          name: name,
          secs: secs,
          rank: overlap * 10 + extBonus + remixPenalty,
        ));
      }

      if (audioFiles.isEmpty) return null;
      audioFiles.sort((a, b) => b.rank.compareTo(a.rank));

      for (final file in audioFiles.take(2)) {
        final url =
            'https://archive.org/download/${Uri.encodeComponent(candidate.sourceId)}/${Uri.encodeComponent(file.name)}';
        if (await _probePlayable(url)) {
          debugPrint(
            '[MusifyArchive] Verified ${candidate.sourceId}/${file.name} (${file.secs.round()}s)',
          );
          return url;
        }
      }
      return null;
    } catch (e) {
      debugPrint('[MusifyArchive] Resolve error for ${candidate.sourceId}: $e');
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

  static const Set<String> _stopWords = {
    'the',
    'of',
    'and',
    'in',
    'on',
    'to',
    'for',
    'by',
    'ft',
    'feat',
    'an',
  };

  List<String> _safeLuceneTerms(String raw) {
    final cleaned = StringNormalizer.cleanSimple(raw)
        .replaceAll(RegExp(r'[^a-zA-Z0-9\u0600-\u06FF\s]'), ' ')
        .trim();
    if (cleaned.isEmpty) return const [];
    final allWords = cleaned
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2)
        .toList();
    final filtered =
        allWords.where((w) => !_stopWords.contains(w)).take(6).toList();
    return filtered.isNotEmpty ? filtered : allWords.take(5).toList();
  }
}
