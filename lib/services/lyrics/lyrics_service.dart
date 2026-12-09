import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/utils/string_normalizer.dart';
import '../../models/music_models.dart';
import '../spotify/spotify_api_service.dart';

class LyricLine {
  const LyricLine({
    this.time,
    required this.text,
  });

  final Duration? time;
  final String text;
}

class TrackLyrics {
  const TrackLyrics({
    required this.lines,
    required this.isSynced,
    required this.sourceLabel,
    this.instrumental = false,
  });

  final List<LyricLine> lines;
  final bool isSynced;
  final String sourceLabel;
  final bool instrumental;
}

/// Resolves time-synced (or plain) lyrics for any [MusifyTrack]:
/// 1. Tries Spotify's `color-lyrics` endpoint when signed in with a Spotify track ID.
/// 2. Automatically falls back to LRCLIB (`lrclib.net`), which provides free,
///    keyless, time-synced LRC & plain lyrics for Spotify Free & direct tracks.
class LyricsService {
  LyricsService({
    required this.spotifyApi,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final SpotifyApiService spotifyApi;
  final http.Client _http;
  final Map<String, TrackLyrics?> _cache = {};

  static const _lrclibHeaders = {
    'User-Agent': 'Musify/1.0 (https://github.com/musify-app)',
    'Accept': 'application/json',
  };

  Future<TrackLyrics?> getLyricsForTrack(MusifyTrack track) async {
    final cacheKey = '${track.id}|${track.title}|${track.primaryArtist}';
    if (_cache.containsKey(cacheKey)) {
      return _cache[cacheKey];
    }

    // 1. Try Spotify Color Lyrics when this is a real Spotify track ID.
    if (_isSpotifyTrackId(track.id)) {
      final spotifyHit = await _fetchFromSpotify(track.id);
      if (spotifyHit != null) {
        _cache[cacheKey] = spotifyHit;
        return spotifyHit;
      }
    }

    // 2. Fallback to LRCLIB (exact match, then search).
    final lrclibHit = await _fetchFromLrclib(track);
    _cache[cacheKey] = lrclibHit;
    return lrclibHit;
  }

  bool _isSpotifyTrackId(String id) {
    return RegExp(r'^[A-Za-z0-9]{22}$').hasMatch(id.trim());
  }

  Future<TrackLyrics?> _fetchFromSpotify(String trackId) async {
    try {
      final json = await spotifyApi.fetchSpotifyColorLyrics(trackId);
      if (json == null) return null;
      final lyricsObj = json['lyrics'];
      if (lyricsObj is! Map<String, dynamic>) return null;
      final syncType = (lyricsObj['syncType'] ?? '').toString();
      final rawLines = (lyricsObj['lines'] as List?) ?? const [];
      if (rawLines.isEmpty) return null;

      final isSynced = syncType == 'LINE_SYNCED';
      final parsed = <LyricLine>[];
      for (final item in rawLines) {
        if (item is! Map) continue;
        final words = (item['words'] ?? '').toString().trim();
        if (words.isEmpty) continue;
        final ms = int.tryParse((item['startTimeMs'] ?? '').toString());
        parsed.add(
          LyricLine(
            time: isSynced && ms != null ? Duration(milliseconds: ms) : null,
            text: words,
          ),
        );
      }
      if (parsed.isEmpty) return null;
      debugPrint(
        '[MusifyLyrics] Loaded ${parsed.length} lines from Spotify (synced=$isSynced)',
      );
      return TrackLyrics(
        lines: parsed,
        isSynced: isSynced,
        sourceLabel: 'Spotify',
      );
    } catch (e) {
      debugPrint('[MusifyLyrics] Spotify lyrics unavailable: $e');
      return null;
    }
  }

  Future<TrackLyrics?> _fetchFromLrclib(MusifyTrack track) async {
    final cleanTitle = StringNormalizer.cleanTrackTitle(track.title);
    final artist = track.primaryArtist.trim();
    final durSec = track.duration.inSeconds;

    // 2a. Exact lookup via /api/get
    if (cleanTitle.isNotEmpty && artist.isNotEmpty) {
      try {
        final uri = Uri.https('lrclib.net', '/api/get', {
          'track_name': track.title.trim(),
          'artist_name': artist,
          if (track.albumName != null && track.albumName!.trim().isNotEmpty)
            'album_name': track.albumName!.trim(),
          if (durSec > 0) 'duration': '$durSec',
        });
        final resp = await _http
            .get(uri, headers: _lrclibHeaders)
            .timeout(const Duration(seconds: 4));
        if (resp.statusCode == 200) {
          final parsed = _parseLrclibRecord(jsonDecode(resp.body));
          if (parsed != null) {
            debugPrint(
              '[MusifyLyrics] Exact LRCLIB hit for "${track.title}" (synced=${parsed.isSynced})',
            );
            return parsed;
          }
        }
      } catch (e) {
        debugPrint('[MusifyLyrics] LRCLIB /api/get error: $e');
      }
    }

    // 2b. Fuzzy lookup via /api/search
    final query = '$artist $cleanTitle'.trim();
    if (query.isEmpty) return null;
    try {
      final uri = Uri.https('lrclib.net', '/api/search', {'q': query});
      final resp = await _http
          .get(uri, headers: _lrclibHeaders)
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;
      final list = jsonDecode(resp.body);
      if (list is! List || list.isEmpty) return null;

      Map<String, dynamic>? best;
      var bestScore = -1.0;
      for (final raw in list.whereType<Map<String, dynamic>>()) {
        final synced = (raw['syncedLyrics'] ?? '').toString().trim();
        final plain = (raw['plainLyrics'] ?? '').toString().trim();
        final isInstr = raw['instrumental'] == true;
        if (synced.isEmpty && plain.isEmpty && !isInstr) continue;

        final rTitle = (raw['trackName'] ?? raw['name'] ?? '').toString();
        final rArtist = (raw['artistName'] ?? '').toString();
        final rDur = (raw['duration'] as num?)?.round() ?? 0;

        final titleSim = StringNormalizer.similarity(track.title, rTitle);
        final artistSim = artist.isEmpty
            ? 0.7
            : StringNormalizer.similarity(artist, rArtist);
        if (titleSim < 0.45 || (artist.isNotEmpty && artistSim < 0.30)) {
          continue;
        }

        var score = (titleSim * 0.50) + (artistSim * 0.35);
        if (durSec > 0 && rDur > 0) {
          final diff = (durSec - rDur).abs();
          if (diff <= 4) {
            score += 0.15;
          } else if (diff <= 12) {
            score += 0.08;
          } else if (diff > 35) {
            score -= 0.18;
          }
        }
        if (synced.isNotEmpty) score += 0.12;
        if (isInstr && synced.isEmpty && plain.isEmpty) score -= 0.25;

        if (score > bestScore) {
          bestScore = score;
          best = raw;
        }
      }

      if (best != null) {
        final parsed = _parseLrclibRecord(best);
        if (parsed != null) {
          debugPrint(
            '[MusifyLyrics] Search LRCLIB hit for "${track.title}" (synced=${parsed.isSynced})',
          );
          return parsed;
        }
      }
    } catch (e) {
      debugPrint('[MusifyLyrics] LRCLIB /api/search error: $e');
    }
    return null;
  }

  TrackLyrics? _parseLrclibRecord(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final synced = (raw['syncedLyrics'] ?? '').toString().trim();
    if (synced.isNotEmpty) {
      final parsed = parseLrc(synced);
      if (parsed.isNotEmpty) {
        return TrackLyrics(
          lines: parsed,
          isSynced: true,
          sourceLabel: 'LRCLIB',
        );
      }
    }
    final plain = (raw['plainLyrics'] ?? '').toString().trim();
    if (plain.isNotEmpty) {
      final lines = plain
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .map((l) => LyricLine(text: l))
          .toList();
      if (lines.isNotEmpty) {
        return TrackLyrics(
          lines: lines,
          isSynced: false,
          sourceLabel: 'LRCLIB',
        );
      }
    }
    if (raw['instrumental'] == true) {
      return const TrackLyrics(
        lines: [],
        isSynced: false,
        sourceLabel: 'LRCLIB',
        instrumental: true,
      );
    }
    return null;
  }

  /// Parses standard LRC timestamps (`[mm:ss.xx]` or `[mm:ss.xxx]`).
  static List<LyricLine> parseLrc(String lrc) {
    final regex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');
    final result = <LyricLine>[];
    for (final rawLine in lrc.split('\n')) {
      final matches = regex.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;
      final text = rawLine.replaceAll(regex, '').trim();
      if (text.isEmpty) continue;
      for (final m in matches) {
        final mins = int.parse(m.group(1)!);
        final secs = int.parse(m.group(2)!);
        final fracStr = m.group(3) ?? '0';
        final ms = fracStr.length == 3
            ? int.parse(fracStr)
            : fracStr.length == 2
                ? int.parse(fracStr) * 10
                : int.parse(fracStr) * 100;
        result.add(
          LyricLine(
            time: Duration(minutes: mins, seconds: secs, milliseconds: ms),
            text: text,
          ),
        );
      }
    }
    result.sort(
      (a, b) => (a.time ?? Duration.zero).compareTo(b.time ?? Duration.zero),
    );
    return result;
  }
}
