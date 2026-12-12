import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/stream_source.dart';

class AppStorageService {
  AppStorageService._();

  static final AppStorageService instance = AppStorageService._();

  static const _kAccessToken = 'spotify_access_token';
  static const _kRefreshToken = 'spotify_refresh_token';
  static const _kExpiresAtMs = 'spotify_expires_at_ms';
  static const _kClientId = 'spotify_client_id';
  static const _kSpDcCookie = 'spotify_sp_dc';
  static const _kYouTubeCookies = 'youtube_auth_cookies';
  static const _kWebAccessToken = 'spotify_web_access_token';
  static const _kWebExpiresAtMs = 'spotify_web_expires_at_ms';
  static const _kWebClientId = 'spotify_web_client_id';
  static const _kClientToken = 'spotify_client_token';
  static const _kClientTokenExpiresAtMs = 'spotify_client_token_expires_at_ms';
  static const _kThemeMode = 'app_theme_mode';
  static const _kAppLocale = 'app_locale';
  static const _kPreferSpotifyConnect = 'prefer_spotify_connect';
  static const _kDataSaverMode = 'data_saver_mode';
  static const _kFallbackOrder = 'fallback_source_order_v2';
  static const _kMinMatchScore = 'min_match_score';
  static const _kRecentSearches = 'recent_searches';
  static const _kStreamMatchCache = 'stream_match_cache_v2';
  static const _kSoundCloudClientId = 'soundcloud_client_id';
  static const _kSoundCloudClientIdUpdatedAt = 'soundcloud_client_id_ts';
  static const _kPlaybackSession = 'playback_session_v1';
  static const _kAudioCacheEnabled = 'audio_cache_enabled';
  static const _kAudioCacheMaxMb = 'audio_cache_max_mb';

  SharedPreferences? _prefs;

  Future<SharedPreferences> _getPrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> _writeSecret(String key, String? value) async {
    final prefs = await _getPrefs();
    if (value == null || value.isEmpty) {
      await prefs.remove('sec_$key');
    } else {
      await prefs.setString('sec_$key', value);
    }
  }

  Future<String?> _readSecret(String key) async {
    final prefs = await _getPrefs();
    return prefs.getString('sec_$key');
  }

  Future<void> saveSpotifyTokens({
    required String accessToken,
    String? refreshToken,
    required DateTime expiresAt,
  }) async {
    await _writeSecret(_kAccessToken, accessToken);
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await _writeSecret(_kRefreshToken, refreshToken);
    }
    final prefs = await _getPrefs();
    await prefs.setInt(_kExpiresAtMs, expiresAt.millisecondsSinceEpoch);
  }

  Future<String?> getAccessToken() => _readSecret(_kAccessToken);

  Future<String?> getRefreshToken() => _readSecret(_kRefreshToken);

  Future<DateTime?> getTokenExpiry() async {
    final prefs = await _getPrefs();
    final ms = prefs.getInt(_kExpiresAtMs);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> clearSpotifySession() async {
    await _writeSecret(_kAccessToken, null);
    await _writeSecret(_kRefreshToken, null);
    await _writeSecret(_kSpDcCookie, null);
    await _writeSecret(_kWebAccessToken, null);
    await _writeSecret(_kClientToken, null);
    final prefs = await _getPrefs();
    await prefs.remove(_kExpiresAtMs);
    await prefs.remove(_kWebExpiresAtMs);
    await prefs.remove(_kWebClientId);
    await prefs.remove(_kClientTokenExpiresAtMs);
  }

  Future<void> saveWebSession({
    required String accessToken,
    required DateTime expiresAt,
    required String clientId,
  }) async {
    await _writeSecret(_kWebAccessToken, accessToken);
    final prefs = await _getPrefs();
    await prefs.setInt(_kWebExpiresAtMs, expiresAt.millisecondsSinceEpoch);
    await prefs.setString(_kWebClientId, clientId);
  }

  Future<({String token, DateTime? expiresAt, String? clientId})?>
      getWebSession() async {
    final token = await _readSecret(_kWebAccessToken);
    if (token == null || token.isEmpty) return null;
    final prefs = await _getPrefs();
    final ms = prefs.getInt(_kWebExpiresAtMs);
    final cid = prefs.getString(_kWebClientId);
    return (
      token: token,
      expiresAt: ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms),
      clientId: cid,
    );
  }

  Future<void> saveClientToken(String token, DateTime expiresAt) async {
    await _writeSecret(_kClientToken, token);
    final prefs = await _getPrefs();
    await prefs.setInt(
      _kClientTokenExpiresAtMs,
      expiresAt.millisecondsSinceEpoch,
    );
  }

  Future<String?> getValidClientToken() async {
    final token = await _readSecret(_kClientToken);
    if (token == null || token.isEmpty) return null;
    final prefs = await _getPrefs();
    final ms = prefs.getInt(_kClientTokenExpiresAtMs);
    if (ms == null) return null;
    if (DateTime.now().isAfter(
      DateTime.fromMillisecondsSinceEpoch(ms).subtract(const Duration(minutes: 5)),
    )) {
      return null;
    }
    return token;
  }

  Future<void> saveClientId(String clientId) =>
      _writeSecret(_kClientId, clientId.trim());

  Future<String?> getClientId() async {
    final saved = await _readSecret(_kClientId);
    if (saved != null && saved.trim().isNotEmpty) return saved.trim();
    const envClientId = String.fromEnvironment('SPOTIFY_CLIENT_ID');
    return envClientId.isEmpty ? null : envClientId;
  }

  Future<void> saveSpDcCookie(String? cookie) =>
      _writeSecret(_kSpDcCookie, cookie?.trim());

  Future<String?> getSpDcCookie() => _readSecret(_kSpDcCookie);

  Future<void> saveYouTubeCookies(String? cookies) =>
      _writeSecret(_kYouTubeCookies, cookies?.trim());

  Future<String?> getYouTubeCookies() => _readSecret(_kYouTubeCookies);

  Future<ThemeMode> getThemeMode() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_kThemeMode);
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await _getPrefs();
    await prefs.setString(_kThemeMode, mode.name);
  }

  Future<String> getAppLocale() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_kAppLocale);
    return raw == 'fa' ? 'fa' : 'en';
  }

  Future<void> setAppLocale(String languageCode) async {
    final prefs = await _getPrefs();
    await prefs.setString(_kAppLocale, languageCode == 'fa' ? 'fa' : 'en');
  }

  Future<bool> getPreferSpotifyConnect() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_kPreferSpotifyConnect) ?? false;
  }

  Future<void> setPreferSpotifyConnect(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_kPreferSpotifyConnect, value);
  }

  Future<bool> getDataSaverMode() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_kDataSaverMode) ?? false;
  }

  Future<void> setDataSaverMode(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_kDataSaverMode, value);
  }

  Future<List<AudioSourceType>> getFallbackOrder() async {
    final prefs = await _getPrefs();
    final raw = prefs.getStringList(_kFallbackOrder);
    const defaults = [
      AudioSourceType.youtubeMusic,
      AudioSourceType.jioSaavn,
      AudioSourceType.soundCloud,
      AudioSourceType.dailymotion,
      AudioSourceType.hearThis,
      AudioSourceType.archiveOrg,
      AudioSourceType.audius,
      AudioSourceType.radioJavan,
    ];
    if (raw == null || raw.isEmpty) {
      return defaults;
    }
    final parsed = raw
        .map(AudioSourceTypeLabel.fromStorageKey)
        .whereType<AudioSourceType>()
        .where((s) => s != AudioSourceType.spotifyConnect)
        .toList();
    if (parsed.isEmpty) {
      return defaults;
    }
    for (final d in defaults) {
      if (!parsed.contains(d)) {
        final rjIdx = parsed.indexOf(AudioSourceType.radioJavan);
        if (rjIdx >= 0 && d != AudioSourceType.radioJavan) {
          parsed.insert(rjIdx, d);
        } else {
          parsed.add(d);
        }
      }
    }
    return parsed;
  }

  Future<void> setFallbackOrder(List<AudioSourceType> order) async {
    final prefs = await _getPrefs();
    await prefs.setStringList(
      _kFallbackOrder,
      order.map((e) => e.storageKey).toList(),
    );
  }

  Future<double> getMinMatchScore() async {
    final prefs = await _getPrefs();
    return prefs.getDouble(_kMinMatchScore) ?? 0.55;
  }

  Future<void> setMinMatchScore(double score) async {
    final prefs = await _getPrefs();
    await prefs.setDouble(_kMinMatchScore, score.clamp(0.2, 0.95));
  }

  Future<List<String>> getRecentSearches() async {
    final prefs = await _getPrefs();
    return prefs.getStringList(_kRecentSearches) ?? const [];
  }

  Future<void> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    final current = List<String>.from(prefs.getStringList(_kRecentSearches) ?? const []);
    current.removeWhere((q) => q.toLowerCase() == trimmed.toLowerCase());
    current.insert(0, trimmed);
    if (current.length > 12) {
      current.removeRange(12, current.length);
    }
    await prefs.setStringList(_kRecentSearches, current);
  }

  Future<void> clearRecentSearches() async {
    final prefs = await _getPrefs();
    await prefs.remove(_kRecentSearches);
  }

  Future<void> cacheSoundCloudClientId(String clientId) async {
    final prefs = await _getPrefs();
    await prefs.setString(_kSoundCloudClientId, clientId);
    await prefs.setInt(
      _kSoundCloudClientIdUpdatedAt,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<String?> getCachedSoundCloudClientId() async {
    final prefs = await _getPrefs();
    final id = prefs.getString(_kSoundCloudClientId);
    final ts = prefs.getInt(_kSoundCloudClientIdUpdatedAt) ?? 0;
    if (id == null || id.isEmpty) return null;
    final age = DateTime.now().millisecondsSinceEpoch - ts;
    if (age > const Duration(hours: 12).inMilliseconds) return null;
    return id;
  }

  Future<void> cacheTrackCandidate(
    String trackKey,
    StreamCandidate candidate,
  ) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_kStreamMatchCache);
    final Map<String, dynamic> map =
        raw == null ? {} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    map[trackKey] = {
      'source': candidate.source.storageKey,
      'sourceId': candidate.sourceId,
      'title': candidate.title,
      'artist': candidate.artist,
      'durationMs': candidate.duration.inMilliseconds,
      'matchScore': candidate.matchScore,
      'artworkUrl': candidate.artworkUrl,
      'pageUrl': candidate.pageUrl,
      'isOfficialChannel': candidate.isOfficialChannel,
      'matchNotes': candidate.matchNotes,
      'cachedAt': DateTime.now().millisecondsSinceEpoch,
    };
    if (map.length > 250) {
      final oldestKey = map.keys.first;
      map.remove(oldestKey);
    }
    await prefs.setString(_kStreamMatchCache, jsonEncode(map));
  }

  Future<StreamCandidate?> getCachedTrackCandidate(String trackKey) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_kStreamMatchCache);
    if (raw == null) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final entry = map[trackKey] as Map<String, dynamic>?;
      if (entry == null) return null;
      final source = AudioSourceTypeLabel.fromStorageKey(entry['source']?.toString());
      if (source == null) return null;
      return StreamCandidate(
        source: source,
        sourceId: (entry['sourceId'] ?? '').toString(),
        title: (entry['title'] ?? '').toString(),
        artist: (entry['artist'] ?? '').toString(),
        duration: Duration(milliseconds: (entry['durationMs'] as num?)?.toInt() ?? 0),
        matchScore: (entry['matchScore'] as num?)?.toDouble() ?? 0.0,
        artworkUrl: entry['artworkUrl']?.toString(),
        pageUrl: entry['pageUrl']?.toString(),
        isOfficialChannel: (entry['isOfficialChannel'] as bool?) ?? false,
        matchNotes: (entry['matchNotes'] ?? '').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clearStreamMatchCache() async {
    final prefs = await _getPrefs();
    await prefs.remove(_kStreamMatchCache);
  }

  Future<void> savePlaybackSession(Map<String, dynamic> session) async {
    final prefs = await _getPrefs();
    await prefs.setString(_kPlaybackSession, jsonEncode(session));
  }

  Future<Map<String, dynamic>?> getPlaybackSession() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_kPlaybackSession);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearPlaybackSession() async {
    final prefs = await _getPrefs();
    await prefs.remove(_kPlaybackSession);
  }

  Future<bool> getAudioCacheEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_kAudioCacheEnabled) ?? true;
  }

  Future<void> setAudioCacheEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_kAudioCacheEnabled, enabled);
  }

  Future<int> getAudioCacheMaxMb() async {
    final prefs = await _getPrefs();
    return prefs.getInt(_kAudioCacheMaxMb) ?? 500;
  }

  Future<void> setAudioCacheMaxMb(int maxMb) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_kAudioCacheMaxMb, maxMb.clamp(100, 4096));
  }
}
