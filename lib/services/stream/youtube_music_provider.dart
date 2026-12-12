import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
// ignore: implementation_imports
import 'package:youtube_explode_dart/src/reverse_engineering/challenges/js_challenge.dart';
// ignore: implementation_imports
import 'package:youtube_explode_dart/src/reverse_engineering/pages/watch_page.dart';

import '../../models/stream_source.dart';
import '../storage/app_storage_service.dart';
import 'webview_ejs_solver.dart';

class YouTubeMusicProvider {
  YouTubeMusicProvider({
    http.Client? httpClient,
    bool enableJsSolver = true,
  })  : _http = httpClient ?? http.Client(),
        _ytHttpClient = YoutubeHttpClient(),
        _yt = YoutubeExplode(
          jsSolver: (enableJsSolver && WebViewEJSSolver.isSupportedPlatform)
              ? WebViewEJSSolver.instance
              : null,
        ) {
    if (enableJsSolver && WebViewEJSSolver.isSupportedPlatform) {
      final diskMeta = WebViewEJSSolver.loadDiskCachedPlayerMeta();
      if (diskMeta != null) {
        _cachedPlayer = diskMeta;
        WebViewEJSSolver.instance.warmUp();
        unawaited(WebViewEJSSolver.instance.prewarmPlayer(diskMeta.playerUrl));
      } else {
        WebViewEJSSolver.instance.warmUp();
      }
      unawaited(_warmUpPlayerScript());
    }
  }

  Future<void> _warmUpPlayerScript() async {
    try {
      final watchPage = await WatchPage.get(_ytHttpClient, 'jNQXAC9IVRw')
          .timeout(const Duration(seconds: 8));
      final pageSts = watchPage.ytCfg['STS']?.toString();
      final pagePlayer = watchPage.sourceUrl;
      if (pagePlayer != null &&
          pagePlayer.isNotEmpty &&
          pageSts != null &&
          pageSts.isNotEmpty) {
        _cachedPlayer = (playerUrl: pagePlayer, sts: pageSts);
        _cachedWatchPage = watchPage;
        WebViewEJSSolver.saveDiskCachedPlayerMeta(pagePlayer, pageSts);
        await WebViewEJSSolver.instance.prewarmPlayer(pagePlayer);
      }
    } catch (e) {
      debugPrint('[MusifyYouTube] WatchPage warm-up skipped: $e');
    }
  }

  void cancelStreamDownload(String? proxyUrl) {
    _proxy?.cancelUrl(proxyUrl);
  }

  /// Notifies the UI when YouTube rejects playback on the current VPN/IP
  /// (e.g. "Sign in to confirm you're not a bot" + HTTP 403 across all clients)
  /// so the app can show a localized tip to switch VPN servers or sign in.
  static final ValueNotifier<bool> botCheckBlocked = ValueNotifier<bool>(false);
  static int _consecutiveBlockedVideos = 0;

  static bool isBotCheckReason(String? status, String? reason) {
    final r = (reason ?? '').toLowerCase();
    if (r.contains('not a bot') || r.contains('confirm you')) {
      return true;
    }
    return status == 'LOGIN_REQUIRED' && r.contains('sign in');
  }

  @visibleForTesting
  static void recordExtractionOutcome({
    required bool succeeded,
    required bool sawBotCheck,
    required bool sawForbidden,
  }) {
    if (succeeded) {
      _consecutiveBlockedVideos = 0;
      if (botCheckBlocked.value) {
        botCheckBlocked.value = false;
      }
      return;
    }
    if (sawBotCheck && sawForbidden) {
      _consecutiveBlockedVideos++;
      if (!botCheckBlocked.value) {
        botCheckBlocked.value = true;
      }
      return;
    }
    if (sawBotCheck || sawForbidden) {
      _consecutiveBlockedVideos++;
      if (_consecutiveBlockedVideos >= 2 && !botCheckBlocked.value) {
        botCheckBlocked.value = true;
      }
    }
  }

  @visibleForTesting
  static void resetBotCheckState() {
    _consecutiveBlockedVideos = 0;
    if (botCheckBlocked.value) {
      botCheckBlocked.value = false;
    }
  }

  /// Updates optional signed-in YouTube cookies (captured via in-app WebView)
  /// to authenticate InnerTube requests and eliminate VPN `403` / bot checks.
  void setUserCookies(String? cookies) {
    final trimmed = cookies?.trim();
    _userYouTubeCookies =
        (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    _cookiesLoaded = true;
    _failedVideos.clear();
    resetBotCheckState();
  }

  Future<String?> _getUserYouTubeCookies() async {
    if (_cookiesLoaded) return _userYouTubeCookies;
    _cookiesLoaded = true;
    try {
      final saved = await AppStorageService.instance.getYouTubeCookies();
      final trimmed = saved?.trim();
      _userYouTubeCookies =
          (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } catch (_) {}
    return _userYouTubeCookies;
  }

  static String? buildSapisidHash(
    String cookieHeader, {
    String origin = 'https://www.youtube.com',
    int? timestampSec,
  }) {
    final match = RegExp(
      r'(?:^|;\s*)(?:SAPISID|__Secure-3PAPISID)=([^;\s]+)',
    ).firstMatch(cookieHeader);
    if (match == null) return null;
    final sapisid = match.group(1)!.trim();
    if (sapisid.isEmpty) return null;
    final ts = timestampSec ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final digest = sha1.convert(utf8.encode('$ts $sapisid $origin')).toString();
    return 'SAPISIDHASH ${ts}_$digest';
  }

  final http.Client _http;
  final YoutubeHttpClient _ytHttpClient;
  final YoutubeExplode _yt;
  _LocalYouTubeProxy? _proxy;
  String? _iosVisitorData;
  String? _userYouTubeCookies;
  bool _cookiesLoaded = false;
  ({String playerUrl, String sts})? _cachedPlayer;
  WatchPage? _cachedWatchPage;
  final Map<String, DateTime> _failedVideos = {};
  final Set<String> _ejsFailedPlayers = {};

  Future<List<StreamCandidate>> searchSongs(
    String query, {
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    // Race YT Music InnerTube and YT Web InnerTube in parallel (6s cap).
    // Merge deduplicated ytMusic + ytWeb results (giving ytWeb a short 350ms
    // window after ytMusic arrives) so if an official YT Music Art Track gets
    // 403 on a VPN, a regular YouTube Web upload of the same song is ready as #2!
    final completer = Completer<List<StreamCandidate>>();
    var remaining = 2;
    List<StreamCandidate> ytMusicHits = const [];
    List<StreamCandidate> ytWebHits = const [];
    Timer? graceTimer;

    void emitMerged() {
      graceTimer?.cancel();
      if (completer.isCompleted) return;
      final seen = <String>{};
      final merged = <StreamCandidate>[];
      for (final c in [...ytMusicHits, ...ytWebHits]) {
        if (seen.add(c.sourceId)) {
          merged.add(c);
        }
      }
      if (merged.isNotEmpty) {
        debugPrint(
          '[MusifyYouTube] Search "$trimmed": ytMusic=${ytMusicHits.length} ytWeb=${ytWebHits.length} top=${merged.first.sourceId}',
        );
      }
      completer.complete(merged);
    }

    void onSourceDone() {
      remaining--;
      if (remaining == 0) {
        emitMerged();
      } else if (ytMusicHits.isNotEmpty || ytWebHits.isNotEmpty) {
        graceTimer ??= Timer(const Duration(milliseconds: 350), emitMerged);
      }
    }

    _searchInnerTubeSongs(trimmed, limit: limit).then((hits) {
      ytMusicHits = hits;
    }).catchError((_) {}).whenComplete(onSourceDone);

    _searchYouTubeWebInnerTube(trimmed, limit: limit).then((hits) {
      ytWebHits = hits;
    }).catchError((_) {}).whenComplete(onSourceDone);

    final fastHits = await completer.future;
    if (fastHits.isNotEmpty) return fastHits;

    final fallbackHits = await _searchYoutubeExplodeFallback(trimmed, limit: limit);
    debugPrint(
      '[MusifyYouTube] Search "$trimmed": explodeFallback=${fallbackHits.length}',
    );
    return fallbackHits;
  }

  Future<List<StreamCandidate>> _searchInnerTubeSongs(
    String query, {
    required int limit,
  }) async {
    try {
      final resp = await _http
          .post(
            Uri.https('music.youtube.com', '/youtubei/v1/search'),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
              'Origin': 'https://music.youtube.com',
              'Referer': 'https://music.youtube.com/',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB_REMIX',
                  'clientVersion': '1.20241127.01.00',
                  'hl': 'en',
                  'gl': 'US',
                },
              },
              'query': query,
              'params': 'EgWKAoIBAWoKEAkQBRAKEAMQBA==',
            }),
          )
          .timeout(const Duration(seconds: 6));

      if (resp.statusCode != 200) {
        debugPrint('[MusifyYouTube] InnerTube music search HTTP ${resp.statusCode}');
        return const [];
      }
      final root = jsonDecode(resp.body);
      final renderers = <Map<String, dynamic>>[];
      _collectRenderers(root, renderers);

      final candidates = <StreamCandidate>[];
      final seenIds = <String>{};

      for (final item in renderers) {
        final parsed = _parseResponsiveListItem(item);
        if (parsed != null && seenIds.add(parsed.sourceId)) {
          candidates.add(parsed);
          if (candidates.length >= limit) break;
        }
      }
      return candidates;
    } catch (e) {
      debugPrint('[MusifyYouTube] InnerTube music search error: $e');
      return const [];
    }
  }

  Future<List<StreamCandidate>> _searchYouTubeWebInnerTube(
    String query, {
    required int limit,
  }) async {
    try {
      final resp = await _http
          .post(
            Uri.https('www.youtube.com', '/youtubei/v1/search'),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
              'Origin': 'https://www.youtube.com',
              'Referer': 'https://www.youtube.com/',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20241127.01.00',
                  'hl': 'en',
                  'gl': 'US',
                },
              },
              'query': '$query official audio',
            }),
          )
          .timeout(const Duration(seconds: 6));

      if (resp.statusCode != 200) {
        debugPrint('[MusifyYouTube] InnerTube web search HTTP ${resp.statusCode}');
        return const [];
      }
      final root = jsonDecode(resp.body);
      final renderers = <Map<String, dynamic>>[];
      _collectVideoRenderers(root, renderers);

      final candidates = <StreamCandidate>[];
      final seen = <String>{};
      for (final item in renderers) {
        final videoId = (item['videoId'] ?? '').toString().trim();
        if (videoId.isEmpty || !seen.add(videoId)) continue;

        final titleRuns = ((item['title'] as Map?)?['runs'] as List?) ?? const [];
        final title = titleRuns
            .whereType<Map>()
            .map((r) => (r['text'] ?? '').toString())
            .join()
            .trim();
        if (title.isEmpty) continue;

        final ownerRuns =
            ((item['ownerText'] as Map?)?['runs'] as List?) ?? const [];
        final author = ownerRuns
            .whereType<Map>()
            .map((r) => (r['text'] ?? '').toString())
            .join()
            .trim();
        final lengthText =
            ((item['lengthText'] as Map?)?['simpleText'] ?? '').toString();
        final duration = _parseMmSs(lengthText) ?? Duration.zero;
        final thumbs =
            ((item['thumbnail'] as Map?)?['thumbnails'] as List?) ?? const [];
        final artUrl = thumbs.isNotEmpty
            ? (thumbs.last as Map)['url']?.toString()
            : null;
        final lowerAuthor = author.toLowerCase();
        final isOfficial = lowerAuthor.contains('topic') ||
            lowerAuthor.contains('vevo') ||
            lowerAuthor.contains('official');

        candidates.add(
          StreamCandidate(
            source: AudioSourceType.youtubeMusic,
            sourceId: videoId,
            title: title,
            artist: author.replaceAll(' - Topic', '').trim().isEmpty
                ? 'YouTube'
                : author.replaceAll(' - Topic', '').trim(),
            duration: duration,
            matchScore: 0.0,
            artworkUrl: artUrl,
            pageUrl: 'https://www.youtube.com/watch?v=$videoId',
            isOfficialChannel: isOfficial,
          ),
        );
        if (candidates.length >= limit) break;
      }
      return candidates;
    } catch (e) {
      debugPrint('[MusifyYouTube] InnerTube web search error: $e');
      return const [];
    }
  }

  void _collectVideoRenderers(
    dynamic node,
    List<Map<String, dynamic>> out,
  ) {
    if (node is Map<String, dynamic>) {
      if (node.containsKey('videoRenderer')) {
        final r = node['videoRenderer'];
        if (r is Map<String, dynamic>) out.add(r);
      }
      for (final val in node.values) {
        _collectVideoRenderers(val, out);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectVideoRenderers(item, out);
      }
    }
  }

  void _collectRenderers(
    dynamic node,
    List<Map<String, dynamic>> out,
  ) {
    if (node is Map<String, dynamic>) {
      if (node.containsKey('musicResponsiveListItemRenderer')) {
        final r = node['musicResponsiveListItemRenderer'];
        if (r is Map<String, dynamic>) out.add(r);
      }
      for (final val in node.values) {
        _collectRenderers(val, out);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectRenderers(item, out);
      }
    }
  }

  StreamCandidate? _parseResponsiveListItem(Map<String, dynamic> item) {
    String? videoId =
        ((item['playlistItemData'] as Map?)?['videoId'])?.toString();

    videoId ??= (((item['overlay'] as Map?)?['musicItemThumbnailOverlayRenderer']
                as Map?)?['content']?['musicPlayButtonRenderer']
            ?['playNavigationEndpoint']?['watchEndpoint']?['videoId'])
        ?.toString();

    if (videoId == null || videoId.isEmpty) return null;

    final flexColumns = (item['flexColumns'] as List?) ?? const [];
    final title = _extractColumnText(flexColumns, 0);
    if (title.isEmpty) return null;

    final subtitleLine = _extractColumnText(flexColumns, 1);
    final subtitleParts = subtitleLine
        .split('•')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    var artist = subtitleParts.isNotEmpty ? subtitleParts.first : 'YouTube Music';
    if (artist.toLowerCase() == 'song' && subtitleParts.length > 1) {
      artist = subtitleParts[1];
    }

    Duration duration = Duration.zero;
    for (final part in subtitleParts.reversed) {
      final parsedDur = _parseMmSs(part);
      if (parsedDur != null) {
        duration = parsedDur;
        break;
      }
    }

    final thumbs = ((item['thumbnail'] as Map?)?['musicThumbnailRenderer']
            ?['thumbnail']?['thumbnails'] as List?) ??
        const [];
    final artUrl =
        thumbs.isNotEmpty ? (thumbs.last as Map)['url']?.toString() : null;

    return StreamCandidate(
      source: AudioSourceType.youtubeMusic,
      sourceId: videoId,
      title: title,
      artist: artist,
      duration: duration,
      matchScore: 0.0,
      artworkUrl: artUrl,
      pageUrl: 'https://music.youtube.com/watch?v=$videoId',
      isOfficialChannel: true,
    );
  }

  String _extractColumnText(List<dynamic> columns, int index) {
    if (index >= columns.length) return '';
    final col = columns[index] as Map<String, dynamic>?;
    final runs = ((col?['musicResponsiveListItemFlexColumnRenderer'] as Map?)?[
            'text']?['runs'] as List?) ??
        const [];
    return runs.map((r) => (r as Map)['text']?.toString() ?? '').join().trim();
  }

  Duration? _parseMmSs(String input) {
    final match =
        RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(input.trim());
    if (match == null) return null;
    final p1 = int.parse(match.group(1)!);
    final p2 = int.parse(match.group(2)!);
    final p3 = match.group(3) != null ? int.parse(match.group(3)!) : null;
    if (p3 != null) {
      return Duration(hours: p1, minutes: p2, seconds: p3);
    }
    return Duration(minutes: p1, seconds: p2);
  }

  Future<List<StreamCandidate>> _searchYoutubeExplodeFallback(
    String query, {
    required int limit,
  }) async {
    try {
      final searchList = await _yt.search
          .search('$query audio')
          .timeout(const Duration(seconds: 10));
      return searchList.take(limit).map((video) {
        final author = video.author;
        final isTopic = author.toLowerCase().contains('topic') ||
            author.toLowerCase().contains('vevo') ||
            author.toLowerCase().contains('official');
        return StreamCandidate(
          source: AudioSourceType.youtubeMusic,
          sourceId: video.id.value,
          title: video.title,
          artist: author.replaceAll(' - Topic', '').trim(),
          duration: video.duration ?? Duration.zero,
          matchScore: 0.0,
          artworkUrl: video.thumbnails.highResUrl,
          pageUrl: video.url,
          isOfficialChannel: isTopic,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<String?> resolveAudioStreamUrl(String videoId) async {
    final existingLocalUrl = _proxy?.getExistingUrlForVideo(videoId);
    if (existingLocalUrl != null) {
      _failedVideos.remove(videoId);
      debugPrint(
        '[MusifyYouTube] Reusing buffered local stream for $videoId',
      );
      return existingLocalUrl;
    }

    final failedAt = _failedVideos[videoId];
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < const Duration(seconds: 25)) {
      return null;
    }

    // Parallelized 2-wave direct InnerTube extractor using WatchPage + WebViewEJSSolver
    final directInnerTubeUrl = await _resolveViaDirectInnerTube(videoId);
    if (directInnerTubeUrl != null) {
      _failedVideos.remove(videoId);
      return directInnerTubeUrl;
    }

    _failedVideos[videoId] = DateTime.now();
    debugPrint('[MusifyYouTube] All extractors failed for $videoId');
    return null;
  }

  Future<String?> _resolveViaDirectInnerTube(String videoId) async {
    final wave1Clients = <({
      YoutubeApiClient client,
      String? userAgent,
      String label,
    })>[
      (
        client: YoutubeApiClient.androidVr,
        userAgent: null,
        label: 'androidVr-direct',
      ),
      (
        client: YoutubeApiClient.ios,
        userAgent:
            'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
        label: 'ios-direct',
      ),
      (
        client: YoutubeApiClient.androidSdkless,
        userAgent:
            'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
        label: 'android-direct',
      ),
    ];

    final wave2Clients = <({
      YoutubeApiClient client,
      String? userAgent,
      String label,
      bool audioOnlyFirst,
    })>[
      (
        client: YoutubeApiClient.tv,
        userAgent:
            'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version,gzip(gfe)',
        label: 'tv-direct',
        // Try adaptive audio first if it has a URL, and fall through cleanly to
        // muxed itag=18 when YouTube SABR hides adaptive URLs (which is now the default).
        audioOnlyFirst: false,
      ),
      (
        client: YoutubeApiClient.mweb,
        userAgent:
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
        label: 'mweb-direct',
        audioOnlyFirst: false,
      ),
      (
        client: YoutubeApiClient.safari,
        userAgent:
            'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15',
        label: 'safari-direct',
        audioOnlyFirst: false,
      ),
    ];

    // Race Wave 1 (mobile/VR audio-only) AND Wave 2 (WatchPage + TVHTML5 audio-only
    // FIRST, falling back cleanly to MWEB/Android itag=18 muxed only if pure audio fails).
    var winnerFound = false;
    bool isCancelled() => winnerFound;
    Map<String, dynamic>? androidFallbackData;
    var sawBotCheck = false;
    var sawForbidden = false;
    void markForbidden() => sawForbidden = true;

    // Race each Wave 1 client independently so a fast androidVr/android response
    // NEVER waits 4 seconds for iOS sw.js_data!
    final wave1Task = () async {
      final tasks = wave1Clients.map((entry) async {
        try {
          final data = await _fetchPlayerJson(videoId, entry.client);
          if (data == null || isCancelled()) return null;
          final playability = data['playabilityStatus'] as Map<String, dynamic>?;
          final status = playability?['status']?.toString() ?? '';
          final reason = playability?['reason']?.toString();
          if (status != 'OK') {
            if (isBotCheckReason(status, reason)) {
              sawBotCheck = true;
            }
            debugPrint(
              '[MusifyYouTube] ${entry.label} unplayable for $videoId: ${reason ?? status}',
            );
            return null;
          }
          if (entry.label == 'android-direct') {
            androidFallbackData = data;
          }
          return await _tryExtractFromPlayerJson(
            videoId: videoId,
            label: entry.label,
            data: data,
            playerUrl: null,
            userAgent: entry.userAgent,
            isCancelled: isCancelled,
            onForbidden: markForbidden,
            audioOnly: true,
          );
        } catch (e) {
          debugPrint('[MusifyYouTube] ${entry.label} failed for $videoId: $e');
          return null;
        }
      }).toList();
      return _firstResolved(tasks);
    }();

    final wave2Task = () async {
      // Fast path: reuse warm-up WatchPage (visitorData + cookies) + cached
      // (playerUrl, sts) to skip the 2-3s per-song WatchPage HTML download!
      // Only fetch a fresh WatchPage on first cold track or if fast path misses.
      WatchPage? watchPage = _cachedWatchPage;
      final cached = _cachedPlayer;
      var fetchedFreshWatchPage = false;

      if (watchPage == null && cached == null) {
        try {
          watchPage = await WatchPage.get(_ytHttpClient, videoId)
              .timeout(const Duration(seconds: 8));
          _cachedWatchPage = watchPage;
          fetchedFreshWatchPage = true;
        } catch (e) {
          debugPrint('[MusifyYouTube] WatchPage fetch failed for $videoId: $e');
          return null;
        }
      }
      if (isCancelled()) return null;

      final effectivePlayerUrl = cached?.playerUrl ?? watchPage?.sourceUrl;
      final effectiveSts = cached?.sts ?? watchPage?.ytCfg['STS']?.toString();

      // Race Wave 2 clients independently instead of blocking on Future.wait;
      // give TV a 1200ms head-start before launching MWEB/Safari so we don't
      // duplicate 4MB downloads when TV succeeds first (which is ~95% of songs).
      final wave2Races = <Future<String?>>[];
      for (var i = 0; i < wave2Clients.length; i++) {
        final entry = wave2Clients[i];
        final delayMs = i == 0 ? 0 : 1200;
        wave2Races.add(() async {
          if (delayMs > 0) {
            await Future<void>.delayed(Duration(milliseconds: delayMs));
          }
          if (isCancelled()) return null;
          try {
            // Always try anonymous first! Signed-in browser cookies on MWEB/TV
            // force YouTube into GVS PoToken-required mode -> googlevideo 403.
            // Only attach user cookies if anonymous returns LOGIN_REQUIRED.
            var data = await _fetchPlayerJson(
              videoId,
              entry.client,
              watchPage: watchPage,
              stsOverride: effectiveSts,
              useUserCookies: false,
            );
            if (data == null || isCancelled()) return null;
            var playability =
                data['playabilityStatus'] as Map<String, dynamic>?;
            var status = playability?['status']?.toString() ?? '';
            if (status == 'LOGIN_REQUIRED' &&
                entry.client != YoutubeApiClient.tv) {
              final hasCookies = (await _getUserYouTubeCookies()) != null;
              if (hasCookies && !isCancelled()) {
                debugPrint(
                  '[MusifyYouTube] ${entry.label} got LOGIN_REQUIRED anonymously; retrying with user YouTube cookies',
                );
                data = await _fetchPlayerJson(
                  videoId,
                  entry.client,
                  watchPage: watchPage,
                  stsOverride: effectiveSts,
                  useUserCookies: true,
                );
                if (data == null || isCancelled()) return null;
                playability =
                    data['playabilityStatus'] as Map<String, dynamic>?;
                status = playability?['status']?.toString() ?? '';
              }
            }
            if (status != 'OK') {
              final reason = playability?['reason']?.toString();
              if (isBotCheckReason(status, reason)) {
                sawBotCheck = true;
              }
              debugPrint(
                '[MusifyYouTube] ${entry.label} unplayable for $videoId: ${reason ?? status}',
              );
              return null;
            }
            final resolved = await _tryExtractFromPlayerJson(
              videoId: videoId,
              label: entry.label,
              data: data,
              playerUrl: effectivePlayerUrl,
              userAgent: entry.userAgent,
              isCancelled: isCancelled,
              onForbidden: markForbidden,
              audioOnly: entry.audioOnlyFirst,
            );
            if (resolved != null && cached == null && watchPage != null) {
              final pageSts = watchPage.ytCfg['STS']?.toString();
              final pagePlayer = watchPage.sourceUrl;
              if (pagePlayer != null &&
                  pagePlayer.isNotEmpty &&
                  pageSts != null &&
                  pageSts.isNotEmpty) {
                _cachedPlayer = (playerUrl: pagePlayer, sts: pageSts);
                WebViewEJSSolver.saveDiskCachedPlayerMeta(pagePlayer, pageSts);
              }
            }
            return resolved;
          } catch (e) {
            debugPrint(
              '[MusifyYouTube] ${entry.label} failed for $videoId: $e',
            );
            return null;
          }
        }());
      }

      final fastHit = await _firstResolved(wave2Races);
      if (fastHit != null) return fastHit;

      // If cached STS/WatchPage failed, fetch a fresh per-video WatchPage and
      // retry TV then MWEB with native STS & fresh cookies.
      if (!isCancelled() && !fetchedFreshWatchPage) {
        try {
          watchPage = await WatchPage.get(_ytHttpClient, videoId)
              .timeout(const Duration(seconds: 8));
          _cachedWatchPage = watchPage;
        } catch (e) {
          debugPrint('[MusifyYouTube] Fresh WatchPage retry failed for $videoId: $e');
          return null;
        }
      }
      final nativeSts = watchPage?.ytCfg['STS']?.toString();
      final nativePlayer = watchPage?.sourceUrl;
      if (!isCancelled() &&
          watchPage != null &&
          nativePlayer != null &&
          nativeSts != null &&
          (cached == null ||
              !fetchedFreshWatchPage ||
              nativePlayer != cached.playerUrl ||
              nativeSts != cached.sts)) {
        final userCookies = await _getUserYouTubeCookies();
        final retryEntries = <({
          YoutubeApiClient client,
          String label,
          String ua,
          bool audioOnly,
          bool useUserCookies,
        })>[
          (
            client: YoutubeApiClient.tv,
            label: 'tv-native',
            ua: 'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version,gzip(gfe)',
            audioOnly: false,
            useUserCookies: false,
          ),
          (
            client: YoutubeApiClient.mweb,
            label: 'mweb-native',
            ua: 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
            audioOnly: false,
            useUserCookies: false,
          ),
          if (userCookies != null && userCookies.isNotEmpty)
            (
              client: YoutubeApiClient.mweb,
              label: 'mweb-auth',
              ua: 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
              audioOnly: false,
              useUserCookies: true,
            ),
        ];
        for (final retryEntry in retryEntries) {
          if (isCancelled()) return null;
          try {
            final freshData = await _fetchPlayerJson(
              videoId,
              retryEntry.client,
              watchPage: watchPage,
              useUserCookies: retryEntry.useUserCookies,
            );
            if (isCancelled()) return null;
            final playability =
                freshData?['playabilityStatus'] as Map<String, dynamic>?;
            if (freshData != null && playability?['status']?.toString() == 'OK') {
              final retryHit = await _tryExtractFromPlayerJson(
                videoId: videoId,
                label: retryEntry.label,
                data: freshData,
                playerUrl: nativePlayer,
                userAgent: retryEntry.ua,
                cookieHeader: retryEntry.useUserCookies ? userCookies : null,
                isCancelled: isCancelled,
                onForbidden: markForbidden,
                audioOnly: retryEntry.audioOnly,
              );
              if (retryHit != null) {
                _cachedPlayer = (playerUrl: nativePlayer, sts: nativeSts);
                WebViewEJSSolver.saveDiskCachedPlayerMeta(
                  nativePlayer,
                  nativeSts,
                );
                return retryHit;
              }
            }
          } catch (_) {}
        }
      }

      return null;
    }();

    var winner = await _firstResolved([wave1Task, wave2Task]);
    // Final safety fallback: if audio-only TV/mobile AND MWEB all failed,
    // reuse the already-fetched androidSdkless payload for progressive itag=18.
    if (winner == null && androidFallbackData != null) {
      winner = await _tryExtractFromPlayerJson(
        videoId: videoId,
        label: 'android-direct',
        data: androidFallbackData!,
        playerUrl: null,
        userAgent:
            'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
        onForbidden: markForbidden,
        audioOnly: false,
      );
    }
    winnerFound = true;
    recordExtractionOutcome(
      succeeded: winner != null && winner.isNotEmpty,
      sawBotCheck: sawBotCheck,
      sawForbidden: sawForbidden,
    );
    return winner;
  }

  Future<String?> _firstResolved(List<Future<String?>> tasks) async {
    if (tasks.isEmpty) return null;
    final completer = Completer<String?>();
    var remaining = tasks.length;
    for (final task in tasks) {
      task.then((url) {
        if (url != null && url.isNotEmpty && !completer.isCompleted) {
          completer.complete(url);
        }
      }).catchError((_) {}).whenComplete(() {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      });
    }
    return completer.future;
  }

  Future<String?> _getIosVisitorData(String userAgent) async {
    if (_iosVisitorData != null) return _iosVisitorData;
    try {
      var body = await _ytHttpClient
          .getString(
            'https://www.youtube.com/sw.js_data',
            headers: {
              'User-Agent': userAgent,
              'Content-Type': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 4));
      if (body.startsWith(")]}'")) {
        body = body.substring(4);
      }
      final parsed = jsonDecode(body) as List<dynamic>;
      final val = parsed[0][2][0][0][13]?.toString();
      if (val != null && val.isNotEmpty) {
        _iosVisitorData = val;
      }
    } catch (_) {}
    return _iosVisitorData;
  }

  Future<Map<String, dynamic>?> _fetchPlayerJson(
    String videoId,
    YoutubeApiClient client, {
    WatchPage? watchPage,
    String? stsOverride,
    String? visitorIdOverride,
    String? cookieOverride,
    bool useUserCookies = false,
  }) async {
    final baseContext =
        Map<String, dynamic>.from(client.payload['context'] as Map);
    final clientMap = Map<String, dynamic>.from(baseContext['client'] as Map);
    final clientName = clientMap['clientName']?.toString() ?? '';
    final clientVersion = clientMap['clientVersion']?.toString() ?? '';
    final userAgent = clientMap['userAgent']?.toString();

    if (clientName == 'IOS' && userAgent != null) {
      final vd = await _getIosVisitorData(userAgent);
      if (vd != null) {
        clientMap['visitorData'] = vd;
      }
    }
    baseContext['client'] = clientMap;

    final ytCfg = watchPage?.ytCfg;
    final sts = stsOverride ?? ytCfg?['STS']?.toString();
    final body = <String, dynamic>{
      ...client.payload,
      'context': baseContext,
      'videoId': videoId,
      if (sts != null && sts.isNotEmpty)
        'playbackContext': {
          'contentPlaybackContext': {
            'html5Preference': 'HTML5_PREF_WANTS',
            'signatureTimestamp': sts,
          },
        },
    };

    final visitorId = visitorIdOverride ??
        ytCfg?['INNERTUBE_CONTEXT']?['client']?['visitorData']?.toString();
    var cookieHeader = cookieOverride ?? watchPage?.cookieString;

    // Attach optional signed-in YouTube cookies + SAPISIDHASH ONLY when
    // explicitly requested (after anonymous hit LOGIN_REQUIRED) and NEVER on
    // TVHTML5 (browser cookies on TVHTML5 always trigger googlevideo HTTP 403).
    String? sapisidAuth;
    final isCookieFriendlyClient = clientName == 'WEB' ||
        clientName == 'MWEB' ||
        clientName == 'WEB_REMIX' ||
        clientName == 'WEB_SAFARI';
    if (useUserCookies && isCookieFriendlyClient) {
      final userCookies = await _getUserYouTubeCookies();
      if (userCookies != null && userCookies.isNotEmpty) {
        sapisidAuth = buildSapisidHash(userCookies);
        cookieHeader = (cookieHeader != null && cookieHeader.isNotEmpty)
            ? '$cookieHeader; $userCookies'
            : userCookies;
      }
    }

    final content = await _ytHttpClient
        .postString(
          client.apiUrl,
          body: body,
          headers: {
            if (userAgent != null && userAgent.isNotEmpty) 'User-Agent': userAgent,
            'X-Youtube-Client-Name': clientName,
            'X-Youtube-Client-Version': clientVersion,
            if (visitorId != null && visitorId.isNotEmpty)
              'X-Goog-Visitor-Id': visitorId,
            'Origin': 'https://www.youtube.com',
            if (sapisidAuth != null) ...{
              'Authorization': sapisidAuth,
              'X-Origin': 'https://www.youtube.com',
              'X-Goog-AuthUser': '0',
            },
            'Sec-Fetch-Mode': 'navigate',
            'Content-Type': 'application/json',
            if (cookieHeader != null && cookieHeader.isNotEmpty)
              'Cookie': cookieHeader,
            ...client.headers.map((k, v) => MapEntry(k, v.toString())),
          },
        )
        .timeout(const Duration(seconds: 7));
    return jsonDecode(content) as Map<String, dynamic>;
  }

  Future<String?> _tryExtractFromPlayerJson({
    required String videoId,
    required String label,
    required Map<String, dynamic> data,
    required String? playerUrl,
    required String? userAgent,
    String? cookieHeader,
    bool Function()? isCancelled,
    VoidCallback? onForbidden,
    bool audioOnly = false,
  }) async {
    if (isCancelled?.call() == true) return null;
    final streamingData = data['streamingData'] as Map<String, dynamic>?;
    final hlsUrl = streamingData?['hlsManifestUrl']?.toString() ?? '';
    final dashUrl = streamingData?['dashManifestUrl']?.toString() ?? '';
    if (hlsUrl.isNotEmpty && await _probeHlsPlaylist(hlsUrl, label: label)) {
      debugPrint('[MusifyYouTube] Verified HLS stream $videoId via $label');
      return hlsUrl;
    }

    final adaptive = (streamingData?['adaptiveFormats'] as List?) ?? const [];
    final muxedFormats = (streamingData?['formats'] as List?) ?? const [];
    final audioCandidates = adaptive
        .whereType<Map<String, dynamic>>()
        .where((f) {
          final mime = (f['mimeType'] ?? '').toString().toLowerCase();
          return mime.startsWith('audio/');
        })
        .toList()
      ..sort((a, b) {
        final aIsMp4 = (a['mimeType'] ?? '').toString().contains('mp4') ? 1 : 0;
        final bIsMp4 = (b['mimeType'] ?? '').toString().contains('mp4') ? 1 : 0;
        if (aIsMp4 != bIsMp4) return bIsMp4.compareTo(aIsMp4);
        final ab = (a['bitrate'] as num?)?.toInt() ?? 0;
        final bb = (b['bitrate'] as num?)?.toInt() ?? 0;
        return bb.compareTo(ab);
      });

    // Combine adaptive audio candidates first, followed by muxed MP4 formats (e.g. itag=18)
    // sorted lightest-first so ExoPlayer can play audio cleanly when SABR hides adaptiveFormats.
    final muxedSorted = muxedFormats
        .whereType<Map<String, dynamic>>()
        .where((f) => (f['mimeType'] ?? '').toString().toLowerCase().contains('mp4'))
        .toList()
      ..sort((a, b) {
        final ab = (a['bitrate'] as num?)?.toInt() ?? 0;
        final bb = (b['bitrate'] as num?)?.toInt() ?? 0;
        return ab.compareTo(bb);
      });
    // When audioOnly is true (TVHTML5 / Wave 1 mobile), ONLY extract pure audio
    // formats (itag=140/251, ~3MB) so we avoid downloading 15-23MB 360p video.
    // When falling back to MWEB/Android muxed, prioritize itag=18 for reliability.
    final preferMuxedFirst =
        !audioOnly && (label.startsWith('mweb') || label.startsWith('android-direct'));
    final combinedCandidates = <({Map<String, dynamic> fmt, bool isMuxed})>[
      if (audioOnly)
        ...audioCandidates.take(1).map((f) => (fmt: f, isMuxed: false))
      else if (preferMuxedFirst) ...[
        ...muxedSorted.take(1).map((f) => (fmt: f, isMuxed: true)),
        ...audioCandidates.take(2).map((f) => (fmt: f, isMuxed: false)),
      ] else ...[
        ...audioCandidates.take(2).map((f) => (fmt: f, isMuxed: false)),
        ...muxedSorted.take(1).map((f) => (fmt: f, isMuxed: true)),
      ],
    ];

    if (combinedCandidates.isEmpty) {
      debugPrint(
        '[MusifyYouTube] $label had 0 audio/muxed formats for $videoId (hls=${hlsUrl.isNotEmpty}, dash=${dashUrl.isNotEmpty})',
      );
      return null;
    }

    final parsedCandidates = <({
      Uri url,
      String? sig,
      String? sigParam,
      String? nParam,
      int totalBytes,
      bool isMp4,
      bool isMuxed,
      int itag,
    })>[];
    final nChallenges = <String>{};
    final sigChallenges = <String>{};

    for (final entry in combinedCandidates) {
      final fmt = entry.fmt;
      var rawUrl = fmt['url']?.toString() ?? '';
      String? sig;
      String? sigParam;
      if (rawUrl.isEmpty) {
        final cipherStr =
            (fmt['signatureCipher'] ?? fmt['cipher'] ?? '').toString();
        if (cipherStr.isNotEmpty) {
          final parts = Uri.splitQueryString(cipherStr);
          rawUrl = parts['url'] ?? '';
          sig = parts['s'];
          sigParam = parts['sp'] ?? 'sig';
        }
      }
      final uri = Uri.tryParse(rawUrl);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
        continue;
      }
      final nVal = uri.queryParameters['n'];
      if (nVal != null && nVal.isNotEmpty) nChallenges.add(nVal);
      if (sig != null && sig.isNotEmpty) sigChallenges.add(sig);

      final totalBytes =
          int.tryParse((fmt['contentLength'] ?? '').toString()) ?? 0;
      final isMp4 = (fmt['mimeType'] ?? '').toString().contains('mp4');
      final itag = (fmt['itag'] as num?)?.toInt() ?? 0;
      parsedCandidates.add((
        url: uri,
        sig: sig,
        sigParam: sigParam,
        nParam: nVal,
        totalBytes: totalBytes,
        isMp4: isMp4,
        isMuxed: entry.isMuxed || itag == 18 || itag == 22,
        itag: itag,
      ));
    }

    if (parsedCandidates.isEmpty) {
      debugPrint(
        '[MusifyYouTube] $label all audio=${audioCandidates.length} muxed=${muxedSorted.length} formats had empty URL (hls=${hlsUrl.isNotEmpty}, dash=${dashUrl.isNotEmpty}) for $videoId',
      );
      return null;
    }

    Map<String, String?> solved = const {};
    if (isCancelled?.call() == true) return null;
    if (WebViewEJSSolver.isSupportedPlatform &&
        playerUrl != null &&
        playerUrl.isNotEmpty &&
        !_ejsFailedPlayers.contains(playerUrl) &&
        (sigChallenges.isNotEmpty || nChallenges.isNotEmpty)) {
      try {
        solved = await WebViewEJSSolver.instance.solveBulk(
          playerUrl,
          {
            if (nChallenges.isNotEmpty)
              JSChallengeType.n: nChallenges.toList(),
            if (sigChallenges.isNotEmpty)
              JSChallengeType.sig: sigChallenges.toList(),
          },
        );
      } catch (e) {
        if (e.toString().contains('item response type: error')) {
          _ejsFailedPlayers.add(playerUrl);
        }
        debugPrint('[MusifyYouTube] $label EJS bulk solve failed: $e');
      }
    }

    var skipAdaptive = false;
    for (final cand in parsedCandidates.take(3)) {
      if (isCancelled?.call() == true) return null;
      if (skipAdaptive && !cand.isMuxed) continue;
      var finalUri = cand.url;
      if (cand.sig != null) {
        final decSig = solved[cand.sig!];
        if (decSig == null || decSig.isEmpty) continue;
        finalUri = _setQueryParam(
          finalUri,
          cand.sigParam ?? 'sig',
          Uri.encodeQueryComponent(decSig),
        );
      }
      if (cand.nParam != null) {
        final decN = solved[cand.nParam!];
        if (decN != null && decN.isNotEmpty) {
          finalUri = _setQueryParam(
            finalUri,
            'n',
            Uri.encodeQueryComponent(decN),
          );
        }
      }

      // Single-roundtrip fast start: register directly on the local proxy (which
      // opens the real stream GET and validates HTTP 200/206 + first 32KB in ONE
      // roundtrip), running an optional mid-file probe in parallel ONLY for large
      // adaptive streams so we catch mid-stream 403s without adding a second RTT.
      if (isCancelled?.call() == true) return null;
      final proxy = _proxy ??= _LocalYouTubeProxy();
      Future<({bool ok, bool forbidden})>? midCheckFuture;
      if (!cand.isMuxed && cand.totalBytes > 800000) {
        final midStart =
            cand.totalBytes > 2400000 ? cand.totalBytes ~/ 2 : 700000;
        final midEnd = midStart + 4095 < cand.totalBytes - 1
            ? midStart + 4095
            : cand.totalBytes - 1;
        midCheckFuture = _probeUrlRange(
          finalUri,
          midStart,
          midEnd,
          userAgent: userAgent,
          tag: cand.itag,
        );
      }

      final reg = await proxy.registerDirectUrl(
        videoId: videoId,
        url: finalUri,
        totalBytes: cand.totalBytes,
        ext: cand.isMp4 ? 'm4a' : 'webm',
        mimeType: cand.isMp4 ? 'audio/mp4' : 'audio/webm',
        userAgent: userAgent,
        cookieHeader: cookieHeader,
      );

      if (reg.url != null && isCancelled?.call() == true) {
        proxy.cancelUrl(reg.url);
        return null;
      }

      var midForbidden = false;
      var midOk = true;
      if (reg.url != null && midCheckFuture != null) {
        final mid = await midCheckFuture;
        midOk = mid.ok;
        midForbidden = mid.forbidden;
      }

      if (reg.url != null && midOk) {
        if (isCancelled?.call() == true) {
          proxy.cancelUrl(reg.url);
          return null;
        }
        debugPrint(
          '[MusifyYouTube] Verified FULL direct stream $videoId via $label itag=${cand.itag}',
        );
        return reg.url;
      }

      if (reg.url != null && !midOk) {
        proxy.cancelUrl(reg.url);
      }

      final forbidden = reg.forbidden || midForbidden;
      if (forbidden) {
        onForbidden?.call();
        if (!cand.isMuxed) {
          // Adaptive stream rejected by CDN (e.g. PoToken required); skip other adaptive
          // bitrates but STILL allow progressive muxed itag=18 fallback to run.
          skipAdaptive = true;
          continue;
        }
        break;
      }
    }
    return null;
  }

  Future<bool> _probeHlsPlaylist(String url, {String label = 'hls'}) async {
    try {
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
        return false;
      }
      final resp = await _http.get(uri).timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200 || !resp.body.contains('#EXTM3U')) {
        debugPrint('[MusifyYouTube] $label master m3u8 HTTP ${resp.statusCode}');
        return false;
      }
      // Verify at least one child audio/variant playlist is reachable cleanly
      final audioUriMatch = RegExp(
        r'#EXT-X-MEDIA:[^\r\n]*TYPE=AUDIO[^\r\n]*URI="([^"]+)"',
      ).firstMatch(resp.body);
      final variantMatch = RegExp(
        r'^(https://[^\s]+)$',
        multiLine: true,
      ).firstMatch(resp.body);
      final childRaw = audioUriMatch?.group(1) ?? variantMatch?.group(1);
      if (childRaw == null) return true;
      final childUri = uri.resolve(childRaw);
      final childResp =
          await _http.get(childUri).timeout(const Duration(seconds: 4));
      if (childResp.statusCode != 200 || !childResp.body.contains('#EXTM3U')) {
        debugPrint('[MusifyYouTube] $label child m3u8 HTTP ${childResp.statusCode}');
        return false;
      }
      return true;
    } catch (e) {
      debugPrint('[MusifyYouTube] $label m3u8 probe error: $e');
      return false;
    }
  }

  Future<({bool ok, bool forbidden})> _probeUrlRange(
    Uri url,
    int start,
    int end, {
    String? userAgent,
    int tag = 0,
  }) async {
    try {
      if (!url.hasScheme || url.host.isEmpty) {
        return (ok: false, forbidden: false);
      }
      final clientParam = url.queryParameters['c'] ?? '';
      final useRangeHeader =
          clientParam == 'ANDROID' || clientParam == 'MWEB' || tag == 18 || tag == 22;
      final resp = await _sendRangeProbe(
        url,
        start: start,
        end: end,
        useRangeHeader: useRangeHeader,
        userAgent: userAgent,
      );
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        debugPrint(
          '[MusifyYouTube] Probe failed itag=$tag range=$start-$end c=$clientParam HTTP ${resp.statusCode}',
        );
        await resp.stream.drain<void>();
        return (ok: false, forbidden: resp.statusCode == 403);
      }
      var hasBytes = false;
      await for (final chunk in resp.stream.take(1)) {
        if (chunk.isNotEmpty) {
          hasBytes = true;
          break;
        }
      }
      return (ok: hasBytes, forbidden: false);
    } catch (e) {
      debugPrint('[MusifyYouTube] Probe error itag=$tag range=$start-$end: $e');
      return (ok: false, forbidden: false);
    }
  }

  Future<http.StreamedResponse> _sendRangeProbe(
    Uri url, {
    required int start,
    required int end,
    required bool useRangeHeader,
    String? userAgent,
  }) {
    final req = useRangeHeader
        ? http.Request('GET', url)
        : http.Request('GET', _withRangeQueryParam(url, '$start-$end'));
    if (useRangeHeader) {
      req.headers['Range'] = 'bytes=$start-$end';
    }
    if (userAgent != null && userAgent.isNotEmpty) {
      req.headers['User-Agent'] = userAgent;
    }
    return _http.send(req).timeout(const Duration(seconds: 4));
  }

  void dispose() {
    _proxy?.dispose();
    _ytHttpClient.close();
    _yt.close();
  }
}

class _ProxyStreamEntry {
  _ProxyStreamEntry({
    this.videoId,
    required this.streamUrl,
    required this.totalBytes,
    required this.ext,
    required this.mimeType,
    required this.userAgent,
    this.cookieHeader,
  });

  final String? videoId;
  final Uri streamUrl;
  int totalBytes;
  final String ext;
  final String mimeType;
  final String? userAgent;
  final String? cookieHeader;
  File? cacheFile;
  int downloadedBytes = 0;
  bool downloadStarted = false;
  bool downloadDone = false;
  bool hitForbidden = false;
  bool _disposed = false;
  http.Client? _downloadClient;
  final Completer<bool> _firstBytesCompleter = Completer<bool>();

  // Wait for enough initial bytes (32KB) so container headers + first audio
  // frames are physically written to disk before libmpv / ExoPlayer opens it.
  static const int _minInitialBytes = 32768;

  Future<bool> waitForInitialBytes() => _firstBytesCompleter.future
      .timeout(const Duration(seconds: 8), onTimeout: () => downloadedBytes > 0);

  void startBackgroundDownload(String token) {
    if (downloadStarted) return;
    downloadStarted = true;
    unawaited(_downloadAll(token));
  }

  Future<void> _downloadAll(String token) async {
    final client = http.Client();
    _downloadClient = client;

    try {
      final file = File('${Directory.systemTemp.path}/musify_$token.$ext');
      cacheFile = file;
      // CRITICAL on Windows: use unbuffered RandomAccessFile.writeFrom BEFORE
      // incrementing downloadedBytes! Buffered IOSink kept bytes in RAM until
      // EOF, causing libmpv reads from 127.0.0.1 to stall at 0:00 until seek.
      final writeRaf = await file.open(mode: FileMode.writeOnly);

      try {
        final clientParam = streamUrl.queryParameters['c'] ?? '';
        final useRangeHeader = clientParam == 'ANDROID';
        final targetEnd = totalBytes > 0 ? totalBytes - 1 : 10 * 1024 * 1024;
        final upstreamReq = http.Request('GET', streamUrl);

        if (useRangeHeader) {
          upstreamReq.headers['Range'] = 'bytes=0-$targetEnd';
        }
        if (userAgent != null && userAgent!.isNotEmpty) {
          upstreamReq.headers['User-Agent'] = userAgent!;
        }
        if (clientParam == 'MWEB' ||
            clientParam == 'WEB' ||
            clientParam == 'TVHTML5') {
          upstreamReq.headers['Origin'] = 'https://www.youtube.com';
          upstreamReq.headers['Referer'] = 'https://www.youtube.com/';
        }
        if (cookieHeader != null && cookieHeader!.isNotEmpty) {
          upstreamReq.headers['Cookie'] = cookieHeader!;
        }

        final resp = await client
            .send(upstreamReq)
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode == 200 || resp.statusCode == 206) {
          // Capture actual Content-Length from HTTP response when YouTube JSON
          // omitted contentLength (common for tv/mweb progressive itag=18!), so
          // libmpv / ExoPlayer get Content-Length + Range/206 + seeking support.
          final headerLen = resp.contentLength;
          if (totalBytes <= 0 && headerLen != null && headerLen > 0) {
            totalBytes = headerLen;
          }
          await for (final chunk in resp.stream) {
            if (chunk.isEmpty) continue;
            await writeRaf.writeFrom(chunk);
            downloadedBytes += chunk.length;
            if (!_firstBytesCompleter.isCompleted &&
                downloadedBytes >= _minInitialBytes) {
              _firstBytesCompleter.complete(true);
            }
          }
          debugPrint(
            '[MusifyYouTube] Buffered full stream $token: $downloadedBytes / $totalBytes bytes',
          );
        } else {
          if (resp.statusCode == 403) {
            hitForbidden = true;
          }
          final cParam = streamUrl.queryParameters['c'] ?? '';
          final itagParam = streamUrl.queryParameters['itag'] ?? '';
          final ipParam = streamUrl.queryParameters['ip'] ?? '';
          final hasSig = streamUrl.queryParameters.containsKey('sig') ||
              streamUrl.queryParameters.containsKey('lsig');
          final hasN = streamUrl.queryParameters.containsKey('n');
          debugPrint(
            '[MusifyYouTube] Buffer HTTP ${resp.statusCode} for $token (c=$cParam itag=$itagParam ip=$ipParam sig=$hasSig n=$hasN)',
          );
          await resp.stream.drain<void>();
        }
      } finally {
        await writeRaf.close();
        if (_disposed) {
          unawaited(file.delete().catchError((_) => file));
        }
      }
    } catch (e) {
      debugPrint('[MusifyYouTube] Buffer stopped for $token: $e');
    } finally {
      if (!_firstBytesCompleter.isCompleted) {
        _firstBytesCompleter.complete(downloadedBytes > 0);
      }
      downloadDone = true;
      client.close();
      if (_downloadClient == client) {
        _downloadClient = null;
      }
    }
  }

  void disposeFile() {
    _disposed = true;
    if (!_firstBytesCompleter.isCompleted) {
      _firstBytesCompleter.complete(false);
    }
    _downloadClient?.close();
    _downloadClient = null;
    downloadDone = true;
    final f = cacheFile;
    cacheFile = null;
    if (f != null) {
      unawaited(f.delete().catchError((_) => f));
    }
  }
}

class _LocalYouTubeProxy {
  _LocalYouTubeProxy();

  HttpServer? _server;
  int? _port;
  int _counter = 0;
  final LinkedHashMap<String, _ProxyStreamEntry> _entries =
      LinkedHashMap<String, _ProxyStreamEntry>();

  Future<void> _ensureStarted() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _port = _server!.port;
    unawaited(_serveLoop(_server!));
  }

  String? getExistingUrlForVideo(String videoId) {
    if (_server == null || _port == null) return null;
    String? matchedToken;
    _ProxyStreamEntry? matchedEntry;
    for (final kv in _entries.entries) {
      final entry = kv.value;
      if (entry.videoId != videoId) continue;
      final file = entry.cacheFile;
      if (file == null || !file.existsSync() || entry.downloadedBytes <= 0) {
        continue;
      }
      // Reuse if still actively downloading OR if download completed with full audio.
      final completeEnough = !entry.downloadDone ||
          entry.totalBytes <= 0 ||
          entry.downloadedBytes >= (entry.totalBytes * 0.95).round();
      if (completeEnough) {
        matchedToken = kv.key;
        matchedEntry = entry;
        break;
      }
    }
    if (matchedToken == null || matchedEntry == null) return null;
    // Refresh LRU order so recently replayed tracks stay warm.
    _entries.remove(matchedToken);
    _entries[matchedToken] = matchedEntry;
    return 'http://127.0.0.1:$_port/stream?token=$matchedToken';
  }

  Future<({String? url, bool forbidden})> registerDirectUrl({
    String? videoId,
    required Uri url,
    required int totalBytes,
    required String ext,
    required String mimeType,
    String? userAgent,
    String? cookieHeader,
  }) async {
    await _ensureStarted();
    final token = 'yt_${++_counter}_${DateTime.now().millisecondsSinceEpoch}';
    final entry = _ProxyStreamEntry(
      videoId: videoId,
      streamUrl: url,
      totalBytes: totalBytes,
      ext: ext,
      mimeType: mimeType,
      userAgent: userAgent,
      cookieHeader: cookieHeader,
    );
    _entries[token] = entry;
    entry.startBackgroundDownload(token);

    final ok = await entry.waitForInitialBytes();
    if (!ok) {
      final forbidden = entry.hitForbidden;
      _entries.remove(token);
      entry.disposeFile();
      return (url: null, forbidden: forbidden);
    }

    while (_entries.length > 6) {
      final oldestKey = _entries.keys.first;
      final oldest = _entries.remove(oldestKey);
      oldest?.disposeFile();
    }
    return (
      url: 'http://127.0.0.1:$_port/stream?token=$token',
      forbidden: false,
    );
  }

  Future<void> _serveLoop(HttpServer server) async {
    await for (final req in server) {
      unawaited(_handleRequest(req));
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    res.persistentConnection = false;
    res.bufferOutput = false;

    var clientClosed = false;
    unawaited(
      res.done
          .then<void>((_) {
            clientClosed = true;
          })
          .catchError((_) {
            clientClosed = true;
          }),
    );

    RandomAccessFile? raf;
    try {
      final token = req.uri.queryParameters['token'];
      final entry = token == null ? null : _entries[token];
      if (entry == null || token == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      entry.startBackgroundDownload(token);
      final totalBytes = entry.totalBytes > 0
          ? entry.totalBytes
          : (entry.downloadDone && entry.downloadedBytes > 0
              ? entry.downloadedBytes
              : 0);
      final mime = entry.mimeType;

      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      res.headers.set(HttpHeaders.contentTypeHeader, mime);

      var start = 0;
      var end = totalBytes > 0 ? totalBytes - 1 : -1;
      var isRangeRequest = false;

      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && totalBytes > 0) {
        final parsed = _parseRange(rangeHeader, totalBytes);
        if (parsed == null) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalBytes');
          await res.close();
          return;
        }
        isRangeRequest = true;
        start = parsed.$1;
        end = parsed.$2;
      }

      if (isRangeRequest && totalBytes > 0) {
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$totalBytes',
        );
        res.contentLength = end - start + 1;
      } else {
        res.statusCode = HttpStatus.ok;
        if (totalBytes > 0) {
          res.contentLength = totalBytes;
        }
      }

      if (req.method == 'HEAD') {
        await res.close();
        return;
      }

      // Fast upstream pass-through for far seek-ahead / MP4 moov-at-EOF probes:
      // libmpv on Desktop often seeks to EOF to read container metadata before
      // starting playback; don't block it waiting for the full sequential download!
      if (isRangeRequest &&
          !entry.downloadDone &&
          start > entry.downloadedBytes + 131072) {
        final okUpstream = await _streamUpstreamRange(
          entry: entry,
          start: start,
          end: end,
          res: res,
          isClosed: () => clientClosed,
        );
        if (okUpstream) {
          await res.close();
          return;
        }
      }

      var cursor = start;
      while (!clientClosed && (totalBytes <= 0 || cursor <= end)) {
        final avail = entry.downloadedBytes;
        final file = entry.cacheFile;

        if (file != null && avail > cursor) {
          raf ??= await file.open(mode: FileMode.read);
          final toRead = totalBytes > 0
              ? ((avail - cursor) < (end - cursor + 1)
                  ? (avail - cursor)
                  : (end - cursor + 1))
              : (avail - cursor);
          if (toRead > 0) {
            final sliceSize = toRead > 65536 ? 65536 : toRead;
            await raf.setPosition(cursor);
            final bytes = await raf.read(sliceSize);
            if (bytes.isNotEmpty) {
              res.add(bytes);
              cursor += bytes.length;
              continue;
            }
          }
        }

        if (entry.downloadDone && avail <= cursor) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 35));
      }

      await res.close();
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  Future<bool> _streamUpstreamRange({
    required _ProxyStreamEntry entry,
    required int start,
    required int end,
    required HttpResponse res,
    required bool Function() isClosed,
  }) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', entry.streamUrl);
      req.headers['Range'] = 'bytes=$start-$end';
      if (entry.userAgent != null && entry.userAgent!.isNotEmpty) {
        req.headers['User-Agent'] = entry.userAgent!;
      }
      final cParam = entry.streamUrl.queryParameters['c'] ?? '';
      if (cParam == 'MWEB' || cParam == 'WEB' || cParam == 'TVHTML5') {
        req.headers['Origin'] = 'https://www.youtube.com';
        req.headers['Referer'] = 'https://www.youtube.com/';
      }
      if (entry.cookieHeader != null && entry.cookieHeader!.isNotEmpty) {
        req.headers['Cookie'] = entry.cookieHeader!;
      }
      final upstream =
          await client.send(req).timeout(const Duration(seconds: 6));
      if (upstream.statusCode != 200 && upstream.statusCode != 206) {
        await upstream.stream.drain<void>();
        return false;
      }
      await for (final chunk in upstream.stream) {
        if (isClosed()) break;
        if (chunk.isNotEmpty) {
          res.add(chunk);
        }
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  (int, int)? _parseRange(String header, int totalBytes) {
    final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(header);
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!) ?? 0;
    final endGroup = match.group(2);
    var end = (endGroup == null || endGroup.isEmpty)
        ? totalBytes - 1
        : (int.tryParse(endGroup) ?? totalBytes - 1);
    if (start < 0 || start >= totalBytes) return null;
    if (end >= totalBytes) end = totalBytes - 1;
    if (end < start) return null;
    return (start, end);
  }

  void cancelUrl(String? proxyUrl) {
    if (proxyUrl == null || proxyUrl.isEmpty) return;
    final uri = Uri.tryParse(proxyUrl);
    final token = uri?.queryParameters['token'];
    if (token == null || token.isEmpty) return;
    final entry = _entries[token];
    if (entry != null && !entry.downloadDone) {
      debugPrint('[MusifyYouTube] Data Saver cancelled background buffer for $token');
      _entries.remove(token);
      entry.disposeFile();
    }
  }

  void dispose() {
    for (final entry in _entries.values) {
      entry.disposeFile();
    }
    _entries.clear();
    _server?.close(force: true);
    _server = null;
  }
}

Uri _withRangeQueryParam(Uri url, String rangeValue) =>
    _setQueryParam(url, 'range', rangeValue);

Uri _setQueryParam(Uri url, String key, String value) {
  final raw = url.toString();
  final escapedKey = RegExp.escape(key);
  final existing = RegExp('([?&])$escapedKey=[^&]*');
  if (existing.hasMatch(raw)) {
    return Uri.parse(
      raw.replaceFirstMapped(
        existing,
        (m) => '${m.group(1)}$key=$value',
      ),
    );
  }
  final sep = url.hasQuery ? '&' : '?';
  return Uri.parse('$raw$sep$key=$value');
}
