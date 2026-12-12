import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../models/music_models.dart';
import '../../models/stream_source.dart';
import '../stream/stream_resolver_service.dart';
import 'app_storage_service.dart';

class CachedAudioEntry {
  const CachedAudioEntry({
    required this.trackId,
    required this.filePath,
    required this.sizeBytes,
    required this.lastAccessedMs,
    required this.sourceKey,
    this.track,
  });

  final String trackId;
  final String filePath;
  final int sizeBytes;
  final int lastAccessedMs;
  final String sourceKey;
  final MusifyTrack? track;

  CachedAudioEntry copyWith({int? lastAccessedMs}) => CachedAudioEntry(
        trackId: trackId,
        filePath: filePath,
        sizeBytes: sizeBytes,
        lastAccessedMs: lastAccessedMs ?? this.lastAccessedMs,
        sourceKey: sourceKey,
        track: track,
      );

  Map<String, dynamic> toJson() => {
        'trackId': trackId,
        'filePath': filePath,
        'sizeBytes': sizeBytes,
        'lastAccessedMs': lastAccessedMs,
        'sourceKey': sourceKey,
        if (track != null) 'track': track!.toJson(),
      };

  factory CachedAudioEntry.fromJson(Map<String, dynamic> json) {
    final rawTrack = json['track'];
    return CachedAudioEntry(
      trackId: (json['trackId'] ?? '').toString(),
      filePath: (json['filePath'] ?? '').toString(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      lastAccessedMs: (json['lastAccessedMs'] as num?)?.toInt() ?? 0,
      sourceKey: (json['sourceKey'] ?? 'youtubeMusic').toString(),
      track: rawTrack is Map
          ? MusifyTrack.fromJson(Map<String, dynamic>.from(rawTrack))
          : null,
    );
  }
}

class AudioStorageStats {
  const AudioStorageStats({
    required this.cacheBytes,
    required this.cacheCount,
    required this.maxCacheBytes,
    required this.downloadBytes,
    required this.downloadCount,
  });

  final int cacheBytes;
  final int cacheCount;
  final int maxCacheBytes;
  final int downloadBytes;
  final int downloadCount;

  double get cacheUsageFraction =>
      maxCacheBytes <= 0 ? 0.0 : (cacheBytes / maxCacheBytes).clamp(0.0, 1.0);
}

class LocalAudioHit {
  const LocalAudioHit({
    required this.file,
    required this.isDownloaded,
    required this.source,
  });

  final File file;
  final bool isDownloaded;
  final AudioSourceType source;
}

/// Unified Spotify/Telegram-style local audio storage:
/// 1. **Auto Audio Cache** (`musify_audio_cache/`): temporary LRU-managed cache
///    for played songs so replays are 0ms and save mobile data.
/// 2. **Permanent Offline Downloads** (`musify_downloads/`): user-pinned songs
///    that are NEVER evicted by LRU and NEVER wiped by Clear Cache.
class AudioCacheService {
  AudioCacheService({
    this.cacheDirOverride,
    this.downloadsDirOverride,
    AppStorageService? storage,
    http.Client? httpClient,
  })  : _storage = storage ?? AppStorageService.instance,
        _http = httpClient ?? http.Client();

  static final AudioCacheService instance = AudioCacheService();

  static const int _minValidAudioBytes = 32 * 1024; // 32 KB

  final Directory? cacheDirOverride;
  final Directory? downloadsDirOverride;
  final AppStorageService _storage;
  final http.Client _http;

  Directory? _cacheDir;
  Directory? _downloadsDir;
  bool _initialized = false;
  final Map<String, CachedAudioEntry> _cacheIndex = {};
  final Map<String, CachedAudioEntry> _downloadsIndex = {};
  final Set<String> _inFlightCaches = {};
  final Set<String> _downloadingTrackIds = {};

  /// Bumps whenever cache or downloads change so UI widgets can rebuild cleanly.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void _bump() {
    revision.value = revision.value + 1;
  }

  bool isDownloading(String trackId) => _downloadingTrackIds.contains(trackId);

  bool isDownloadedSync(String trackId) {
    final entry = _downloadsIndex[trackId];
    if (entry == null) return false;
    return File(entry.filePath).existsSync();
  }

  bool isCachedSync(String trackId) {
    final entry = _cacheIndex[trackId];
    if (entry == null) return false;
    return File(entry.filePath).existsSync();
  }

  Future<void> ensureInitialized() async {
    if (_initialized || kIsWeb) return;
    try {
      final baseCache = cacheDirOverride ?? await getApplicationCacheDirectory();
      final baseDocs =
          downloadsDirOverride ?? await getApplicationDocumentsDirectory();
      _cacheDir = Directory('${baseCache.path}${Platform.pathSeparator}musify_audio_cache');
      _downloadsDir =
          Directory('${baseDocs.path}${Platform.pathSeparator}musify_downloads');
      if (!await _cacheDir!.exists()) {
        await _cacheDir!.create(recursive: true);
      }
      if (!await _downloadsDir!.exists()) {
        await _downloadsDir!.create(recursive: true);
      }
      await _loadIndex(_cacheDir!, 'cache_index.json', _cacheIndex);
      await _loadIndex(_downloadsDir!, 'downloads_index.json', _downloadsIndex);
      _initialized = true;
      _bump();
    } catch (e) {
      debugPrint('[MusifyCache] Init failed: $e');
    }
  }

  Future<void> _loadIndex(
    Directory dir,
    String fileName,
    Map<String, CachedAudioEntry> target,
  ) async {
    target.clear();
    final idxFile = File('${dir.path}${Platform.pathSeparator}$fileName');
    if (!await idxFile.exists()) return;
    try {
      final raw = await idxFile.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      var pruned = false;
      for (final kv in decoded.entries) {
        if (kv.value is! Map) continue;
        final entry = CachedAudioEntry.fromJson(
          Map<String, dynamic>.from(kv.value as Map),
        );
        final f = File(entry.filePath);
        if (entry.trackId.isNotEmpty &&
            await f.exists() &&
            await f.length() >= _minValidAudioBytes) {
          target[entry.trackId] = entry;
        } else {
          pruned = true;
        }
      }
      if (pruned) {
        await _saveIndex(dir, fileName, target);
      }
    } catch (_) {}
  }

  Future<void> _saveIndex(
    Directory dir,
    String fileName,
    Map<String, CachedAudioEntry> source,
  ) async {
    try {
      final idxFile = File('${dir.path}${Platform.pathSeparator}$fileName');
      final payload = <String, dynamic>{
        for (final kv in source.entries) kv.key: kv.value.toJson(),
      };
      await idxFile.writeAsString(jsonEncode(payload));
    } catch (_) {}
  }

  String _safeFileName(String trackId, String ext) {
    final hash = sha1.convert(utf8.encode(trackId)).toString();
    final cleanExt = ext.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    final finalExt = cleanExt.isEmpty ? 'm4a' : cleanExt;
    return '$hash.$finalExt';
  }

  /// Checks Permanent Downloads first, then Auto Cache.
  Future<LocalAudioHit?> getPlayableFile(String trackId) async {
    if (kIsWeb) return null;
    await ensureInitialized();

    final dl = _downloadsIndex[trackId];
    if (dl != null) {
      final f = File(dl.filePath);
      if (await f.exists() && await f.length() >= _minValidAudioBytes) {
        final src = AudioSourceTypeLabel.fromStorageKey(dl.sourceKey) ??
            AudioSourceType.youtubeMusic;
        return LocalAudioHit(file: f, isDownloaded: true, source: src);
      }
    }

    final cached = _cacheIndex[trackId];
    if (cached != null) {
      final f = File(cached.filePath);
      if (await f.exists() && await f.length() >= _minValidAudioBytes) {
        _cacheIndex[trackId] = cached.copyWith(
          lastAccessedMs: DateTime.now().millisecondsSinceEpoch,
        );
        unawaited(_saveIndex(_cacheDir!, 'cache_index.json', _cacheIndex));
        final src = AudioSourceTypeLabel.fromStorageKey(cached.sourceKey) ??
            AudioSourceType.youtubeMusic;
        return LocalAudioHit(file: f, isDownloaded: false, source: src);
      }
    }
    return null;
  }

  /// Lists all permanently downloaded tracks (newest first), 100% offline.
  Future<List<MusifyTrack>> getDownloadedTracks() async {
    if (kIsWeb) return const [];
    await ensureInitialized();
    final entries = _downloadsIndex.values.toList()
      ..sort((a, b) => b.lastAccessedMs.compareTo(a.lastAccessedMs));
    final tracks = <MusifyTrack>[];
    for (final e in entries) {
      if (e.track != null && File(e.filePath).existsSync()) {
        tracks.add(e.track!);
      }
    }
    return tracks;
  }

  /// Saves an already-downloaded local file (e.g. from `_LocalYouTubeProxy`)
  /// into the temporary Auto Cache with ZERO extra network bandwidth.
  Future<void> cacheFromLocalFile({
    required MusifyTrack track,
    required File sourceFile,
    required AudioSourceType source,
    String ext = 'm4a',
  }) async {
    if (kIsWeb) return;
    await ensureInitialized();
    if (_cacheDir == null) return;
    if (isDownloadedSync(track.id)) return;
    final enabled = await _storage.getAudioCacheEnabled();
    if (!enabled) return;
    if (!await sourceFile.exists()) return;
    final size = await sourceFile.length();
    if (size < _minValidAudioBytes) return;

    final destPath =
        '${_cacheDir!.path}${Platform.pathSeparator}${_safeFileName(track.id, ext)}';
    final tmpFile = File('$destPath.part');
    try {
      await sourceFile.copy(tmpFile.path);
      final destFile = File(destPath);
      if (await destFile.exists()) {
        await destFile.delete();
      }
      await tmpFile.rename(destPath);
      _cacheIndex[track.id] = CachedAudioEntry(
        trackId: track.id,
        filePath: destPath,
        sizeBytes: await destFile.length(),
        lastAccessedMs: DateTime.now().millisecondsSinceEpoch,
        sourceKey: source.storageKey,
        track: track,
      );
      await _evictCacheIfNeeded();
      await _saveIndex(_cacheDir!, 'cache_index.json', _cacheIndex);
      _bump();
      debugPrint(
        '[MusifyCache] Cached "${track.title}" (${(size / (1024 * 1024)).toStringAsFixed(1)} MB)',
      );
    } catch (e) {
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      debugPrint('[MusifyCache] Local copy failed for "${track.title}": $e');
    }
  }

  /// Background-caches a direct HTTP audio URL (skips HLS `.m3u8` playlists).
  Future<void> cacheFromUrl({
    required MusifyTrack track,
    required String url,
    required AudioSourceType source,
    Map<String, String> headers = const {},
  }) async {
    if (kIsWeb || url.isEmpty) return;
    await ensureInitialized();
    if (_cacheDir == null) return;
    if (isDownloadedSync(track.id) || isCachedSync(track.id)) return;
    if (_inFlightCaches.contains(track.id)) return;
    final enabled = await _storage.getAudioCacheEnabled();
    if (!enabled) return;
    if (url.toLowerCase().contains('.m3u8')) return;

    _inFlightCaches.add(track.id);
    try {
      final ext = _guessExtFromUrl(url);
      final destPath =
          '${_cacheDir!.path}${Platform.pathSeparator}${_safeFileName(track.id, ext)}';
      final written = await _downloadUrlToFile(
        url: url,
        destPath: destPath,
        headers: headers,
      );
      if (written >= _minValidAudioBytes) {
        _cacheIndex[track.id] = CachedAudioEntry(
          trackId: track.id,
          filePath: destPath,
          sizeBytes: written,
          lastAccessedMs: DateTime.now().millisecondsSinceEpoch,
          sourceKey: source.storageKey,
          track: track,
        );
        await _evictCacheIfNeeded();
        await _saveIndex(_cacheDir!, 'cache_index.json', _cacheIndex);
        _bump();
        debugPrint(
          '[MusifyCache] Cached "${track.title}" via ${source.name} (${(written / (1024 * 1024)).toStringAsFixed(1)} MB)',
        );
      }
    } finally {
      _inFlightCaches.remove(track.id);
    }
  }

  /// Permanently downloads a track to `musify_downloads/` so it stays offline
  /// forever and is NEVER evicted by LRU or cleared by Clear Cache.
  Future<bool> downloadTrack(
    MusifyTrack track, {
    required StreamResolverService resolver,
    String? activeStreamUrl,
    AudioSourceType? activeSource,
    Map<String, String> activeHeaders = const {},
  }) async {
    if (kIsWeb) return false;
    await ensureInitialized();
    if (_downloadsDir == null) return false;
    if (isDownloadedSync(track.id)) return true;
    if (_downloadingTrackIds.contains(track.id)) return false;

    _downloadingTrackIds.add(track.id);
    _bump();
    try {
      // Fast path 1: Promote existing Auto Cache file in 0ms with 0 bytes downloaded!
      final cached = _cacheIndex[track.id];
      if (cached != null) {
        final srcFile = File(cached.filePath);
        if (await srcFile.exists() &&
            await srcFile.length() >= _minValidAudioBytes) {
          final ext = cached.filePath.split('.').last;
          final destPath =
              '${_downloadsDir!.path}${Platform.pathSeparator}${_safeFileName(track.id, ext)}';
          final destFile = File(destPath);
          if (await destFile.exists()) await destFile.delete();
          await srcFile.copy(destPath);
          try {
            await srcFile.delete();
          } catch (_) {}
          _cacheIndex.remove(track.id);
          _downloadsIndex[track.id] = CachedAudioEntry(
            trackId: track.id,
            filePath: destPath,
            sizeBytes: await destFile.length(),
            lastAccessedMs: DateTime.now().millisecondsSinceEpoch,
            sourceKey: cached.sourceKey,
            track: track,
          );
          await _saveIndex(_cacheDir!, 'cache_index.json', _cacheIndex);
          await _saveIndex(
            _downloadsDir!,
            'downloads_index.json',
            _downloadsIndex,
          );
          debugPrint(
            '[MusifyDownloads] Promoted "${track.title}" from cache to permanent downloads (0 bytes)',
          );
          return true;
        }
      }

      // Fast path 2: Resolve stream (or reuse activeStreamUrl) and download permanently.
      var url = activeStreamUrl;
      var source = activeSource ?? track.originSource;
      var headers = activeHeaders;
      if (url == null || url.isEmpty || url.toLowerCase().contains('.m3u8')) {
        final resolved = await resolver.resolveForTrack(track);
        url = resolved.activeCandidate.streamUrl;
        source = resolved.activeCandidate.source;
        headers = resolved.activeCandidate.headers;
      }
      if (url == null || url.isEmpty || url.toLowerCase().contains('.m3u8')) {
        return false;
      }

      final ext = _guessExtFromUrl(url);
      final destPath =
          '${_downloadsDir!.path}${Platform.pathSeparator}${_safeFileName(track.id, ext)}';
      final written = await _downloadUrlToFile(
        url: url,
        destPath: destPath,
        headers: headers,
      );
      if (written < _minValidAudioBytes) return false;

      _downloadsIndex[track.id] = CachedAudioEntry(
        trackId: track.id,
        filePath: destPath,
        sizeBytes: written,
        lastAccessedMs: DateTime.now().millisecondsSinceEpoch,
        sourceKey: source.storageKey,
        track: track,
      );
      await _saveIndex(
        _downloadsDir!,
        'downloads_index.json',
        _downloadsIndex,
      );
      debugPrint(
        '[MusifyDownloads] Downloaded "${track.title}" (${(written / (1024 * 1024)).toStringAsFixed(1)} MB)',
      );
      return true;
    } catch (e) {
      debugPrint('[MusifyDownloads] Failed to download "${track.title}": $e');
      return false;
    } finally {
      _downloadingTrackIds.remove(track.id);
      _bump();
    }
  }

  Future<void> removeDownload(String trackId) async {
    if (kIsWeb) return;
    await ensureInitialized();
    final entry = _downloadsIndex.remove(trackId);
    if (entry != null) {
      try {
        final f = File(entry.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      await _saveIndex(
        _downloadsDir!,
        'downloads_index.json',
        _downloadsIndex,
      );
      _bump();
    }
  }

  /// Clears ONLY temporary Auto Cache files. Permanent downloads remain untouched!
  Future<void> clearAutoCache() async {
    if (kIsWeb) return;
    await ensureInitialized();
    if (_cacheDir == null) return;
    for (final entry in _cacheIndex.values) {
      try {
        final f = File(entry.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _cacheIndex.clear();
    await _saveIndex(_cacheDir!, 'cache_index.json', _cacheIndex);
    _bump();
  }

  Future<void> setMaxCacheMb(int maxMb) async {
    await _storage.setAudioCacheMaxMb(maxMb);
    await ensureInitialized();
    await _evictCacheIfNeeded();
    if (_cacheDir != null) {
      await _saveIndex(_cacheDir!, 'cache_index.json', _cacheIndex);
    }
    _bump();
  }

  Future<AudioStorageStats> getStats() async {
    if (kIsWeb) {
      return const AudioStorageStats(
        cacheBytes: 0,
        cacheCount: 0,
        maxCacheBytes: 500 * 1024 * 1024,
        downloadBytes: 0,
        downloadCount: 0,
      );
    }
    await ensureInitialized();
    final maxMb = await _storage.getAudioCacheMaxMb();
    var cacheBytes = 0;
    for (final e in _cacheIndex.values) {
      cacheBytes += e.sizeBytes;
    }
    var downloadBytes = 0;
    for (final e in _downloadsIndex.values) {
      downloadBytes += e.sizeBytes;
    }
    return AudioStorageStats(
      cacheBytes: cacheBytes,
      cacheCount: _cacheIndex.length,
      maxCacheBytes: maxMb * 1024 * 1024,
      downloadBytes: downloadBytes,
      downloadCount: _downloadsIndex.length,
    );
  }

  Future<void> _evictCacheIfNeeded() async {
    final maxMb = await _storage.getAudioCacheMaxMb();
    final maxBytes = maxMb * 1024 * 1024;
    var total = 0;
    for (final e in _cacheIndex.values) {
      total += e.sizeBytes;
    }
    if (total <= maxBytes) return;

    final sorted = _cacheIndex.values.toList()
      ..sort((a, b) => a.lastAccessedMs.compareTo(b.lastAccessedMs));
    for (final oldest in sorted) {
      if (total <= maxBytes) break;
      _cacheIndex.remove(oldest.trackId);
      total -= oldest.sizeBytes;
      try {
        final f = File(oldest.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      debugPrint('[MusifyCache] LRU evicted "${oldest.trackId}"');
    }
  }

  String _guessExtFromUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.mp3')) return 'mp3';
    if (lower.contains('.webm') || lower.contains('mime=audio%2fwebm')) {
      return 'webm';
    }
    if (lower.contains('.ogg')) return 'ogg';
    if (lower.contains('.flac')) return 'flac';
    return 'm4a';
  }

  Future<int> _downloadUrlToFile({
    required String url,
    required String destPath,
    Map<String, String> headers = const {},
  }) async {
    final tmpFile = File('$destPath.part');
    IOSink? sink;
    try {
      final req = http.Request('GET', Uri.parse(url));
      if (headers.isNotEmpty) {
        req.headers.addAll(headers);
      }
      final resp = await _http.send(req).timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.stream.drain<void>();
        return 0;
      }
      sink = tmpFile.openWrite();
      var total = 0;
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        total += chunk.length;
        // Cap single track file at 45 MB to guard against unexpected video streams.
        if (total > 45 * 1024 * 1024) {
          break;
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (total < _minValidAudioBytes) {
        if (await tmpFile.exists()) await tmpFile.delete();
        return 0;
      }
      final destFile = File(destPath);
      if (await destFile.exists()) {
        await destFile.delete();
      }
      await tmpFile.rename(destPath);
      return total;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      return 0;
    }
  }
}
