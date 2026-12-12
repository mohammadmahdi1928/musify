import 'dart:async';

import '../../core/utils/persian_artist_detector.dart';
import '../../core/utils/string_normalizer.dart';
import '../../models/music_models.dart';
import '../../models/stream_source.dart';
import '../spotify/spotify_api_service.dart';
import '../storage/app_storage_service.dart';
import 'archive_org_provider.dart';
import 'audius_provider.dart';
import 'dailymotion_provider.dart';
import 'hearthis_provider.dart';
import 'jiosaavn_provider.dart';
import 'radio_javan_provider.dart';
import 'soundcloud_provider.dart';
import 'track_match_scorer.dart';
import 'youtube_music_provider.dart';

class StreamResolutionException implements Exception {
  StreamResolutionException(this.message);
  final String message;

  @override
  String toString() => message;
}

class StreamResolverService {
  StreamResolverService({
    required this.spotifyApi,
    AppStorageService? storage,
    YouTubeMusicProvider? youtubeMusic,
    JioSaavnProvider? jioSaavn,
    RadioJavanProvider? radioJavan,
    SoundCloudProvider? soundCloud,
    DailymotionProvider? dailymotion,
    AudiusProvider? audius,
    ArchiveOrgProvider? archiveOrg,
    HearThisProvider? hearThis,
  })  : _storage = storage ?? AppStorageService.instance,
        _youtubeMusic = youtubeMusic ?? YouTubeMusicProvider(),
        _jioSaavn = jioSaavn ?? JioSaavnProvider(),
        _radioJavan = radioJavan ?? RadioJavanProvider(),
        _soundCloud = soundCloud ?? SoundCloudProvider(),
        _dailymotion = dailymotion ?? DailymotionProvider(),
        _audius = audius ?? AudiusProvider(),
        _archiveOrg = archiveOrg ?? ArchiveOrgProvider(),
        _hearThis = hearThis ?? HearThisProvider() {
    // Pre-warm SoundCloud's public client_id in background when using the real
    // provider so first-track SoundCloud fallback runs in ~0.4s instead of 6s.
    if (soundCloud == null) {
      _soundCloud.warmUp();
    }
  }

  void setYouTubeCookies(String? cookies) {
    _youtubeMusic.setUserCookies(cookies);
  }

  final SpotifyApiService spotifyApi;
  final AppStorageService _storage;
  final YouTubeMusicProvider _youtubeMusic;
  final JioSaavnProvider _jioSaavn;
  final RadioJavanProvider _radioJavan;
  final SoundCloudProvider _soundCloud;
  final DailymotionProvider _dailymotion;
  final AudiusProvider _audius;
  final ArchiveOrgProvider _archiveOrg;
  final HearThisProvider _hearThis;

  /// Resolves a FULL-LENGTH playable audio stream for [track]:
  /// - For Iranian/Persian tracks: searches Radio Javan first (`~0.3-0.5s`)
  ///   and continues with Radio Javan ONLY when match accuracy is `>= 80%`.
  ///   If under `80%`, drops Radio Javan and moves on to YouTube Music, SoundCloud, Audius.
  /// - For non-Iranian tracks: strictly searches YouTube Music -> SoundCloud -> Audius
  ///   FIRST and puts Radio Javan dead LAST (`>= 72%` required), never playing
  ///   unrelated low-confidence matches.
  Future<ResolvedStream> resolveForTrack(
    MusifyTrack track, {
    StreamCandidate? forcedCandidate,
    bool bypassCache = false,
  }) async {
    if (forcedCandidate != null) {
      final url = await resolveCandidateUrl(forcedCandidate);
      if (url != null) {
        final active = forcedCandidate.copyWith(streamUrl: url);
        await _storage.cacheTrackCandidate(track.id, active);
        return ResolvedStream(
          activeCandidate: active,
          allCandidates: [active],
          resolvedAt: DateTime.now(),
        );
      }
    }

    if (track.directCandidate != null && !bypassCache) {
      final direct = track.directCandidate!;
      final url = await resolveCandidateUrl(direct);
      if (url != null && url.isNotEmpty) {
        final active = direct.copyWith(streamUrl: url);
        return ResolvedStream(
          activeCandidate: active,
          allCandidates: [active],
          resolvedAt: DateTime.now(),
        );
      }
      // User explicitly selected a direct search result from a known source
      // (e.g. YouTube Music / SoundCloud / Radio Javan); do not waste time
      // searching unrelated providers if that direct stream failed to extract.
      throw StreamResolutionException(
        'Could not load direct ${direct.source.displayName} stream for "${track.title}".',
      );
    }

    final preferConnect = await _storage.getPreferSpotifyConnect();
    if (preferConnect &&
        track.spotifyUri != null &&
        track.spotifyUri!.isNotEmpty) {
      final devices = await spotifyApi.getAvailableDevices();
      final activeDevice = devices.where((d) => d.isActive).firstOrNull;
      if (activeDevice != null) {
        final started = await spotifyApi.startConnectPlayback(
          track.spotifyUri!,
          deviceId: activeDevice.id,
        );
        if (started) {
          final connectCandidate = StreamCandidate(
            source: AudioSourceType.spotifyConnect,
            sourceId: track.id,
            title: track.title,
            artist: track.artistDisplay,
            duration: track.duration,
            matchScore: 1.0,
            artworkUrl: track.artworkUrl,
            isOfficialChannel: true,
            matchNotes: 'Playing on ${activeDevice.name}',
          );
          return ResolvedStream(
            activeCandidate: connectCandidate,
            allCandidates: [connectCandidate],
            resolvedAt: DateTime.now(),
          );
        }
      }
    }

    final isIranianTrack = PersianArtistDetector.isLikelyIranian(
      title: track.title,
      artists: track.artists,
    );

    // Instant replay from local verified match cache (unless bypassed after playback failure).
    // Skip weak RJ caches (< 80%), or any RJ cache for a non-Iranian track.
    if (!bypassCache) {
      final cached = await _storage.getCachedTrackCandidate(track.id);
      if (cached != null && !_isShortPreview(track, cached)) {
        final rescored = TrackMatchScorer.scoreCandidate(
          target: track,
          candidate: cached,
        );
        final minCachedScore = switch (cached.source) {
          AudioSourceType.radioJavan => 0.80,
          AudioSourceType.audius => 0.78,
          AudioSourceType.soundCloud ||
          AudioSourceType.hearThis ||
          AudioSourceType.archiveOrg =>
            0.70,
          _ => 0.65,
        };
        if (rescored.matchScore >= minCachedScore &&
            (isIranianTrack || cached.source != AudioSourceType.radioJavan)) {
          final freshUrl = await resolveCandidateUrl(cached);
          if (freshUrl != null) {
            final ready = rescored.copyWith(streamUrl: freshUrl);
            return ResolvedStream(
              activeCandidate: ready,
              allCandidates: [ready],
              resolvedAt: DateTime.now(),
            );
          }
        }
      }
    }

    final query = _buildSearchQuery(track);
    final cleanTitleOnly = _stripEditionSuffixes(
      StringNormalizer.cleanTrackTitle(track.title),
    );
    final coreArtistTitle = _buildCoreFallbackQuery(track);
    final fallbackOrder = await _storage.getFallbackOrder();
    final minScore = await _storage.getMinMatchScore();

    final collectedCandidates = <StreamCandidate>[];
    final searchedSources = <AudioSourceType>{};
    final failedKeys = <String>{};

    if (isIranianTrack) {
      // Strictly continue with Radio Javan ONLY when match accuracy >= 80%.
      searchedSources.add(AudioSourceType.radioJavan);
      final rjRaw = await _searchSingleSource(
        AudioSourceType.radioJavan,
        query: query,
        fallbackTitleOnly: cleanTitleOnly,
      );
      final rjScored = _scoreList(track, rjRaw, true);
      collectedCandidates.addAll(rjScored);

      final rjResolved = await _tryResolveFromScored(
        track: track,
        scored: rjScored,
        collectedCandidates: collectedCandidates,
        failedKeys: failedKeys,
        minScore: minScore,
        threshold: 0.80,
      );
      if (rjResolved != null) return rjResolved;
    }

    // For non-Iranian tracks, put Radio Javan LAST (after YouTube Music, SoundCloud, Audius).
    // For Iranian tracks where Radio Javan was < 80%, continue sequentially YT -> SC -> Audius.
    final orderedSources = isIranianTrack
        ? fallbackOrder.where((s) => !searchedSources.contains(s)).toList()
        : <AudioSourceType>[
            ...fallbackOrder.where((s) => s != AudioSourceType.radioJavan),
            AudioSourceType.radioJavan,
          ];

    // Step 1 + Hedged Step 2:
    // - If YouTube's current VPN IP just tripped a bot-block cooldown, skip Step 1
    //   completely and jump straight into fast parallel Step 2 (~0.8-1.5s!).
    // - Otherwise start Step 1 (YouTube Music) immediately. If Step 1 succeeds
    //   within 1.8s (fast/unblocked IP or unit tests), return IMMEDIATELY without
    //   querying SoundCloud/backup sources.
    // - If Step 1 has NOT resolved after 1.8s (slow VPN search or YouTube 403),
    //   launch parallel Step 2 IN PARALLEL with Step 1 so whichever resolves
    //   first wins immediately (slashing first-track cold latency from 16s to ~2.5s)!
    final skipBotBlockedYt = orderedSources.isNotEmpty &&
        orderedSources.first == AudioSourceType.youtubeMusic &&
        _youtubeMusic.isIpBotBlocked;
    final parallelBatch = orderedSources
        .skip(1)
        .where((s) => s != AudioSourceType.radioJavan)
        .toList();

    if (orderedSources.isNotEmpty && !skipBotBlockedYt) {
      final firstSource = orderedSources.first;
      searchedSources.add(firstSource);

      final raceCompleter = Completer<ResolvedStream?>();
      final step1Future = () async {
        final rawFirst = await _searchSingleSource(
          firstSource,
          query: query,
          fallbackTitleOnly: firstSource == AudioSourceType.radioJavan
              ? cleanTitleOnly
              : coreArtistTitle,
        );
        if (raceCompleter.isCompleted) return null;
        final scoredFirst = _scoreList(track, rawFirst, isIranianTrack);
        collectedCandidates.addAll(scoredFirst);

        final firstThreshold = firstSource == AudioSourceType.radioJavan
            ? (isIranianTrack ? 0.80 : 0.78)
            : (isIranianTrack ? minScore : 0.70);

        return _tryResolveFromScored(
          track: track,
          scored: scoredFirst,
          collectedCandidates: collectedCandidates,
          failedKeys: failedKeys,
          minScore: minScore,
          threshold: firstThreshold,
          isCancelled: () => raceCompleter.isCompleted,
        );
      }();

      if (parallelBatch.isEmpty) {
        final firstHit = await step1Future;
        if (firstHit != null) return firstHit;
      } else {
        var step1Done = false;
        var step2Started = false;
        var step2Done = false;
        Timer? hedgeTimer;

        void startStep2() {
          if (step2Started || raceCompleter.isCompleted) return;
          step2Started = true;
          _raceParallelBatch(
            track: track,
            batch: parallelBatch,
            query: query,
            fallbackTitleOnly: coreArtistTitle,
            isIranianTrack: isIranianTrack,
            minScore: minScore,
            searchedSources: searchedSources,
            collectedCandidates: collectedCandidates,
            failedKeys: failedKeys,
          ).then((hit) {
            step2Done = true;
            if (hit != null && !raceCompleter.isCompleted) {
              hedgeTimer?.cancel();
              raceCompleter.complete(hit);
            } else if (step1Done && !raceCompleter.isCompleted) {
              raceCompleter.complete(null);
            }
          }).catchError((_) {
            step2Done = true;
            if (step1Done && !raceCompleter.isCompleted) {
              raceCompleter.complete(null);
            }
          });
        }

        hedgeTimer = Timer(const Duration(milliseconds: 1800), startStep2);

        step1Future.then((hit) {
          step1Done = true;
          hedgeTimer?.cancel();
          if (hit != null && !raceCompleter.isCompleted) {
            raceCompleter.complete(hit);
          } else if (!raceCompleter.isCompleted) {
            if (!step2Started) {
              startStep2();
            } else if (step2Done) {
              raceCompleter.complete(null);
            }
          }
        }).catchError((_) {
          step1Done = true;
          hedgeTimer?.cancel();
          if (!raceCompleter.isCompleted) {
            if (!step2Started) {
              startStep2();
            } else if (step2Done) {
              raceCompleter.complete(null);
            }
          }
        });

        final hedgedHit = await raceCompleter.future;
        hedgeTimer.cancel();
        if (hedgedHit != null) return hedgedHit;
      }
    } else if (parallelBatch.isNotEmpty) {
      final raceHit = await _raceParallelBatch(
        track: track,
        batch: parallelBatch,
        query: query,
        fallbackTitleOnly: coreArtistTitle,
        isIranianTrack: isIranianTrack,
        minScore: minScore,
        searchedSources: searchedSources,
        collectedCandidates: collectedCandidates,
        failedKeys: failedKeys,
      );
      if (raceHit != null) return raceHit;
    }

    // Step 3: For non-Iranian tracks, search Radio Javan only AFTER global sources fail.
    if (!isIranianTrack && orderedSources.contains(AudioSourceType.radioJavan)) {
      searchedSources.add(AudioSourceType.radioJavan);
      final rjRaw = await _searchSingleSource(
        AudioSourceType.radioJavan,
        query: query,
        fallbackTitleOnly: cleanTitleOnly,
      );
      final rjScored = _scoreList(track, rjRaw, false);
      collectedCandidates.addAll(rjScored);

      final rjHit = await _tryResolveFromScored(
        track: track,
        scored: rjScored,
        collectedCandidates: collectedCandidates,
        failedKeys: failedKeys,
        minScore: minScore,
        threshold: 0.78,
      );
      if (rjHit != null) return rjHit;
    }

    // Final sweep: try remaining un-tried candidates meeting minScore, checking
    // fast direct-audio sources before retrying at most 1 second YouTube video.
    collectedCandidates.sort((a, b) => b.matchScore.compareTo(a.matchScore));
    final eligible = collectedCandidates.where((c) {
      if (failedKeys.contains('${c.source.name}:${c.sourceId}')) return false;
      if (c.matchScore < minScore) return false;
      if (!isIranianTrack &&
          c.source == AudioSourceType.radioJavan &&
          c.matchScore < 0.72) {
        return false;
      }
      if (c.source == AudioSourceType.audius && c.matchScore < 0.74) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final aYt = a.source == AudioSourceType.youtubeMusic ? 1 : 0;
        final bYt = b.source == AudioSourceType.youtubeMusic ? 1 : 0;
        if (aYt != bYt) return aYt.compareTo(bYt);
        return b.matchScore.compareTo(a.matchScore);
      });

    var ytRetriesInSweep = 0;
    for (final cand in eligible.take(4)) {
      if (cand.source == AudioSourceType.youtubeMusic) {
        if (ytRetriesInSweep >= 1) continue;
        ytRetriesInSweep++;
      }
      final streamUrl = await resolveCandidateUrl(cand);
      if (streamUrl != null && streamUrl.isNotEmpty) {
        final ready = cand.copyWith(streamUrl: streamUrl);
        await _storage.cacheTrackCandidate(track.id, ready);
        return _buildResolvedStream(ready, collectedCandidates);
      }
      failedKeys.add('${cand.source.name}:${cand.sourceId}');
    }

    throw StreamResolutionException(
      'Could not find a full-length playable stream for "${track.title}" across YouTube Music, JioSaavn, SoundCloud, Dailymotion, HearThis.at, Internet Archive, Audius, or Radio Javan.',
    );
  }

  List<StreamCandidate> _scoreList(
    MusifyTrack track,
    List<StreamCandidate> raw,
    bool isIranianTrack,
  ) {
    return raw
        .where((c) => !_isShortPreview(track, c))
        .map((c) => _scoreAndAnnotate(track, c, isIranianTrack))
        .toList()
      ..sort((a, b) => b.matchScore.compareTo(a.matchScore));
  }

  Future<ResolvedStream?> _tryResolveFromScored({
    required MusifyTrack track,
    required List<StreamCandidate> scored,
    required List<StreamCandidate> collectedCandidates,
    required Set<String> failedKeys,
    required double minScore,
    required double threshold,
    bool Function()? isCancelled,
  }) async {
    if (scored.isEmpty || scored.first.matchScore < threshold) {
      return null;
    }
    // Try up to 2 candidates per source. For YouTube Music, try a 2nd hit
    // immediately only if it is also >= 80% (e.g. Topic audio when Vevo 403s).
    final eligible = scored.where((c) => c.matchScore >= minScore).take(2).toList();
    for (var i = 0; i < eligible.length; i++) {
      if (isCancelled?.call() == true) return null;
      final cand = eligible[i];
      if (i > 0 && cand.source == AudioSourceType.youtubeMusic) {
        // Never waste another 4-5s retrying a 2nd YouTube video when video #1
        // already tripped a VPN IP bot-block!
        if (_youtubeMusic.isIpBotBlocked || cand.matchScore < 0.80) {
          continue;
        }
      }
      final key = '${cand.source.name}:${cand.sourceId}';
      if (failedKeys.contains(key)) continue;
      final streamUrl = await resolveCandidateUrl(cand);
      if (isCancelled?.call() == true) return null;
      if (streamUrl != null && streamUrl.isNotEmpty) {
        final ready = cand.copyWith(streamUrl: streamUrl);
        await _storage.cacheTrackCandidate(track.id, ready);
        return _buildResolvedStream(ready, collectedCandidates);
      }
      failedKeys.add(key);
    }
    return null;
  }

  Future<ResolvedStream?> _raceParallelBatch({
    required MusifyTrack track,
    required List<AudioSourceType> batch,
    required String query,
    required String fallbackTitleOnly,
    required bool isIranianTrack,
    required double minScore,
    required Set<AudioSourceType> searchedSources,
    required List<StreamCandidate> collectedCandidates,
    required Set<String> failedKeys,
  }) async {
    final completer = Completer<ResolvedStream?>();
    var remaining = batch.length;
    ResolvedStream? pendingSecondary;
    Timer? secondaryTimer;

    void finishWith(ResolvedStream hit) {
      secondaryTimer?.cancel();
      if (!completer.isCompleted) {
        completer.complete(hit);
      }
    }

    for (final source in batch) {
      searchedSources.add(source);
      final isFastPrimary = source == AudioSourceType.soundCloud ||
          source == AudioSourceType.jioSaavn;
      final step2Threshold = isIranianTrack
          ? minScore
          : switch (source) {
              AudioSourceType.audius => 0.78,
              _ => 0.70,
            };

      () async {
        try {
          final raw = await _searchSingleSource(
            source,
            query: query,
            fallbackTitleOnly: fallbackTitleOnly,
          );
          final scored = _scoreList(track, raw, isIranianTrack);
          collectedCandidates.addAll(scored);
          if (completer.isCompleted) return;
          if (scored.isEmpty || scored.first.matchScore < step2Threshold) {
            return;
          }
          final eligible =
              scored.where((c) => c.matchScore >= minScore).take(2).toList();
          for (final cand in eligible) {
            if (completer.isCompleted) return;
            final key = '${cand.source.name}:${cand.sourceId}';
            if (failedKeys.contains(key)) continue;
            final streamUrl = await resolveCandidateUrl(cand);
            if (completer.isCompleted) return;
            if (streamUrl != null && streamUrl.isNotEmpty) {
              final ready = cand.copyWith(streamUrl: streamUrl);
              await _storage.cacheTrackCandidate(track.id, ready);
              final resolved = _buildResolvedStream(ready, collectedCandidates);
              if (isFastPrimary || ready.matchScore >= 0.90) {
                finishWith(resolved);
              } else {
                // Give SoundCloud/JioSaavn a brief 350ms head-start if still
                // resolving; otherwise return this verified stream immediately!
                pendingSecondary ??= resolved;
                secondaryTimer ??= Timer(const Duration(milliseconds: 350), () {
                  if (pendingSecondary != null) {
                    finishWith(pendingSecondary!);
                  }
                });
              }
              return;
            }
            failedKeys.add(key);
          }
        } catch (_) {}
      }()
          .whenComplete(() {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          secondaryTimer?.cancel();
          completer.complete(pendingSecondary);
        }
      });
    }

    return completer.future;
  }

  ResolvedStream _buildResolvedStream(
    StreamCandidate ready,
    List<StreamCandidate> collectedCandidates,
  ) {
    final updated = collectedCandidates
        .map(
          (c) => c.source == ready.source && c.sourceId == ready.sourceId
              ? ready
              : c,
        )
        .toList()
      ..sort((a, b) => b.matchScore.compareTo(a.matchScore));
    return ResolvedStream(
      activeCandidate: ready,
      allCandidates: updated,
      resolvedAt: DateTime.now(),
    );
  }

  /// Queries all sources concurrently on demand (used when user opens the
  /// Source Inspector to compare alternatives).
  Future<List<StreamCandidate>> discoverAllCandidates(MusifyTrack track) async {
    final isIranianTrack = PersianArtistDetector.isLikelyIranian(
      title: track.title,
      artists: track.artists,
    );
    final query = _buildSearchQuery(track);
    final cleanTitleOnly = _stripEditionSuffixes(
      StringNormalizer.cleanTrackTitle(track.title),
    );
    final coreArtistTitle = _buildCoreFallbackQuery(track);

    final results = await Future.wait([
      _radioJavan.searchSongs(
        query,
        fallbackTitleOnly: cleanTitleOnly,
        limit: 5,
      ),
      _youtubeMusic.searchSongs(query, limit: 5),
      _jioSaavn.searchTracks(
        query,
        fallbackTitleOnly: cleanTitleOnly,
        limit: 5,
      ),
      _soundCloud.searchTracks(
        query,
        fallbackTitleOnly: coreArtistTitle,
        limit: 5,
      ),
      _dailymotion.searchTracks(
        query,
        fallbackTitleOnly: coreArtistTitle,
        limit: 5,
      ),
      _hearThis.searchTracks(
        query,
        fallbackTitleOnly: coreArtistTitle,
        limit: 5,
      ),
      _archiveOrg.searchTracks(
        query,
        fallbackTitleOnly: coreArtistTitle,
        limit: 5,
      ),
      _audius.searchTracks(query, limit: 4),
    ]);

    final combined = <StreamCandidate>[
      ...results[0],
      ...results[1],
      ...results[2],
      ...results[3],
      ...results[4],
      ...results[5],
      ...results[6],
      ...results[7],
    ].where((c) => !_isShortPreview(track, c)).toList();

    final scored = combined
        .map((c) => _scoreAndAnnotate(track, c, isIranianTrack))
        .toList()
      ..sort((a, b) => b.matchScore.compareTo(a.matchScore));

    return scored;
  }

  StreamCandidate _scoreAndAnnotate(
    MusifyTrack track,
    StreamCandidate candidate,
    bool isIranianTrack,
  ) {
    return TrackMatchScorer.scoreCandidate(
      target: track,
      candidate: candidate,
    );
  }

  Future<List<StreamCandidate>> _searchSingleSource(
    AudioSourceType source, {
    required String query,
    required String fallbackTitleOnly,
  }) {
    switch (source) {
      case AudioSourceType.radioJavan:
        return _radioJavan.searchSongs(
          query,
          fallbackTitleOnly: fallbackTitleOnly,
          limit: 6,
        );
      case AudioSourceType.youtubeMusic:
        return _youtubeMusic.searchSongs(query, limit: 6);
      case AudioSourceType.jioSaavn:
        return _jioSaavn.searchTracks(
          query,
          fallbackTitleOnly: fallbackTitleOnly,
          limit: 6,
        );
      case AudioSourceType.soundCloud:
        return _soundCloud.searchTracks(
          query,
          fallbackTitleOnly: fallbackTitleOnly,
          limit: 6,
        );
      case AudioSourceType.dailymotion:
        return _dailymotion.searchTracks(
          query,
          fallbackTitleOnly: fallbackTitleOnly,
          limit: 6,
        );
      case AudioSourceType.hearThis:
        return _hearThis.searchTracks(
          query,
          fallbackTitleOnly: fallbackTitleOnly,
          limit: 6,
        );
      case AudioSourceType.archiveOrg:
        return _archiveOrg.searchTracks(
          query,
          fallbackTitleOnly: fallbackTitleOnly,
          limit: 6,
        );
      case AudioSourceType.audius:
        return _audius.searchTracks(query, limit: 5);
      case AudioSourceType.spotifyConnect:
        return Future.value(const []);
    }
  }

  /// Rejects 20-30s snippets when the target track is >= 60s.
  bool _isShortPreview(MusifyTrack target, StreamCandidate candidate) {
    if (target.duration.inSeconds < 60) return false;
    if (candidate.duration <= Duration.zero) return false;
    return candidate.duration.inSeconds < 45;
  }

  Future<String?> resolveCandidateUrl(StreamCandidate candidate) async {
    switch (candidate.source) {
      case AudioSourceType.spotifyConnect:
        return null;
      case AudioSourceType.youtubeMusic:
        return _youtubeMusic.resolveAudioStreamUrl(candidate.sourceId);
      case AudioSourceType.jioSaavn:
        return _jioSaavn.resolveAudioStreamUrl(candidate);
      case AudioSourceType.radioJavan:
        return _radioJavan.resolveAudioStreamUrl(candidate);
      case AudioSourceType.soundCloud:
        return _soundCloud.resolveAudioStreamUrl(candidate);
      case AudioSourceType.dailymotion:
        return _dailymotion.resolveAudioStreamUrl(candidate);
      case AudioSourceType.hearThis:
        return _hearThis.resolveAudioStreamUrl(candidate);
      case AudioSourceType.archiveOrg:
        return _archiveOrg.resolveAudioStreamUrl(candidate);
      case AudioSourceType.audius:
        return _audius.resolveAudioStreamUrl(candidate);
    }
  }

  Future<List<StreamCandidate>> searchMultiSource(
    String query, {
    AudioSourceType? filter,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    if (filter == AudioSourceType.youtubeMusic) {
      return _youtubeMusic.searchSongs(trimmed, limit: 12);
    }
    if (filter == AudioSourceType.jioSaavn) {
      return _jioSaavn.searchTracks(trimmed, limit: 12);
    }
    if (filter == AudioSourceType.radioJavan) {
      return _radioJavan.searchSongs(trimmed, limit: 12);
    }
    if (filter == AudioSourceType.soundCloud) {
      return _soundCloud.searchTracks(trimmed, limit: 12);
    }
    if (filter == AudioSourceType.dailymotion) {
      return _dailymotion.searchTracks(trimmed, limit: 12);
    }
    if (filter == AudioSourceType.hearThis) {
      return _hearThis.searchTracks(trimmed, limit: 12);
    }
    if (filter == AudioSourceType.archiveOrg) {
      return _archiveOrg.searchTracks(trimmed, limit: 12);
    }
    if (filter == AudioSourceType.audius) {
      return _audius.searchTracks(trimmed, limit: 12);
    }

    final isPersianQuery = PersianArtistDetector.isLikelyIranian(
      title: trimmed,
      artists: [trimmed],
    );

    if (isPersianQuery) {
      final rj = await _radioJavan.searchSongs(trimmed, limit: 12);
      if (rj.isNotEmpty) return rj;
    }

    final results = await Future.wait([
      _radioJavan.searchSongs(trimmed, limit: 8),
      _youtubeMusic.searchSongs(trimmed, limit: 8),
      _jioSaavn.searchTracks(trimmed, limit: 6),
      _soundCloud.searchTracks(trimmed, limit: 8),
      _dailymotion.searchTracks(trimmed, limit: 6),
      _hearThis.searchTracks(trimmed, limit: 6),
      _archiveOrg.searchTracks(trimmed, limit: 6),
      _audius.searchTracks(trimmed, limit: 5),
    ]);

    return <StreamCandidate>[
      ...results[1],
      ...results[2],
      ...results[0],
      ...results[3],
      ...results[4],
      ...results[5],
      ...results[6],
      ...results[7],
    ];
  }

  String _buildSearchQuery(MusifyTrack track) {
    final cleanTitle = StringNormalizer.cleanTrackTitle(track.title);
    final artist =
        StringNormalizer.normalizePersianChars(track.primaryArtist).trim();
    if (artist.isEmpty) return track.title;
    return '$artist $cleanTitle'.trim();
  }

  String _stripEditionSuffixes(String title) {
    return title
        .replaceAll(
          RegExp(
            r"\s*[-–]\s*(radio\s*edit|mix\s*'?\d+|remaster(ed)?(\s*\d{4})?|single\s*version|album\s*version|explicit).*$",
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r"\s+(radio\s*edit|mix\s*'?\d+|remaster(ed)?(\s*\d{4})?)$",
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  String _buildCoreFallbackQuery(MusifyTrack track) {
    final coreTitle = _stripEditionSuffixes(
      StringNormalizer.cleanTrackTitle(track.title),
    );
    final artist =
        StringNormalizer.normalizePersianChars(track.primaryArtist).trim();
    if (artist.isEmpty) return coreTitle;
    return '$artist $coreTitle'.trim();
  }

  void cancelStreamDownload(String? url) {
    _youtubeMusic.cancelStreamDownload(url);
  }

  void dispose() {
    _youtubeMusic.dispose();
  }
}
