import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../models/music_models.dart';
import '../../models/stream_source.dart';
import '../spotify/spotify_api_service.dart';

enum MusifyLinkType { track, playlist, album, artist, directTrack }

class ParsedMusifyLink {
  const ParsedMusifyLink({
    required this.type,
    required this.id,
    this.title,
    this.artist,
    this.source,
  });

  final MusifyLinkType type;
  final String id;
  final String? title;
  final String? artist;
  final AudioSourceType? source;
}

/// 100% serverless sharing & deep-link service.
///
/// Shares standard clickable `https://open.spotify.com/...` links (which render
/// rich previews in Telegram, WhatsApp, and SMS and open directly in Musify via
/// Android intent filters) with `musify://play?...` fallback for non-Spotify
/// direct-stream exclusives.
class MusifyLinkService {
  MusifyLinkService._();

  static final MusifyLinkService instance = MusifyLinkService._();
  static const _channel = MethodChannel('com.example.musify/links');

  /// Public GitHub Pages landing base URL for clickable App Links.
  /// Override at build time with `--dart-define=MUSIFY_SHARE_BASE_URL=...`.
  static const String shareBaseUrl = String.fromEnvironment(
    'MUSIFY_SHARE_BASE_URL',
    defaultValue: 'https://mohammadmahdi1928.github.io/musify/',
  );

  final StreamController<ParsedMusifyLink> _incomingCtrl =
      StreamController<ParsedMusifyLink>.broadcast();
  bool _initialized = false;

  Stream<ParsedMusifyLink> get incomingLinks => _incomingCtrl.stream;

  /// Dispatches a link parsed in-app (e.g. pasted into the Search bar).
  void emitLocalLink(ParsedMusifyLink link) {
    _incomingCtrl.add(link);
  }

  Future<ParsedMusifyLink?> initializeAndGetInitialLink() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    if (!_initialized) {
      _initialized = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onLink') {
          final raw = call.arguments?.toString();
          final parsed = raw != null ? parseLink(raw) : null;
          if (parsed != null) {
            _incomingCtrl.add(parsed);
          }
        }
      });
    }
    try {
      final raw = await _channel.invokeMethod<String>('getInitialLink');
      if (raw != null && raw.isNotEmpty) {
        return parseLink(raw);
      }
    } catch (e) {
      debugPrint('[MusifyLinks] getInitialLink error: $e');
    }
    return null;
  }

  /// Parses `https://open.spotify.com/...`, `spotify:...`, or `musify://...` URLs.
  static ParsedMusifyLink? parseLink(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // 1. Spotify URI format: spotify:track:<id>
    if (trimmed.startsWith('spotify:')) {
      final parts = trimmed.split(':');
      if (parts.length >= 3 && parts[2].isNotEmpty) {
        final type = _parseEntityKind(parts[1]);
        if (type != null) {
          return ParsedMusifyLink(type: type, id: parts[2]);
        }
      }
      return null;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    // 2. Standard Spotify web links (including localized /intl-fa/track/<id>)
    if (uri.host == 'open.spotify.com' || uri.host == 'play.spotify.com') {
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      var start = 0;
      if (segs.isNotEmpty && segs.first.startsWith('intl-')) {
        start = 1;
      }
      if (segs.length >= start + 2) {
        final type = _parseEntityKind(segs[start]);
        final id = segs[start + 1].trim();
        if (type != null && id.isNotEmpty) {
          return ParsedMusifyLink(type: type, id: id);
        }
      }
      return null;
    }

    // 2.5. Musify GitHub Pages / custom domain App Links (?track=..., ?playlist=..., ?t=...)
    if (uri.scheme == 'https' || uri.scheme == 'http') {
      final q = uri.queryParameters;
      for (final entry in const [
        ('track', MusifyLinkType.track),
        ('playlist', MusifyLinkType.playlist),
        ('album', MusifyLinkType.album),
        ('artist', MusifyLinkType.artist),
      ]) {
        final id = q[entry.$1]?.trim();
        if (id != null && id.isNotEmpty) {
          return ParsedMusifyLink(
            type: entry.$2,
            id: id,
            title: q['t']?.trim(),
            artist: q['a']?.trim(),
          );
        }
      }
      final title = q['t']?.trim();
      if (title != null && title.isNotEmpty) {
        final srcRaw = q['s']?.trim();
        AudioSourceType? src;
        if (srcRaw != null && srcRaw.isNotEmpty) {
          for (final v in AudioSourceType.values) {
            if (v.name == srcRaw) {
              src = v;
              break;
            }
          }
        }
        final id = q['id']?.trim() ?? '';
        return ParsedMusifyLink(
          type: MusifyLinkType.directTrack,
          id: id.isNotEmpty ? id : 'shared:${title.hashCode}',
          title: title,
          artist: q['a']?.trim(),
          source: src,
        );
      }
    }

    // 3. Musify custom scheme: musify://track/<id> or musify://play?t=...&a=...
    if (uri.scheme == 'musify') {
      if (uri.host == 'callback') return null;
      if (uri.host == 'play') {
        final title = uri.queryParameters['t']?.trim();
        final artist = uri.queryParameters['a']?.trim();
        final id = uri.queryParameters['id']?.trim() ?? '';
        final srcRaw = uri.queryParameters['s']?.trim();
        if (title == null || title.isEmpty) return null;
        AudioSourceType? src;
        if (srcRaw != null && srcRaw.isNotEmpty) {
          for (final v in AudioSourceType.values) {
            if (v.name == srcRaw) {
              src = v;
              break;
            }
          }
        }
        return ParsedMusifyLink(
          type: MusifyLinkType.directTrack,
          id: id.isNotEmpty ? id : 'shared:${title.hashCode}',
          title: title,
          artist: artist,
          source: src,
        );
      }

      final type = _parseEntityKind(uri.host);
      final id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first.trim() : '';
      if (type != null && id.isNotEmpty) {
        return ParsedMusifyLink(type: type, id: id);
      }
    }

    return null;
  }

  static MusifyLinkType? _parseEntityKind(String raw) {
    return switch (raw.toLowerCase()) {
      'track' => MusifyLinkType.track,
      'playlist' => MusifyLinkType.playlist,
      'album' => MusifyLinkType.album,
      'artist' => MusifyLinkType.artist,
      _ => null,
    };
  }

  /// Builds a single clickable GitHub Pages App Link for [track].
  /// Opens directly in Musify on Android 12+ (via `assetlinks.json`), or shows
  /// a clean web card with "Open in Musify / Spotify / Download" otherwise.
  Future<String> buildTrackShareLink(
    MusifyTrack track, {
    required SpotifyApiService spotifyApi,
  }) async {
    final base = Uri.parse(shareBaseUrl);
    final uri = await spotifyApi.resolveSpotifyTrackUri(track);
    if (uri != null && uri.startsWith('spotify:track:')) {
      final id = uri.split(':').last;
      if (id.isNotEmpty) {
        return base.replace(
          queryParameters: {
            'track': id,
            't': track.title,
            if (track.primaryArtist.isNotEmpty) 'a': track.primaryArtist,
          },
        ).toString();
      }
    }
    return base.replace(
      queryParameters: {
        't': track.title,
        if (track.primaryArtist.isNotEmpty) 'a': track.primaryArtist,
        if (track.directCandidate != null) ...{
          's': track.directCandidate!.source.name,
          'id': track.directCandidate!.sourceId,
        },
      },
    ).toString();
  }

  static String buildPlaylistShareLink(MusifyPlaylist playlist) =>
      Uri.parse(shareBaseUrl).replace(
        queryParameters: {'playlist': playlist.id, 't': playlist.name},
      ).toString();

  static String buildAlbumShareLink(MusifyAlbum album) =>
      Uri.parse(shareBaseUrl).replace(
        queryParameters: {
          'album': album.id,
          't': album.name,
          if (album.artistName.isNotEmpty) 'a': album.artistName,
        },
      ).toString();

  static String buildArtistShareLink(MusifyArtist artist) =>
      Uri.parse(shareBaseUrl).replace(
        queryParameters: {'artist': artist.id, 't': artist.name},
      ).toString();

  /// Opens the native Android share sheet, or copies to clipboard on Desktop/Web.
  /// Returns `true` if native share sheet was opened, `false` if copied to clipboard.
  Future<bool> shareText({
    required String text,
    String? subject,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final ok = await _channel.invokeMethod<bool>('shareText', {
          'text': text,
          'subject': ?subject,
        });
        if (ok == true) return true;
      } catch (e) {
        debugPrint('[MusifyLinks] native shareText error: $e');
      }
    }
    await Clipboard.setData(ClipboardData(text: text));
    return false;
  }
}
