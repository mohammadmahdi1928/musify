import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../models/stream_source.dart';
import '../../providers/app_providers.dart';
import 'source_badge.dart';

Future<void> showSourceInspectorSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => const _SourceInspectorSheet(),
  );
}

class _SourceInspectorSheet extends ConsumerStatefulWidget {
  const _SourceInspectorSheet();

  @override
  ConsumerState<_SourceInspectorSheet> createState() =>
      _SourceInspectorSheetState();
}

class _SourceInspectorSheetState extends ConsumerState<_SourceInspectorSheet> {
  bool _loadingAll = false;

  Future<void> _loadAllSources() async {
    if (_loadingAll) return;
    setState(() => _loadingAll = true);
    try {
      await ref
          .read(playerProvider.notifier)
          .discoverAlternativesForCurrentTrack();
    } finally {
      if (mounted) setState(() => _loadingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerProvider);
    final track = playerState.currentTrack;
    final resolved = playerState.resolvedStream;
    final scheme = Theme.of(context).colorScheme;

    final l10n = context.l10n;
    if (track == null) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.noTrackSelected),
        ),
      );
    }

    final candidates = resolved?.allCandidates ?? const <StreamCandidate>[];
    final active = resolved?.activeCandidate;

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.88,
        builder: (context, scrollController) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.t('Audio source matches', 'منابع صوتی یافت‌شده'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${track.title} · ${track.artistDisplay}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _loadingAll ? null : _loadAllSources,
                      icon: _loadingAll
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.search, size: 16),
                      label: Text(l10n.t('Check all', 'بررسی همه')),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: candidates.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          playerState.isResolving
                              ? l10n.findingAudioSource
                              : l10n.t(
                                  'Tap "Check all" to compare Radio Javan, YouTube Music, SoundCloud, and Audius.',
                                  'دکمه «بررسی همه» را بزنید تا منابع مختلف مقایسه شوند.',
                                ),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      )
                    : ListView.separated(
                        controller: scrollController,
                        padding: const EdgeInsets.all(16),
                        itemCount: candidates.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final cand = candidates[index];
                          final isSelected = active != null &&
                              active.source == cand.source &&
                              active.sourceId == cand.sourceId;

                          return Material(
                            color: isSelected
                                ? scheme.primaryContainer.withValues(alpha: 0.45)
                                : scheme.surfaceContainer,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusCard),
                              side: BorderSide(
                                color: isSelected
                                    ? scheme.primary
                                    : context.musifyPalette.borderSubtle,
                              ),
                            ),
                            child: InkWell(
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusCard),
                              onTap: () {
                                Navigator.of(context).pop();
                                ref
                                    .read(playerProvider.notifier)
                                    .switchCandidate(cand);
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              SourceBadge(
                                                source: cand.source,
                                                matchPercent:
                                                    cand.matchScore > 0
                                                        ? cand.matchPercent
                                                        : null,
                                              ),
                                              if (isSelected) ...[
                                                const SizedBox(width: 8),
                                                Text(
                                                  l10n.t('Active', 'فعال'),
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .labelSmall
                                                      ?.copyWith(
                                                        color: scheme.primary,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            cand.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(fontSize: 14),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            [
                                              cand.artist,
                                              if (cand.duration > Duration.zero)
                                                formatDuration(cand.duration),
                                              if (cand.matchNotes.isNotEmpty)
                                                cand.matchNotes,
                                            ].join(' · '),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Icon(
                                      isSelected
                                          ? Icons.check_circle
                                          : Icons.play_arrow_rounded,
                                      color: isSelected
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
