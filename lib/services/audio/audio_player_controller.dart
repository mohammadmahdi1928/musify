import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../models/music_models.dart';
import '../../models/stream_source.dart';
import '../../providers/app_providers.dart';
import '../storage/app_storage_service.dart';
import '../storage/audio_cache_service.dart';
import '../stream/stream_resolver_service.dart';
import 'musify_audio_handler.dart';

enum MusifyRepeatMode { off, all, one }

class PlayerUiState {
  const PlayerUiState({
    this.queue = const [],
    this.currentIndex = -1,
    this.resolvedStream,
    this.isPlaying = false,
    this.isBuffering = false,
    this.isResolving = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffleEnabled = false,
    this.repeatMode = MusifyRepeatMode.off,
    this.errorMessage,
    this.sleepTimerEndsAt,
  });

  final List<MusifyTrack> queue;
  final int currentIndex;
  final ResolvedStream? resolvedStream;
  final bool isPlaying;
  final bool isBuffering;
  final bool isResolving;
  final Duration position;
  final Duration duration;
  final bool shuffleEnabled;
  final MusifyRepeatMode repeatMode;
  final String? errorMessage;
  final DateTime? sleepTimerEndsAt;

  MusifyTrack? get currentTrack =>
      currentIndex >= 0 && currentIndex < queue.length
          ? queue[currentIndex]
          : null;

  bool get hasActiveTrack => currentTrack != null;

  PlayerUiState copyWith({
    List<MusifyTrack>? queue,
    int? currentIndex,
    ResolvedStream? resolvedStream,
    bool clearResolvedStream = false,
    bool? isPlaying,
    bool? isBuffering,
    bool? isResolving,
    Duration? position,
    Duration? duration,
    bool? shuffleEnabled,
    MusifyRepeatMode? repeatMode,
    String? errorMessage,
    bool clearError = false,
    DateTime? sleepTimerEndsAt,
    bool clearSleepTimer = false,
  }) {
    return PlayerUiState(
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      resolvedStream:
          clearResolvedStream ? null : (resolvedStream ?? this.resolvedStream),
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      isResolving: isResolving ?? this.isResolving,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      sleepTimerEndsAt: clearSleepTimer
          ? null
          : (sleepTimerEndsAt ?? this.sleepTimerEndsAt),
    );
  }
}

class AudioPlayerController extends Notifier<PlayerUiState> {
  AudioPlayerController({
    StreamResolverService? resolver,
    this.enablePlatformPlayer = true,
  }) : _injectedResolver = resolver;

  final StreamResolverService? _injectedResolver;
  final bool enablePlatformPlayer;
  late StreamResolverService _resolver;
  AudioPlayer? _audioPlayer;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;
  Timer? _sleepTimer;
  int _playEpoch = 0;
  int _loadedEpoch = -1;
  int _handledCompletedEpoch = -1;
  ProcessingState _lastProcessingState = ProcessingState.idle;
  String? _prefetchedTrackId;
  ResolvedStream? _prefetchedResolved;
  String? _prefetchingTrackId;
  Future<ResolvedStream?>? _prefetchFuture;
  bool _isRefreshingPrefetch = false;
  final Set<String> _failedPrefetchTrackIds = {};
  int _consecutiveErrorSkips = 0;
  bool _dataSaverMode = false;
  bool _dataSaverExplicitlySet = false;
  int? _scheduledNextIndex;
  String? _tasteRecordedTrackKey;
  bool _hasLoadedCurrentTrackInEngine = false;
  DateTime _lastSessionPersistAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastPersistedPositionSec = -1;
  DateTime? _trackLoadedAt;
  Duration _maxObservedPosition = Duration.zero;
  int _prematureCompleteRetries = 0;
  Timer? _desktopWatchdogTimer;
  Timer? _cacheDelayTimer;

  static bool get _isDesktopMediaKit =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux);

  @override
  PlayerUiState build() {
    _resolver = _injectedResolver ?? ref.watch(streamResolverServiceProvider);
    if (enablePlatformPlayer) {
      _initPlayer();
      unawaited(AudioCacheService.instance.ensureInitialized());
      unawaited(restorePlaybackSession());
    }
    unawaited(_loadDataSaverSetting());
    ref.onDispose(() {
      _posSub?.cancel();
      _durSub?.cancel();
      _stateSub?.cancel();
      _sleepTimer?.cancel();
      _desktopWatchdogTimer?.cancel();
      _cacheDelayTimer?.cancel();
      _audioPlayer?.dispose();
    });
    return const PlayerUiState();
  }

  Future<void> restorePlaybackSession() async {
    try {
      final saved = await AppStorageService.instance.getPlaybackSession();
      if (saved == null || state.queue.isNotEmpty) return;
      final rawQueue = saved['queue'];
      if (rawQueue is! List || rawQueue.isEmpty) return;

      final restoredQueue = <MusifyTrack>[];
      for (final item in rawQueue) {
        if (item is Map) {
          final track = MusifyTrack.fromJson(Map<String, dynamic>.from(item));
          if (track.id.isNotEmpty && track.title.isNotEmpty) {
            restoredQueue.add(track);
          }
        }
      }
      if (restoredQueue.isEmpty) return;

      final rawIdx = (saved['currentIndex'] as num?)?.toInt() ?? 0;
      final clampedIdx = rawIdx.clamp(0, restoredQueue.length - 1);
      final track = restoredQueue[clampedIdx];
      final savedDurMs = (saved['durationMs'] as num?)?.toInt() ?? 0;
      final duration = savedDurMs > 0
          ? Duration(milliseconds: savedDurMs)
          : track.duration;
      final savedPosMs = (saved['positionMs'] as num?)?.toInt() ?? 0;
      final clampedPosMs = duration.inMilliseconds > 0
          ? savedPosMs.clamp(0, duration.inMilliseconds)
          : savedPosMs.clamp(0, 1 << 30);
      final shuffle = (saved['shuffleEnabled'] as bool?) ?? false;
      final repeatName = saved['repeatMode']?.toString();
      final repeatMode = MusifyRepeatMode.values.firstWhere(
        (m) => m.name == repeatName,
        orElse: () => MusifyRepeatMode.off,
      );

      _hasLoadedCurrentTrackInEngine = false;
      state = state.copyWith(
        queue: restoredQueue,
        currentIndex: clampedIdx,
        position: Duration(milliseconds: clampedPosMs),
        duration: duration,
        shuffleEnabled: shuffle,
        repeatMode: repeatMode,
        isPlaying: false,
        isBuffering: false,
        isResolving: false,
        clearError: true,
      );
      _syncSystemNotification();
      debugPrint(
        '[MusifyPlayer] Restored playback session: "${track.title}" at ${clampedPosMs ~/ 1000}s (queue=${restoredQueue.length}, idx=$clampedIdx)',
      );
    } catch (e) {
      debugPrint('[MusifyPlayer] Failed to restore playback session: $e');
    }
  }

  Future<void> persistPlaybackSession() async {
    if (state.queue.isEmpty || state.currentIndex < 0) return;
    try {
      // Keep up to 150 tracks centered around currentIndex so even huge
      // playlists persist fast in SharedPreferences without losing upcoming songs.
      const maxSavedTracks = 150;
      var start = 0;
      var end = state.queue.length;
      if (state.queue.length > maxSavedTracks) {
        start = (state.currentIndex - 25).clamp(0, state.queue.length - maxSavedTracks);
        end = (start + maxSavedTracks).clamp(0, state.queue.length);
      }
      final sliced = state.queue.sublist(start, end);
      final adjustedIndex = (state.currentIndex - start).clamp(0, sliced.length - 1);

      _lastSessionPersistAt = DateTime.now();
      _lastPersistedPositionSec = state.position.inSeconds;

      await AppStorageService.instance.savePlaybackSession({
        'queue': sliced.map((t) => t.toJson()).toList(),
        'currentIndex': adjustedIndex,
        'positionMs': state.position.inMilliseconds,
        'durationMs': state.duration.inMilliseconds,
        'shuffleEnabled': state.shuffleEnabled,
        'repeatMode': state.repeatMode.name,
        'savedAtMs': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
  }

  Future<void> _loadDataSaverSetting() async {
    try {
      final saved = await AppStorageService.instance.getDataSaverMode();
      if (!_dataSaverExplicitlySet) {
        _dataSaverMode = saved;
      }
    } catch (_) {}
  }

  void setDataSaverMode(bool enabled) {
    _dataSaverExplicitlySet = true;
    _dataSaverMode = enabled;
  }

  void _initPlayer() {
    try {
      final player = AudioPlayer();
      _audioPlayer = player;
      _posSub = player.positionStream.listen(handlePositionProgress);
      _durSub = player.durationStream.listen((dur) {
        if (dur != null && dur > Duration.zero) {
          state = state.copyWith(duration: dur);
          _syncSystemNotification();
        }
      });
      _stateSub = player.playerStateStream.listen(handlePlayerStateChanged);
      MusifyAudioHandler.instance?.bindCallbacks(
        onPlay: () async {
          if (!state.isPlaying) {
            await togglePlayPause();
          }
        },
        onPause: () async {
          if (state.isPlaying) {
            await _audioPlayer?.pause();
          }
        },
        onSkipNext: skipNext,
        onSkipPrevious: skipPrevious,
        onSeek: seek,
        onStop: () async {
          await _audioPlayer?.stop();
          state = state.copyWith(isPlaying: false, position: Duration.zero);
        },
      );
    } catch (e) {
      debugPrint('[MusifyPlayer] AudioPlayer init skipped/failed: $e');
    }
  }

  void _syncSystemNotification({bool completed = false}) {
    final handler = MusifyAudioHandler.instance;
    final track = state.currentTrack;
    if (handler == null || track == null) return;
    handler.updateNowPlayingTrack(
      track,
      duration: state.duration,
      fallbackArtworkUrl: state.resolvedStream?.activeCandidate.artworkUrl,
    );
    final hasNext = state.currentIndex + 1 < state.queue.length ||
        state.repeatMode == MusifyRepeatMode.all ||
        state.shuffleEnabled;
    final hasPrev = state.queue.length > 1 || state.position.inSeconds > 4;
    handler.syncPlaybackState(
      playing: state.isPlaying,
      isResolving: state.isResolving,
      isBuffering: state.isBuffering,
      position: _audioPlayer?.position ?? state.position,
      bufferedPosition: _audioPlayer?.bufferedPosition ?? Duration.zero,
      hasPrevious: hasPrev,
      hasNext: hasNext,
      completed: completed,
    );
  }

  @visibleForTesting
  void handlePlayerStateChanged(PlayerState ps) {
    final prevState = _lastProcessingState;
    _lastProcessingState = ps.processingState;
    final buffering = ps.processingState == ProcessingState.loading ||
        ps.processingState == ProcessingState.buffering;
    state = state.copyWith(
      isPlaying: ps.playing,
      isBuffering: buffering,
    );
    _syncSystemNotification(
      completed: ps.processingState == ProcessingState.completed,
    );
    if (ps.processingState == ProcessingState.completed &&
        prevState != ProcessingState.completed) {
      unawaited(_handleTrackCompleted(_playEpoch));
    }
  }

  @visibleForTesting
  void handlePositionProgress(Duration pos) {
    if (pos > _maxObservedPosition) {
      _maxObservedPosition = pos;
    }
    state = state.copyWith(position: pos);
    final now = DateTime.now();
    if (enablePlatformPlayer &&
        state.currentTrack != null &&
        !state.isResolving &&
        (pos.inSeconds - _lastPersistedPositionSec).abs() >= 3 &&
        now.difference(_lastSessionPersistAt) >= const Duration(seconds: 3)) {
      unawaited(persistPlaybackSession());
    }
    final track = state.currentTrack;
    if (track != null &&
        state.isPlaying &&
        !state.isResolving &&
        pos >= const Duration(seconds: 20)) {
      final key = '$_playEpoch:${track.id}';
      if (_tasteRecordedTrackKey != key) {
        _tasteRecordedTrackKey = key;
        unawaited(_recordListeningTaste(track));
      }
    }

    final dur = state.duration;
    if (!state.isPlaying ||
        state.isResolving ||
        dur < const Duration(seconds: 12)) {
      return;
    }
    final remaining = dur - pos;
    // Default mode: prefetch early at >= 5s (or within 35s of end) for zero wait.
    // Data Saver mode: delay prefetch until <= 20s remaining so skipped tracks don't burn data.
    final inPrefetchWindow = _dataSaverMode
        ? (remaining <= const Duration(seconds: 20) &&
            remaining >= Duration.zero)
        : (pos >= const Duration(seconds: 5) ||
            (remaining <= const Duration(seconds: 35) &&
                remaining >= Duration.zero));
    if (inPrefetchWindow) {
      unawaited(_prefetchUpcomingTrack());
    }

    // Proactively refresh prefetched SoundCloud CloudFront URLs ~20s before track end
    // so transition requires zero network refresh delay.
    if (remaining <= const Duration(seconds: 20) &&
        remaining >= Duration.zero &&
        _prefetchedResolved != null &&
        _prefetchedTrackId != null &&
        _prefetchedResolved!.activeCandidate.source ==
            AudioSourceType.soundCloud &&
        DateTime.now().difference(_prefetchedResolved!.resolvedAt) >
            const Duration(seconds: 75)) {
      unawaited(_refreshPrefetchedSoundCloudUrl());
    }
  }

  Future<void> _recordListeningTaste(MusifyTrack track) async {
    try {
      final taste = ref.read(tasteProfileServiceProvider);
      final api = ref.read(spotifyApiServiceProvider);
      final userId = ref.read(authSessionProvider).user?.id;
      await taste.recordListen(
        track,
        spotifyApi: api,
        currentUserId: userId,
      );
    } catch (_) {}
  }

  int? _resolveUpcomingIndex({bool assignShuffle = false}) {
    if (state.queue.isEmpty) return null;
    if (state.repeatMode == MusifyRepeatMode.one) return null;

    if (state.shuffleEnabled && state.queue.length > 1) {
      final cachedIdx = _scheduledNextIndex;
      if (cachedIdx != null &&
          cachedIdx >= 0 &&
          cachedIdx < state.queue.length &&
          cachedIdx != state.currentIndex) {
        return cachedIdx;
      }
      if (!assignShuffle) return null;
      final rnd = Random();
      var nextIdx = state.currentIndex;
      while (nextIdx == state.currentIndex) {
        nextIdx = rnd.nextInt(state.queue.length);
      }
      _scheduledNextIndex = nextIdx;
      return nextIdx;
    }

    if (state.currentIndex + 1 < state.queue.length) {
      return state.currentIndex + 1;
    }
    if (state.repeatMode == MusifyRepeatMode.all) {
      return 0;
    }
    return null;
  }

  void _clearPrefetch() {
    _prefetchedTrackId = null;
    _prefetchedResolved = null;
    _prefetchingTrackId = null;
    _prefetchFuture = null;
    _scheduledNextIndex = null;
  }

  Future<void> _prefetchUpcomingTrack() async {
    final upcomingIdx = _resolveUpcomingIndex(assignShuffle: true);
    if (upcomingIdx == null) return;

    final upcomingTrack = state.queue[upcomingIdx];
    if (upcomingTrack.id == state.currentTrack?.id) return;
    if (_prefetchedTrackId == upcomingTrack.id ||
        _prefetchingTrackId == upcomingTrack.id ||
        _failedPrefetchTrackIds.contains(upcomingTrack.id)) {
      return;
    }

    _prefetchingTrackId = upcomingTrack.id;
    final epoch = _playEpoch;
    final future = () async {
      try {
        debugPrint(
          '[MusifyPlayer] Prefetching next "${upcomingTrack.title}" in background',
        );
        final resolved = await _resolver.resolveForTrack(upcomingTrack);
        if (epoch == _playEpoch &&
            state.queue.any((t) => t.id == upcomingTrack.id)) {
          _prefetchedTrackId = upcomingTrack.id;
          _prefetchedResolved = resolved;
          debugPrint(
            '[MusifyPlayer] Prefetched next "${upcomingTrack.title}" via ${resolved.activeCandidate.source.name}',
          );
          return resolved;
        }
        // If playback already advanced to this exact track while prefetch was in-flight,
        // still return the resolved result so _loadAndPlayCurrent can reuse it immediately.
        if (state.currentTrack?.id == upcomingTrack.id) {
          debugPrint(
            '[MusifyPlayer] Completed in-flight prefetch for active "${upcomingTrack.title}" via ${resolved.activeCandidate.source.name}',
          );
          return resolved;
        }
        return null;
      } catch (e) {
        _failedPrefetchTrackIds.add(upcomingTrack.id);
        debugPrint(
          '[MusifyPlayer] Prefetch failed for "${upcomingTrack.title}": $e',
        );
        // Prefetch is best-effort; playback of current track continues unaffected.
        return null;
      } finally {
        if (_prefetchingTrackId == upcomingTrack.id) {
          _prefetchingTrackId = null;
          _prefetchFuture = null;
        }
      }
    }();
    _prefetchFuture = future;
    await future;
  }

  Future<void> _refreshPrefetchedSoundCloudUrl() async {
    if (_isRefreshingPrefetch) return;
    final trackId = _prefetchedTrackId;
    final current = _prefetchedResolved;
    if (trackId == null || current == null) return;

    _isRefreshingPrefetch = true;
    final epoch = _playEpoch;
    try {
      final refreshedUrl =
          await _resolver.resolveCandidateUrl(current.activeCandidate);
      if (refreshedUrl != null &&
          refreshedUrl.isNotEmpty &&
          epoch == _playEpoch &&
          _prefetchedTrackId == trackId) {
        _prefetchedResolved = ResolvedStream(
          activeCandidate:
              current.activeCandidate.copyWith(streamUrl: refreshedUrl),
          allCandidates: current.allCandidates,
          resolvedAt: DateTime.now(),
        );
        debugPrint(
          '[MusifyPlayer] Refreshed prefetched SoundCloud URL for $trackId ahead of transition',
        );
      }
    } catch (_) {
      // Best-effort; _loadAndPlayCurrent still has a fallback refresh if needed.
    } finally {
      _isRefreshingPrefetch = false;
    }
  }

  Future<void> playTracks(
    List<MusifyTrack> tracks, {
    int startIndex = 0,
  }) async {
    if (tracks.isEmpty) return;
    _clearPrefetch();
    _failedPrefetchTrackIds.clear();
    _consecutiveErrorSkips = 0;
    final clampedIndex = startIndex.clamp(0, tracks.length - 1);
    state = state.copyWith(
      queue: List<MusifyTrack>.from(tracks),
      currentIndex: clampedIndex,
      clearError: true,
    );
    if (enablePlatformPlayer) {
      unawaited(persistPlaybackSession());
    }
    await _loadAndPlayCurrent();
  }

  Future<void> playSingleTrack(MusifyTrack track) async {
    await playTracks([track], startIndex: 0);
  }

  void addToQueue(MusifyTrack track) {
    final updated = List<MusifyTrack>.from(state.queue)..add(track);
    if (state.currentIndex == -1) {
      unawaited(playTracks(updated, startIndex: 0));
    } else {
      state = state.copyWith(queue: updated);
      if (enablePlatformPlayer) {
        unawaited(persistPlaybackSession());
      }
    }
  }

  /// Appends related radio tracks behind [anchorTrackId] when a user opens a
  /// single shared track, giving Spotify-style continuous playback.
  void appendRelatedTracksIfActive(
    String anchorTrackId,
    List<MusifyTrack> related,
  ) {
    if (related.isEmpty) return;
    if (state.currentTrack?.id != anchorTrackId) return;

    final existingIds = state.queue.map((t) => t.id).toSet();
    final existingKeys = state.queue
        .map(
          (t) =>
              '${t.title.trim().toLowerCase()}|${t.primaryArtist.trim().toLowerCase()}',
        )
        .toSet();

    final toAdd = <MusifyTrack>[];
    for (final track in related) {
      if (track.id.isEmpty || existingIds.contains(track.id)) continue;
      final key =
          '${track.title.trim().toLowerCase()}|${track.primaryArtist.trim().toLowerCase()}';
      if (!existingKeys.add(key)) continue;
      existingIds.add(track.id);
      toAdd.add(track);
      if (toAdd.length >= 15) break;
    }

    if (toAdd.isEmpty) return;
    final updated = List<MusifyTrack>.from(state.queue)..addAll(toAdd);
    state = state.copyWith(queue: updated);
    if (enablePlatformPlayer) {
      unawaited(persistPlaybackSession());
    }
    debugPrint(
      '[MusifyPlayer] Appended ${toAdd.length} related radio tracks after "$anchorTrackId"',
    );
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= state.queue.length) return;
    if (index == state.currentIndex) return;
    final removedTrack = state.queue[index];
    if (_prefetchedTrackId == removedTrack.id || state.shuffleEnabled) {
      _clearPrefetch();
    } else if (_scheduledNextIndex != null && _scheduledNextIndex! > index) {
      _scheduledNextIndex = _scheduledNextIndex! - 1;
    }
    final updated = List<MusifyTrack>.from(state.queue)..removeAt(index);
    final newIndex =
        index < state.currentIndex ? state.currentIndex - 1 : state.currentIndex;
    state = state.copyWith(queue: updated, currentIndex: newIndex);
    if (enablePlatformPlayer) {
      unawaited(persistPlaybackSession());
    }
  }

  Future<void> switchCandidate(StreamCandidate candidate) async {
    final track = state.currentTrack;
    if (track == null) return;
    await _loadAndPlayCurrent(forcedCandidate: candidate);
  }

  Future<void> discoverAlternativesForCurrentTrack() async {
    final track = state.currentTrack;
    final resolved = state.resolvedStream;
    if (track == null || resolved == null) return;
    final all = await _resolver.discoverAllCandidates(track);
    if (all.isEmpty || state.currentTrack?.id != track.id) return;
    final active = resolved.activeCandidate;
    final merged = <StreamCandidate>[
      active,
      ...all.where(
        (c) => !(c.source == active.source && c.sourceId == active.sourceId),
      ),
    ];
    state = state.copyWith(
      resolvedStream: ResolvedStream(
        activeCandidate: active,
        allCandidates: merged,
        resolvedAt: resolved.resolvedAt,
      ),
    );
  }

  Future<void> _loadAndPlayCurrent({
    StreamCandidate? forcedCandidate,
    Duration initialPosition = Duration.zero,
    bool bypassCache = false,
  }) async {
    final track = state.currentTrack;
    if (track == null) return;

    final epoch = ++_playEpoch;
    _scheduledNextIndex = null;
    _hasLoadedCurrentTrackInEngine = false;
    _trackLoadedAt = null;
    _maxObservedPosition = initialPosition;
    if (!bypassCache) {
      _prematureCompleteRetries = 0;
    }
    _desktopWatchdogTimer?.cancel();
    _cacheDelayTimer?.cancel();

    ResolvedStream? prefetchedHit;
    Future<ResolvedStream?>? inFlightPrefetch;
    if (forcedCandidate == null &&
        _prefetchedTrackId == track.id &&
        _prefetchedResolved != null) {
      prefetchedHit = _prefetchedResolved;
      debugPrint('[MusifyPlayer] Instant transition using prefetched ${track.title}');
    } else if (forcedCandidate == null &&
        _prefetchingTrackId == track.id &&
        _prefetchFuture != null) {
      inFlightPrefetch = _prefetchFuture;
    }
    _prefetchedTrackId = null;
    _prefetchedResolved = null;
    _prefetchingTrackId = null;
    _prefetchFuture = null;

    final prevStreamUrl = state.resolvedStream?.activeCandidate.streamUrl;
    if (_dataSaverMode &&
        prevStreamUrl != null &&
        prevStreamUrl != prefetchedHit?.activeCandidate.streamUrl) {
      _resolver.cancelStreamDownload(prevStreamUrl);
    }

    state = state.copyWith(
      isResolving: prefetchedHit == null,
      isBuffering: false,
      clearResolvedStream: prefetchedHit == null,
      position: initialPosition,
      duration: track.duration,
      clearError: true,
    );
    _syncSystemNotification();

    try {
      if (prefetchedHit == null) {
        await _audioPlayer?.stop();
      } else if (_audioPlayer?.playing == true) {
        await _audioPlayer?.pause();
      }
    } catch (_) {}

    try {
      // 0ms Offline / Local Cache fast path (Permanent Downloads first, then Auto Cache).
      if (enablePlatformPlayer &&
          _audioPlayer != null &&
          forcedCandidate == null &&
          !bypassCache) {
        final localHit =
            await AudioCacheService.instance.getPlayableFile(track.id);
        if (epoch != _playEpoch) return;
        if (localHit != null) {
          final localCandidate = StreamCandidate(
            source: localHit.source,
            sourceId: track.id,
            title: track.title,
            artist: track.artistDisplay,
            duration: track.duration,
            matchScore: 1.0,
            artworkUrl: track.artworkUrl,
            streamUrl: Uri.file(localHit.file.path).toString(),
            isOfficialChannel: true,
            matchNotes: localHit.isDownloaded
                ? 'Offline download'
                : 'Cached locally',
          );
          final localResolved = ResolvedStream(
            activeCandidate: localCandidate,
            allCandidates: [localCandidate],
            resolvedAt: DateTime.now(),
          );
          try {
            debugPrint(
              '[MusifyPlayer] Playing "${track.title}" from ${localHit.isDownloaded ? "offline download" : "local cache"}: ${localHit.file.path}',
            );
            await _audioPlayer!.setAudioSource(
              AudioSource.file(localHit.file.path),
              initialPosition: initialPosition,
            );
            if (epoch != _playEpoch) return;
            _loadedEpoch = epoch;
            _trackLoadedAt = DateTime.now();
            _hasLoadedCurrentTrackInEngine = true;
            _consecutiveErrorSkips = 0;
            state = state.copyWith(
              isResolving: false,
              resolvedStream: localResolved,
            );
            if (_isDesktopMediaKit) {
              await _audioPlayer!.play();
              _scheduleDesktopPlayWatchdog(epoch);
            } else {
              unawaited(_audioPlayer!.play());
            }
            _syncSystemNotification();
            return;
          } catch (e) {
            debugPrint(
              '[MusifyPlayer] Local file playback failed, falling back to stream: $e',
            );
          }
        }
      }

      final awaitedPrefetch = bypassCache
          ? null
          : (prefetchedHit ??
              (inFlightPrefetch != null ? await inFlightPrefetch : null));
      ResolvedStream resolved;
      if (awaitedPrefetch != null) {
        resolved = awaitedPrefetch;
      } else {
        try {
          resolved = await _resolver.resolveForTrack(
            track,
            forcedCandidate: forcedCandidate,
            bypassCache: bypassCache,
          );
        } catch (e) {
          if (epoch != _playEpoch) return;
          if (track.directCandidate != null && forcedCandidate == null) {
            debugPrint(
              '[MusifyPlayer] Direct ${track.directCandidate!.source.name} failed ($e); falling back to multi-source resolver',
            );
            resolved = await _resolver.resolveForTrack(
              track,
              bypassCache: true,
            );
          } else {
            rethrow;
          }
        }
      }
      if (epoch != _playEpoch) return;

      // Refresh signed SoundCloud CloudFront URL if prefetched > 75s ago
      // (avoids ~120s CloudFront policy expiry without re-searching any source).
      if (awaitedPrefetch != null &&
          resolved.activeCandidate.source == AudioSourceType.soundCloud &&
          DateTime.now().difference(resolved.resolvedAt) >
              const Duration(seconds: 75)) {
        final refreshedUrl =
            await _resolver.resolveCandidateUrl(resolved.activeCandidate);
        if (epoch != _playEpoch) return;
        if (refreshedUrl != null && refreshedUrl.isNotEmpty) {
          resolved = ResolvedStream(
            activeCandidate:
                resolved.activeCandidate.copyWith(streamUrl: refreshedUrl),
            allCandidates: resolved.allCandidates,
            resolvedAt: DateTime.now(),
          );
        }
      }

      state = state.copyWith(
        resolvedStream: resolved,
        isResolving: false,
      );

      final active = resolved.activeCandidate;
      if (active.source == AudioSourceType.spotifyConnect) {
        // Remote Spotify Connect device handles audio output.
        state = state.copyWith(isPlaying: true, isBuffering: false);
        return;
      }

      final url = active.streamUrl;
      if (url == null || url.isEmpty) {
        throw StreamResolutionException('Stream URL was empty.');
      }

      if (_audioPlayer != null) {
        final candidatesToAttempt = <StreamCandidate>[
          active,
          ...resolved.allCandidates
              .where(
                (c) =>
                    !(c.source == active.source &&
                        c.sourceId == active.sourceId) &&
                    c.source != AudioSourceType.spotifyConnect,
              )
              .take(3),
        ];

        Object? lastError;
        var started = false;
        final attemptedKeys = <String>{};

        Future<bool> attemptCandidates(List<StreamCandidate> list, ResolvedStream currentResolved) async {
          for (var i = 0; i < list.length; i++) {
            if (epoch != _playEpoch) return true;
            var candidate = list[i];
            final key = '${candidate.source.name}:${candidate.sourceId}';
            if (!attemptedKeys.add(key)) continue;

            var candUrl = candidate.streamUrl;
            if (candUrl == null || candUrl.isEmpty || i > 0) {
              candUrl = await _resolver.resolveCandidateUrl(candidate);
              if (candUrl != null) {
                candidate = candidate.copyWith(streamUrl: candUrl);
              }
            }
            if (candUrl == null || candUrl.isEmpty) continue;

            try {
              debugPrint(
                '[MusifyPlayer] Attempting ${candidate.source.name}: $candUrl',
              );
              final loadFuture = _audioPlayer!.setAudioSource(
                AudioSource.uri(
                  Uri.parse(candUrl),
                  headers: candidate.headers.isEmpty ? null : candidate.headers,
                ),
                initialPosition: initialPosition,
              );
              if (_isDesktopMediaKit) {
                await loadFuture.timeout(const Duration(seconds: 15));
              } else {
                await loadFuture;
              }
              if (epoch != _playEpoch) return true;
              _loadedEpoch = epoch;
              _trackLoadedAt = DateTime.now();
              _hasLoadedCurrentTrackInEngine = true;
              _consecutiveErrorSkips = 0;
              state = state.copyWith(
                resolvedStream: ResolvedStream(
                  activeCandidate: candidate,
                  allCandidates: currentResolved.allCandidates,
                  resolvedAt: currentResolved.resolvedAt,
                ),
              );
              if (_isDesktopMediaKit) {
                await _audioPlayer!.play();
                _scheduleDesktopPlayWatchdog(epoch);
              } else {
                unawaited(_audioPlayer!.play());
              }
              _syncSystemNotification();
              // Delay background disk caching slightly so the player gets 100%
              // uncontested bandwidth/proxy throughput during initial startup.
              final isLocalLoopback = candUrl.startsWith('http://127.0.0.1:');
              if (!candUrl.startsWith('file://') &&
                  (isLocalLoopback || !_dataSaverMode)) {
                final cacheUrl = candUrl;
                final cacheSource = candidate.source;
                final cacheHeaders = candidate.headers;
                _cacheDelayTimer?.cancel();
                _cacheDelayTimer = Timer(const Duration(seconds: 3), () {
                  if (epoch != _playEpoch) return;
                  unawaited(
                    AudioCacheService.instance.cacheFromUrl(
                      track: track,
                      url: cacheUrl,
                      source: cacheSource,
                      headers: cacheHeaders,
                    ),
                  );
                });
              }
              return true;
            } catch (e) {
              debugPrint(
                '[MusifyPlayer] Failed ${candidate.source.name}: $e',
              );
              lastError = e;
              continue;
            }
          }
          return false;
        }

        started = await attemptCandidates(candidatesToAttempt, resolved);
        if (!started && epoch == _playEpoch && forcedCandidate == null) {
          // If playback failed (e.g. stale cached URL or single-source failure),
          // re-resolve without cache and try fresh candidates from other providers.
          final freshResolved = await _resolver.resolveForTrack(
            track,
            bypassCache: true,
          );
          if (epoch != _playEpoch) return;
          final fallbackList = <StreamCandidate>[
            freshResolved.activeCandidate,
            ...freshResolved.allCandidates.where(
              (c) => c.source != AudioSourceType.spotifyConnect,
            ),
          ];
          started = await attemptCandidates(fallbackList, freshResolved);
        }
        if (!started) {
          throw lastError ??
              StreamResolutionException('All stream candidates failed.');
        }
      } else {
        _loadedEpoch = epoch;
        _hasLoadedCurrentTrackInEngine = true;
        _consecutiveErrorSkips = 0;
        state = state.copyWith(isPlaying: true);
      }
    } catch (e) {
      if (epoch != _playEpoch) return;
      state = state.copyWith(
        isResolving: false,
        isBuffering: false,
        isPlaying: false,
        errorMessage: e.toString(),
      );
      final hasNext = state.queue.length > 1 &&
          (state.currentIndex + 1 < state.queue.length ||
              state.repeatMode == MusifyRepeatMode.all ||
              state.shuffleEnabled);
      if (forcedCandidate == null && hasNext && _consecutiveErrorSkips < 3) {
        _consecutiveErrorSkips++;
        debugPrint(
          '[MusifyPlayer] Track "${track.title}" unplayable; auto-skipping to next (attempt $_consecutiveErrorSkips/3)',
        );
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (epoch == _playEpoch) {
          unawaited(skipNext());
        }
      }
    }
  }

  Future<void> togglePlayPause() async {
    if (state.currentTrack == null) return;
    if (state.isResolving) return;

    if (state.errorMessage != null ||
        (_audioPlayer != null && !_hasLoadedCurrentTrackInEngine)) {
      await _loadAndPlayCurrent(initialPosition: state.position);
      return;
    }

    if (_audioPlayer == null) {
      state = state.copyWith(isPlaying: !state.isPlaying);
      return;
    }

    if (state.isPlaying) {
      await _audioPlayer!.pause();
      unawaited(persistPlaybackSession());
    } else {
      await _audioPlayer!.play();
    }
  }

  Future<void> seek(Duration position) async {
    final maxDur = state.duration;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (maxDur > Duration.zero && position > maxDur ? maxDur : position);
    state = state.copyWith(position: clamped);
    if (_hasLoadedCurrentTrackInEngine) {
      await _audioPlayer?.seek(clamped);
    }
    _syncSystemNotification();
    if (enablePlatformPlayer) {
      unawaited(persistPlaybackSession());
    }
  }

  Future<void> skipNext() async {
    if (state.queue.isEmpty) return;

    final nextIdx = _resolveUpcomingIndex(assignShuffle: true);
    if (nextIdx != null) {
      _scheduledNextIndex = null;
      state = state.copyWith(currentIndex: nextIdx);
      if (enablePlatformPlayer) {
        unawaited(persistPlaybackSession());
      }
      await _loadAndPlayCurrent();
    }
  }

  Future<void> skipPrevious() async {
    if (state.queue.isEmpty) return;
    if (state.position.inSeconds > 4) {
      await seek(Duration.zero);
      return;
    }
    if (state.currentIndex > 0) {
      state = state.copyWith(currentIndex: state.currentIndex - 1);
      await _loadAndPlayCurrent();
    } else if (state.repeatMode == MusifyRepeatMode.all) {
      state = state.copyWith(currentIndex: state.queue.length - 1);
      await _loadAndPlayCurrent();
    } else {
      await seek(Duration.zero);
    }
  }

  /// On Windows/Linux (`just_audio_media_kit` / `libmpv`), an HTTP stream can
  /// occasionally settle in `ready` at `0:00` until nudged. Automatically nudge
  /// playback so the user never has to drag the seekbar manually.
  void _scheduleDesktopPlayWatchdog(int epoch) {
    if (!enablePlatformPlayer || !_isDesktopMediaKit || _audioPlayer == null) {
      return;
    }
    _desktopWatchdogTimer?.cancel();
    _desktopWatchdogTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (epoch != _playEpoch || _audioPlayer == null) return;
      final player = _audioPlayer!;
      final pos = player.position;
      if (_maxObservedPosition <= const Duration(milliseconds: 100) &&
          pos <= const Duration(milliseconds: 100) &&
          (player.processingState == ProcessingState.ready ||
              player.processingState == ProcessingState.buffering)) {
        debugPrint(
          '[MusifyPlayer] Desktop libmpv 0:00 stall detected; nudging playback',
        );
        try {
          await player.seek(const Duration(milliseconds: 50));
          await player.play();
        } catch (_) {}
      }
    });
  }

  Future<void> _handleTrackCompleted(int completedEpoch) async {
    if (state.isResolving || state.currentTrack == null) return;
    if (completedEpoch != _playEpoch || completedEpoch != _loadedEpoch) {
      return;
    }
    // Guard against premature `libmpv` EOF/stream drops at 0:00-2s on full-length
    // tracks: retry the SAME track with fresh fallback candidates instead of
    // skipping a 100%-matched track!
    final loadedAt = _trackLoadedAt;
    final isPrematureDrop = enablePlatformPlayer &&
        _isDesktopMediaKit &&
        loadedAt != null &&
        DateTime.now().difference(loadedAt) < const Duration(seconds: 10) &&
        _maxObservedPosition < const Duration(seconds: 3) &&
        state.duration > const Duration(seconds: 12);
    if (isPrematureDrop && _prematureCompleteRetries < 1) {
      _prematureCompleteRetries++;
      debugPrint(
        '[MusifyPlayer] Premature Desktop EOF at ${_maxObservedPosition.inMilliseconds}ms for "${state.currentTrack!.title}"; retrying track instead of skipping',
      );
      unawaited(_loadAndPlayCurrent(bypassCache: true));
      return;
    }
    if (state.repeatMode == MusifyRepeatMode.one) {
      await seek(Duration.zero);
      await _audioPlayer?.play();
      return;
    }
    if (_handledCompletedEpoch == completedEpoch) return;
    _handledCompletedEpoch = completedEpoch;
    if (state.currentIndex + 1 < state.queue.length ||
        state.repeatMode == MusifyRepeatMode.all ||
        state.shuffleEnabled) {
      await skipNext();
    } else {
      state = state.copyWith(isPlaying: false, position: Duration.zero);
    }
  }

  void toggleShuffle() {
    _clearPrefetch();
    state = state.copyWith(shuffleEnabled: !state.shuffleEnabled);
    if (enablePlatformPlayer) {
      unawaited(persistPlaybackSession());
    }
  }

  void cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      MusifyRepeatMode.off => MusifyRepeatMode.all,
      MusifyRepeatMode.all => MusifyRepeatMode.one,
      MusifyRepeatMode.one => MusifyRepeatMode.off,
    };
    state = state.copyWith(repeatMode: next);
    if (enablePlatformPlayer) {
      unawaited(persistPlaybackSession());
    }
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    if (duration == null) {
      state = state.copyWith(clearSleepTimer: true);
      return;
    }
    final endsAt = DateTime.now().add(duration);
    state = state.copyWith(sleepTimerEndsAt: endsAt);
    _sleepTimer = Timer(duration, () {
      _audioPlayer?.pause();
      state = state.copyWith(isPlaying: false, clearSleepTimer: true);
    });
  }
}
