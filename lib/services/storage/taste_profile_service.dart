import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/string_normalizer.dart';
import '../../models/music_models.dart';
import '../spotify/spotify_api_service.dart';
import '../stream/track_match_scorer.dart';
import '../../models/stream_source.dart';

class TasteListenEntry {
  const TasteListenEntry({
    required this.trackId,
    required this.title,
    required this.artists,
    required this.playCount,
    required this.lastPlayedMs,
    this.artworkUrl,
    this.spotifyUri,
  });

  final String trackId;
  final String title;
  final List<String> artists;
  final int playCount;
  final int lastPlayedMs;
  final String? artworkUrl;
  final String? spotifyUri;

  MusifyTrack toMusifyTrack() {
    return MusifyTrack(
      id: trackId,
      title: title,
      artists: artists,
      duration: Duration.zero,
      artworkUrl: artworkUrl,
      spotifyUri: spotifyUri,
    );
  }

  Map<String, dynamic> toJson() => {
        'trackId': trackId,
        'title': title,
        'artists': artists,
        'playCount': playCount,
        'lastPlayedMs': lastPlayedMs,
        if (artworkUrl != null) 'artworkUrl': artworkUrl,
        if (spotifyUri != null) 'spotifyUri': spotifyUri,
      };

  factory TasteListenEntry.fromJson(Map<String, dynamic> json) {
    return TasteListenEntry(
      trackId: (json['trackId'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      artists: ((json['artists'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      playCount: (json['playCount'] as num?)?.toInt() ?? 1,
      lastPlayedMs: (json['lastPlayedMs'] as num?)?.toInt() ?? 0,
      artworkUrl: json['artworkUrl']?.toString(),
      spotifyUri: json['spotifyUri']?.toString(),
    );
  }
}

/// Tracks what the user actually listens to in Musify and optionally syncs
/// matched Spotify URIs into a dedicated "Musify Listening History" Spotify
/// playlist so Spotify recommendations & playlist building stay up to date.
class TasteProfileService {
  TasteProfileService();

  static const String _kTasteEntries = 'musify_taste_entries_v1';
  static const String _kSyncedUris = 'musify_taste_synced_uris_v1';
  static const String _kTastePlaylistId = 'musify_taste_playlist_id_v1';
  static const String _kShareEnabled = 'musify_share_taste_spotify_v1';
  static const String tastePlaylistName = 'Musify Listening History';

  SharedPreferences? _prefs;
  Future<SharedPreferences> _getPrefs() async =>
      _prefs ??= await SharedPreferences.getInstance();

  Future<bool> getShareTasteWithSpotify() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_kShareEnabled) ?? true;
  }

  Future<void> setShareTasteWithSpotify(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_kShareEnabled, value);
  }

  Future<List<TasteListenEntry>> getEntries() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_kTasteEntries);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map(TasteListenEntry.fromJson)
          .where((e) => e.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<MusifyTrack>> getTopListenedTracks({int limit = 20}) async {
    final entries = await getEntries();
    entries.sort((a, b) {
      final scoreCmp = b.playCount.compareTo(a.playCount);
      if (scoreCmp != 0) return scoreCmp;
      return b.lastPlayedMs.compareTo(a.lastPlayedMs);
    });
    return entries.take(limit).map((e) => e.toMusifyTrack()).toList();
  }

  Future<List<String>> getTopArtists({int limit = 8}) async {
    final entries = await getEntries();
    final weights = <String, int>{};
    for (final entry in entries) {
      for (final artist in entry.artists) {
        final trimmed = artist.trim();
        if (trimmed.isEmpty) continue;
        weights[trimmed] = (weights[trimmed] ?? 0) + entry.playCount;
      }
    }
    final sorted = weights.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(limit).map((e) => e.key).toList();
  }

  static bool isValidSpotifyTrackUri(String? uri) {
    if (uri == null) return false;
    return RegExp(r'^spotify:track:[A-Za-z0-9]{15,30}$').hasMatch(uri);
  }

  Future<void> recordListen(
    MusifyTrack track, {
    SpotifyApiService? spotifyApi,
    String? currentUserId,
  }) async {
    final prefs = await _getPrefs();
    final list = List<TasteListenEntry>.from(await getEntries());

    var spotifyUri = isValidSpotifyTrackUri(track.spotifyUri)
        ? track.spotifyUri
        : (RegExp(r'^[A-Za-z0-9]{22}$').hasMatch(track.id)
            ? 'spotify:track:${track.id}'
            : null);

    // If played directly from Radio Javan / YouTube Search, resolve the canonical
    // Spotify URI quietly so Spotify taste recommendations can use it too.
    if (spotifyUri == null && spotifyApi != null && currentUserId != null) {
      spotifyUri = await _resolveCanonicalSpotifyUri(track, spotifyApi);
    }

    final normTitle = StringNormalizer.cleanSimple(track.title);
    final idx = list.indexWhere(
      (e) =>
          (spotifyUri != null && e.spotifyUri == spotifyUri) ||
          (e.trackId == track.id) ||
          StringNormalizer.cleanSimple(e.title) == normTitle &&
              StringNormalizer.cleanSimple(e.artists.firstOrNull ?? '') ==
                  StringNormalizer.cleanSimple(track.primaryArtist),
    );

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (idx >= 0) {
      final prev = list[idx];
      list[idx] = TasteListenEntry(
        trackId: prev.trackId,
        title: track.title,
        artists: track.artists.isNotEmpty ? track.artists : prev.artists,
        playCount: prev.playCount + 1,
        lastPlayedMs: nowMs,
        artworkUrl: track.artworkUrl ?? prev.artworkUrl,
        spotifyUri: spotifyUri ?? prev.spotifyUri,
      );
    } else {
      list.insert(
        0,
        TasteListenEntry(
          trackId: track.id,
          title: track.title,
          artists: track.artists,
          playCount: 1,
          lastPlayedMs: nowMs,
          artworkUrl: track.artworkUrl,
          spotifyUri: spotifyUri,
        ),
      );
    }

    list.sort((a, b) => b.lastPlayedMs.compareTo(a.lastPlayedMs));
    final trimmed = list.take(150).toList();
    await prefs.setString(
      _kTasteEntries,
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );

    if (spotifyUri != null &&
        spotifyApi != null &&
        currentUserId != null &&
        await getShareTasteWithSpotify()) {
      await _syncSingleUriToSpotifyPlaylist(
        spotifyUri: spotifyUri,
        spotifyApi: spotifyApi,
        userId: currentUserId,
      );
    }
  }

  Future<String?> _resolveCanonicalSpotifyUri(
    MusifyTrack track,
    SpotifyApiService spotifyApi,
  ) async {
    try {
      final q = '${track.title} ${track.primaryArtist}'.trim();
      final res = await spotifyApi.search(q);
      for (final sp in res.tracks.take(4)) {
        final score = TrackMatchScorer.scoreCandidate(
          target: track,
          candidate: StreamCandidate(
            source: AudioSourceType.spotifyConnect,
            sourceId: sp.id,
            title: sp.title,
            artist: sp.artistDisplay,
            duration: sp.duration,
            matchScore: 0,
          ),
        );
        if (score.matchScore >= 0.78 && sp.spotifyUri != null) {
          return sp.spotifyUri;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _syncSingleUriToSpotifyPlaylist({
    required String spotifyUri,
    required SpotifyApiService spotifyApi,
    required String userId,
  }) async {
    try {
      final prefs = await _getPrefs();
      final synced = Set<String>.from(prefs.getStringList(_kSyncedUris) ?? const []);
      if (synced.contains(spotifyUri)) return;

      final playlistId = await _ensureTastePlaylistId(
        spotifyApi: spotifyApi,
        userId: userId,
      );
      if (playlistId == null) return;

      await spotifyApi.addTracksToPlaylist(playlistId, [spotifyUri]);
      synced.add(spotifyUri);
      await prefs.setStringList(_kSyncedUris, synced.take(400).toList());
    } catch (_) {}
  }

  Future<int> syncAllTasteToSpotify({
    required SpotifyApiService spotifyApi,
    required String userId,
  }) async {
    final prefs = await _getPrefs();
    final synced = Set<String>.from(prefs.getStringList(_kSyncedUris) ?? const []);
    final entries = await getEntries();
    final pendingUris = entries
        .map((e) => e.spotifyUri)
        .whereType<String>()
        .where((u) => isValidSpotifyTrackUri(u) && !synced.contains(u))
        .take(40)
        .toList();

    if (pendingUris.isEmpty) return 0;

    final playlistId = await _ensureTastePlaylistId(
      spotifyApi: spotifyApi,
      userId: userId,
    );
    if (playlistId == null) return 0;

    await spotifyApi.addTracksToPlaylist(playlistId, pendingUris);
    synced.addAll(pendingUris);
    await prefs.setStringList(_kSyncedUris, synced.take(400).toList());
    return pendingUris.length;
  }

  Future<String?> _ensureTastePlaylistId({
    required SpotifyApiService spotifyApi,
    required String userId,
  }) async {
    final prefs = await _getPrefs();
    final storedId = prefs.getString(_kTastePlaylistId);
    if (storedId != null && storedId.isNotEmpty) {
      return storedId;
    }

    final existing = await spotifyApi.getUserPlaylists(currentUserId: userId);
    for (final pl in existing) {
      if (pl.isOwnedByCurrentUser &&
          pl.name.toLowerCase() == tastePlaylistName.toLowerCase()) {
        await prefs.setString(_kTastePlaylistId, pl.id);
        return pl.id;
      }
    }

    final created = await spotifyApi.createPlaylist(
      userId: userId,
      name: tastePlaylistName,
      description:
          'Synced listening taste from Musify so Spotify recommends tracks & mixes for you.',
      isPublic: false,
    );
    await prefs.setString(_kTastePlaylistId, created.id);
    return created.id;
  }
}
