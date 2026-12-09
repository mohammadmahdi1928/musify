import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/string_normalizer.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import '../../services/lyrics/lyrics_service.dart';

Future<void> showLyricsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _LyricsSheet(),
  );
}

class _LyricsSheet extends ConsumerStatefulWidget {
  const _LyricsSheet();

  @override
  ConsumerState<_LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends ConsumerState<_LyricsSheet> {
  String? _loadedTrackId;
  bool _loading = true;
  TrackLyrics? _lyrics;
  int _lastActiveIndex = -1;
  bool _userScrolling = false;
  DateTime _lastManualScroll = DateTime.fromMillisecondsSinceEpoch(0);
  final List<GlobalKey> _lineKeys = [];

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
    final scheme = Theme.of(context).colorScheme;
    final s = context.l10n;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final lineAnimDuration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 340);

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

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.80,
        minChildSize: 0.48,
        maxChildSize: 0.95,
        builder: (context, scrollCtrl) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track?.title ?? s.lyrics,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          if (track != null)
                            Text(
                              track.artistDisplay,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    if (lyrics != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusPill),
                        ),
                        child: Text(
                          lyrics.isSynced
                              ? '${lyrics.sourceLabel} · ${s.syncedBadge}'
                              : lyrics.sourceLabel,
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: scheme.onSecondaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(strokeWidth: 2.6),
                              const SizedBox(height: 12),
                              Text(s.loadingLyrics),
                            ],
                          ),
                        ),
                      )
                    : lyrics == null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.lyrics_outlined,
                                    size: 42,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    s.noLyricsFound,
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    s.checkedLyricsSources,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : lyrics.instrumental
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(28),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.music_note_rounded,
                                        size: 42,
                                        color: scheme.primary,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        s.instrumentalTrack,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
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
                                  } else if (n is ScrollEndNotification) {
                                    if (_userScrolling) {
                                      _userScrolling = false;
                                      _lastManualScroll = DateTime.now();
                                    }
                                  }
                                  return false;
                                },
                                child: ListView.builder(
                                  controller: scrollCtrl,
                                  physics: const BouncingScrollPhysics(
                                    parent: AlwaysScrollableScrollPhysics(),
                                  ),
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    24,
                                    20,
                                    140,
                                  ),
                                  itemCount: lyrics.lines.length,
                                  itemBuilder: (context, index) {
                                    final line = lyrics.lines[index];
                                    final isRtlLine = StringNormalizer
                                        .containsPersian(line.text);
                                    final isActive = lyrics.isSynced &&
                                        index == activeIdx;
                                    final isPast = lyrics.isSynced &&
                                        activeIdx >= 0 &&
                                        index < activeIdx;
                                    final isNear = lyrics.isSynced &&
                                        activeIdx >= 0 &&
                                        (index - activeIdx).abs() == 1;

                                    final targetOpacity = !lyrics.isSynced ||
                                            isActive
                                        ? 1.0
                                        : isPast
                                            ? 0.38
                                            : (isNear ? 0.70 : 0.50);
                                    final targetScale =
                                        !lyrics.isSynced || isActive
                                            ? 1.0
                                            : 0.94;
                                    final targetOffset = !lyrics.isSynced
                                        ? Offset.zero
                                        : isActive
                                            ? Offset.zero
                                            : (isPast
                                                ? const Offset(0, -0.04)
                                                : const Offset(0, 0.04));

                                    final baseStyle = Theme.of(context)
                                        .textTheme
                                        .titleLarge!;
                                    final textStyle = baseStyle.copyWith(
                                      fontFamily: isRtlLine
                                          ? 'Estedad'
                                          : baseStyle.fontFamily,
                                      letterSpacing: isRtlLine ? 0 : baseStyle.letterSpacing,
                                      fontSize: isRtlLine ? 21 : 22,
                                      height: isRtlLine ? 1.65 : 1.42,
                                      fontWeight: isActive || !lyrics.isSynced
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: !lyrics.isSynced || isActive
                                          ? scheme.onSurface
                                          : scheme.onSurfaceVariant,
                                    );

                                    return Padding(
                                      key: index < _lineKeys.length
                                          ? _lineKeys[index]
                                          : null,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 5,
                                      ),
                                      child: Directionality(
                                        textDirection: isRtlLine
                                            ? TextDirection.rtl
                                            : TextDirection.ltr,
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(
                                            AppTheme.radiusCard,
                                          ),
                                          onTap: line.time == null
                                              ? null
                                              : () {
                                                  _lastManualScroll =
                                                      DateTime.fromMillisecondsSinceEpoch(
                                                    0,
                                                  );
                                                  ref
                                                      .read(
                                                        playerProvider.notifier,
                                                      )
                                                      .seek(line.time!);
                                                },
                                          child: AnimatedContainer(
                                            duration: lineAnimDuration,
                                            curve: Curves.easeOutCubic,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isActive
                                                  ? scheme.primaryContainer
                                                      .withValues(alpha: 0.34)
                                                  : Colors.transparent,
                                              borderRadius:
                                                  BorderRadius.circular(
                                                AppTheme.radiusCard,
                                              ),
                                            ),
                                            child: AnimatedSlide(
                                              duration: lineAnimDuration,
                                              curve: Curves.easeOutCubic,
                                              offset: targetOffset,
                                              child: AnimatedOpacity(
                                                duration: lineAnimDuration,
                                                curve: Curves.easeOutCubic,
                                                opacity: targetOpacity,
                                                child: AnimatedScale(
                                                  duration: lineAnimDuration,
                                                  curve: Curves.easeOutCubic,
                                                  scale: targetScale,
                                                  alignment: isRtlLine
                                                      ? Alignment.centerRight
                                                      : Alignment.centerLeft,
                                                  child:
                                                      AnimatedDefaultTextStyle(
                                                    duration: lineAnimDuration,
                                                    curve: Curves.easeOutCubic,
                                                    style: textStyle,
                                                    child: SizedBox(
                                                      width: double.infinity,
                                                      child: Text(
                                                        line.text,
                                                        textAlign: isRtlLine
                                                            ? TextAlign.right
                                                            : TextAlign.left,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
              ),
            ],
          );
        },
      ),
    );
  }
}
