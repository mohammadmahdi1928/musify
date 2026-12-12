import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/utils/artwork_color_extractor.dart';
import '../../core/utils/string_normalizer.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import '../../services/lyrics/lyrics_service.dart';

/// Full-pane Spotify Desktop-style synced lyrics view shown directly inside the
/// main desktop canvas (no bottom sheet).
class DesktopLyricsView extends ConsumerStatefulWidget {
  const DesktopLyricsView({
    super.key,
    required this.onClose,
  });

  final VoidCallback onClose;

  @override
  ConsumerState<DesktopLyricsView> createState() => _DesktopLyricsViewState();
}

class _DesktopLyricsViewState extends ConsumerState<DesktopLyricsView> {
  String? _loadedTrackId;
  String? _loadedArtUrl;
  Color _baseColor = ArtworkColorExtractor.defaultColor;
  bool _loading = true;
  TrackLyrics? _lyrics;
  int _lastActiveIndex = -1;
  bool _userScrolling = false;
  DateTime _lastManualScroll = DateTime.fromMillisecondsSinceEpoch(0);
  final List<GlobalKey> _lineKeys = [];

  Future<void> _updateArtworkColor(String? artUrl) async {
    _loadedArtUrl = artUrl;
    final cached = ArtworkColorExtractor.peekCached(artUrl);
    if (cached != null) {
      if (mounted && _baseColor != cached) {
        setState(() => _baseColor = cached);
      }
      return;
    }
    final extracted = await ArtworkColorExtractor.extract(artUrl);
    if (mounted && _loadedArtUrl == artUrl && _baseColor != extracted) {
      setState(() => _baseColor = extracted);
    }
  }

  Future<void> _loadForTrack(MusifyTrack track) async {
    _loadedTrackId = track.id;
    setState(() {
      _loading = true;
      _lyrics = null;
      _lastActiveIndex = -1;
    });
    final res = await ref.read(lyricsServiceProvider).getLyricsForTrack(track);
    if (!mounted || _loadedTrackId != track.id) return;
    _lineKeys
      ..clear()
      ..addAll(List.generate(res?.lines.length ?? 0, (_) => GlobalKey()));
    setState(() {
      _loading = false;
      _lyrics = res;
    });
  }

  int _findActiveLineIndex(List<LyricLine> lines, Duration pos) {
    var active = -1;
    for (var i = 0; i < lines.length; i++) {
      final t = lines[i].time;
      if (t == null) continue;
      if (t <= pos + const Duration(milliseconds: 260)) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  void _scrollToActive(int index, {required bool reduceMotion}) {
    if (index < 0 || index >= _lineKeys.length) return;
    if (_userScrolling ||
        DateTime.now().difference(_lastManualScroll) <
            const Duration(seconds: 4)) {
      return;
    }
    final ctx = _lineKeys[index].currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.34,
      duration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 520),
      curve: Curves.easeOutQuart,
    );
  }

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerProvider);
    final track = playerState.currentTrack;
    final l10n = context.l10n;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final lineAnimDuration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 300);

    final artUrl =
        track?.artworkUrl ?? playerState.resolvedStream?.activeCandidate.artworkUrl;
    if (artUrl != _loadedArtUrl) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateArtworkColor(artUrl);
      });
    }

    if (track != null && _loadedTrackId != track.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadForTrack(track);
      });
    }

    final lyrics = _lyrics;
    final activeIdx = (lyrics != null && lyrics.isSynced)
        ? _findActiveLineIndex(lyrics.lines, playerState.position)
        : -1;

    if (activeIdx != _lastActiveIndex && activeIdx >= 0) {
      _lastActiveIndex = activeIdx;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToActive(activeIdx, reduceMotion: reduceMotion);
      });
    }

    final topColor = _baseColor;
    final midColor = Color.lerp(_baseColor, Colors.black, 0.24)!;
    final bottomColor = Color.lerp(_baseColor, Colors.black, 0.48)!;
    final upcomingColor = Color.lerp(_baseColor, Colors.white, 0.72)!;

    return AnimatedContainer(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 460),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topColor, midColor, bottomColor],
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 18, 20, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track?.title ?? l10n.lyrics,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      if (track != null)
                        Text(
                          track.artistDisplay,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                        ),
                    ],
                  ),
                ),
                if (lyrics != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.24),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      lyrics.sourceLabel,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                    ),
                  ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: l10n.t('Close lyrics', 'بستن متن آهنگ'),
                  color: Colors.white,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: track == null
                ? Center(
                    child: Text(
                      l10n.t(
                        'Play a track to see synced lyrics.',
                        'برای دیدن متن آهنگ، یک آهنگ پخش کنید.',
                      ),
                      style: const TextStyle(color: Colors.white70, fontSize: 18),
                    ),
                  )
                : _loading
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : lyrics == null || lyrics.lines.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.lyrics_outlined,
                                    size: 52,
                                    color: Colors.white.withValues(alpha: 0.6),
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    l10n.t(
                                      'No lyrics available for this track.',
                                      'متن آهنگ برای این قطعه در دسترس نیست.',
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(color: Colors.white),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : NotificationListener<ScrollNotification>(
                            onNotification: (n) {
                              if (n is ScrollStartNotification &&
                                  n.dragDetails != null) {
                                _userScrolling = true;
                                _lastManualScroll = DateTime.now();
                              } else if (n is ScrollEndNotification) {
                                _userScrolling = false;
                              }
                              return false;
                            },
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 56,
                                vertical: 44,
                              ),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 820),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: List.generate(
                                      lyrics.lines.length,
                                      (i) {
                                        final line = lyrics.lines[i];
                                        final isActive = i == activeIdx;
                                        final isPast = activeIdx >= 0 && i < activeIdx;
                                        final isRtl =
                                            StringNormalizer.containsPersian(
                                          line.text,
                                        );
                                        final textColor = isActive
                                            ? Colors.white
                                            : isPast
                                                ? Colors.white
                                                    .withValues(alpha: 0.42)
                                                : upcomingColor;

                                        return Container(
                                          key: i < _lineKeys.length
                                              ? _lineKeys[i]
                                              : null,
                                          margin: const EdgeInsets.symmetric(
                                            vertical: 10,
                                          ),
                                          child: InkWell(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            onTap: line.time == null
                                                ? null
                                                : () {
                                                    _lastManualScroll =
                                                        DateTime.fromMillisecondsSinceEpoch(
                                                      0,
                                                    );
                                                    ref
                                                        .read(
                                                          playerProvider
                                                              .notifier,
                                                        )
                                                        .seek(line.time!);
                                                  },
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 6,
                                              ),
                                              child: AnimatedDefaultTextStyle(
                                                duration: lineAnimDuration,
                                                curve: Curves.easeOutCubic,
                                                style: TextStyle(
                                                  fontFamily: isRtl
                                                      ? 'Estedad'
                                                      : null,
                                                  fontSize: isActive ? 34 : 30,
                                                  height: isRtl ? 1.55 : 1.32,
                                                  fontWeight: FontWeight.w800,
                                                  color: textColor,
                                                ),
                                                child: Text(
                                                  line.text,
                                                  textDirection: isRtl
                                                      ? TextDirection.rtl
                                                      : TextDirection.ltr,
                                                  textAlign: isRtl
                                                      ? TextAlign.right
                                                      : TextAlign.left,
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}
