import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/music_models.dart';

/// System media session & Android foreground notification bridge powered by
/// [audio_service]. Keeps playback alive in the background and exposes Play,
/// Pause, Previous, Next, Seek, album art, and headset/lock-screen controls.
class MusifyAudioHandler extends BaseAudioHandler with SeekHandler {
  MusifyAudioHandler._();

  static MusifyAudioHandler? _instance;
  static MusifyAudioHandler? get instance => _instance;

  static bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  Future<void> Function()? onPlay;
  Future<void> Function()? onPause;
  Future<void> Function()? onSkipNext;
  Future<void> Function()? onSkipPrevious;
  Future<void> Function(Duration position)? onSeek;
  Future<void> Function()? onStop;

  String? _lastItemKey;

  static Future<MusifyAudioHandler?> ensureInitialized() async {
    if (!isSupportedPlatform) return null;
    if (_instance != null) return _instance;
    try {
      _instance = await AudioService.init<MusifyAudioHandler>(
        builder: MusifyAudioHandler._,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.example.musify.channel.audio',
          androidNotificationChannelName: 'Musify Playback',
          androidNotificationChannelDescription:
              'Background music playback and media controls',
          androidNotificationIcon: 'drawable/ic_stat_musify',
          androidNotificationOngoing: false,
          androidStopForegroundOnPause: false,
          androidShowNotificationBadge: false,
          notificationColor: Color(0xFF0F7B48),
          artDownscaleWidth: 320,
          artDownscaleHeight: 320,
        ),
      );
      debugPrint('[MusifyAudioService] Foreground media service initialized');
      return _instance;
    } catch (e) {
      debugPrint('[MusifyAudioService] Init skipped/failed: $e');
      return null;
    }
  }

  void bindCallbacks({
    required Future<void> Function() onPlay,
    required Future<void> Function() onPause,
    required Future<void> Function() onSkipNext,
    required Future<void> Function() onSkipPrevious,
    required Future<void> Function(Duration position) onSeek,
    required Future<void> Function() onStop,
  }) {
    this.onPlay = onPlay;
    this.onPause = onPause;
    this.onSkipNext = onSkipNext;
    this.onSkipPrevious = onSkipPrevious;
    this.onSeek = onSeek;
    this.onStop = onStop;
  }

  void updateNowPlayingTrack(
    MusifyTrack track, {
    Duration? duration,
    String? fallbackArtworkUrl,
  }) {
    final effectiveDur = (duration != null && duration > Duration.zero)
        ? duration
        : (track.duration > Duration.zero ? track.duration : null);
    final artStr = track.artworkUrl ?? fallbackArtworkUrl;
    final artUri = (artStr != null && artStr.isNotEmpty)
        ? Uri.tryParse(artStr)
        : null;
    final key = '${track.id}|${effectiveDur?.inSeconds ?? 0}|${artStr ?? ''}';
    if (_lastItemKey == key) return;
    _lastItemKey = key;

    mediaItem.add(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artistDisplay,
        album: track.albumName ?? 'Musify',
        duration: effectiveDur,
        artUri: artUri,
      ),
    );
  }

  void syncPlaybackState({
    required bool playing,
    required bool isResolving,
    required bool isBuffering,
    required Duration position,
    required Duration bufferedPosition,
    required bool hasPrevious,
    required bool hasNext,
    bool completed = false,
  }) {
    final processing = isResolving
        ? AudioProcessingState.loading
        : isBuffering
            ? AudioProcessingState.buffering
            : completed
                ? AudioProcessingState.completed
                : AudioProcessingState.ready;

    final controls = <MediaControl>[
      if (hasPrevious) MediaControl.skipToPrevious,
      playing ? MediaControl.pause : MediaControl.play,
      if (hasNext) MediaControl.skipToNext,
    ];

    final compactIndices = <int>[
      for (var i = 0; i < controls.length && i < 3; i++) i,
    ];

    playbackState.add(
      playbackState.value.copyWith(
        controls: controls,
        systemActions: const {
          MediaAction.play,
          MediaAction.pause,
          MediaAction.playPause,
          MediaAction.seek,
          MediaAction.skipToPrevious,
          MediaAction.skipToNext,
          MediaAction.stop,
        },
        androidCompactActionIndices: compactIndices,
        processingState: processing,
        playing: playing,
        updatePosition: position,
        bufferedPosition: bufferedPosition,
        speed: playing ? 1.0 : 0.0,
      ),
    );
  }

  @override
  Future<void> play() async {
    await onPlay?.call();
  }

  @override
  Future<void> pause() async {
    await onPause?.call();
  }

  @override
  Future<void> skipToNext() async {
    await onSkipNext?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    await onSkipPrevious?.call();
  }

  @override
  Future<void> seek(Duration position) async {
    await onSeek?.call(position);
  }

  @override
  Future<void> stop() async {
    await onStop?.call();
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        processingState: AudioProcessingState.idle,
        controls: const [],
      ),
    );
    await super.stop();
  }
}
