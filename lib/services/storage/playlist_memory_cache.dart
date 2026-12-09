import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../models/music_models.dart';

class _CachedTrackList {
  _CachedTrackList({
    required this.tracks,
    required this.storedAt,
  });

  final List<MusifyTrack> tracks;
  final DateTime storedAt;
}

/// RAM-aware LRU memory cache for opened playlists and albums.
/// Keeps tracklists instant on devices with sufficient memory, and automatically
/// disables/evicts caching on low-RAM devices or OS memory pressure signals.
class PlaylistMemoryCache with WidgetsBindingObserver {
  PlaylistMemoryCache({
    this.ttl = const Duration(minutes: 25),
    Future<Map<String, dynamic>?> Function()? memoryProbe,
    this.observeMemoryPressure = true,
  }) : _memoryProbe = memoryProbe ?? _defaultAndroidMemoryProbe {
    if (observeMemoryPressure) {
      try {
        WidgetsBinding.instance.addObserver(this);
      } catch (_) {}
    }
  }

  static const MethodChannel _deviceChannel =
      MethodChannel('com.example.musify/device_info');

  final Duration ttl;
  final Future<Map<String, dynamic>?> Function() _memoryProbe;
  final bool observeMemoryPressure;
  final LinkedHashMap<String, _CachedTrackList> _entries =
      LinkedHashMap<String, _CachedTrackList>();

  bool _probed = false;
  int _maxEntries = 0;

  @visibleForTesting
  int get maxEntries => _maxEntries;

  @visibleForTesting
  int get entryCount => _entries.length;

  static Future<Map<String, dynamic>?> _defaultAndroidMemoryProbe() async {
    if (kIsWeb || !Platform.isAndroid) {
      return {'totalMemMb': 8192, 'availMemMb': 4096, 'lowMemory': false};
    }
    try {
      final raw = await _deviceChannel
          .invokeMapMethod<String, dynamic>('getMemoryInfo');
      return raw;
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureCapacityConfigured() async {
    if (_probed) return;
    _probed = true;

    final info = await _memoryProbe();
    if (info == null) {
      _maxEntries = 0;
      return;
    }

    final totalMb = (info['totalMemMb'] as num?)?.toInt() ?? 0;
    final availMb = (info['availMemMb'] as num?)?.toInt() ?? 0;
    final lowMem = info['lowMemory'] == true;

    if (lowMem || totalMb < 2500 || availMb < 450) {
      _maxEntries = 0;
    } else if (totalMb >= 4000) {
      _maxEntries = 14;
    } else {
      _maxEntries = 4;
    }
  }

  List<MusifyTrack>? getTracks(String key) {
    final entry = _entries[key];
    if (entry == null) return null;

    if (DateTime.now().difference(entry.storedAt) > ttl) {
      _entries.remove(key);
      return null;
    }

    // Refresh LRU recency.
    _entries.remove(key);
    _entries[key] = entry;
    return entry.tracks;
  }

  Future<void> putTracks(String key, List<MusifyTrack> tracks) async {
    if (tracks.isEmpty) return;
    await _ensureCapacityConfigured();
    if (_maxEntries <= 0) {
      _entries.clear();
      return;
    }

    _entries.remove(key);
    _entries[key] = _CachedTrackList(
      tracks: List<MusifyTrack>.unmodifiable(tracks),
      storedAt: DateTime.now(),
    );

    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void invalidate(String key) {
    _entries.remove(key);
  }

  void clear() {
    _entries.clear();
  }

  @override
  void didHaveMemoryPressure() {
    _entries.clear();
  }

  void dispose() {
    _entries.clear();
    if (observeMemoryPressure) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
    }
  }
}
