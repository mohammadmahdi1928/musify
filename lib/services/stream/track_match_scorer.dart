import 'dart:math' as math;

import '../../core/utils/string_normalizer.dart';
import '../../models/music_models.dart';
import '../../models/stream_source.dart';

class TrackMatchScorer {
  static StreamCandidate scoreCandidate({
    required MusifyTrack target,
    required StreamCandidate candidate,
  }) {
    final targetTitle = target.title;
    final targetArtist = target.primaryArtist;
    final allTargetArtists = target.artists.join(' ');

    // Some YouTube / SoundCloud titles pack "Artist - Title" into the title string.
    var candTitle = candidate.title;
    var candArtist = candidate.artist;
    if (candTitle.contains(' - ')) {
      final parts = candTitle.split(' - ');
      if (parts.length >= 2) {
        final left = parts.first.trim();
        final right = parts.sublist(1).join(' - ').trim();
        final leftArtistSim = StringNormalizer.similarity(left, allTargetArtists);
        final rightTitleSim = StringNormalizer.similarity(right, targetTitle);
        if (leftArtistSim > 0.55 && rightTitleSim > 0.55) {
          candArtist = '$candArtist $left';
          candTitle = right;
        }
      }
    }

    // 1. Title similarity (45%)
    final titleSim = StringNormalizer.similarity(targetTitle, candTitle);

    // 2. Artist similarity (30%)
    double artistSim = 0.0;
    if (allTargetArtists.isNotEmpty) {
      final primarySim = StringNormalizer.similarity(targetArtist, candArtist);
      final combinedSim = StringNormalizer.similarity(
        allTargetArtists,
        '$candArtist ${candidate.title}',
      );
      artistSim = math.max(primarySim, combinedSim * 0.92);
    } else {
      artistSim = 0.7;
    }

    // 3. Duration proximity (20%)
    double durationScore = 0.7;
    var durationNote = '';
    if (target.duration.inSeconds > 0 && candidate.duration.inSeconds > 0) {
      final diffSec =
          (target.duration.inSeconds - candidate.duration.inSeconds).abs();
      if (diffSec <= 2) {
        durationScore = 1.0;
        durationNote = '±${diffSec}s';
      } else if (diffSec <= 5) {
        durationScore = 0.88;
        durationNote = '±${diffSec}s';
      } else if (diffSec <= 12) {
        durationScore = 0.62;
        durationNote = '±${diffSec}s';
      } else if (diffSec <= 25) {
        durationScore = 0.30;
        durationNote = '±${diffSec}s';
      } else if (candidate.source == AudioSourceType.dailymotion &&
          candidate.duration.inSeconds > target.duration.inSeconds &&
          diffSec <= 75 &&
          titleSim >= 0.85 &&
          artistSim >= 0.70) {
        // Official music videos on Dailymotion often have 30-75s cinematic intros/outros.
        durationScore = 0.25;
        durationNote = '+${diffSec}s MV';
      } else {
        durationScore = -0.35;
        durationNote = '${diffSec}s off';
      }
    }

    // 4. Variant guardrails (remix / live / slowed / karaoke / cover / etc.)
    const severeVariants = {
      'instrumental',
      'slowed',
      'reverb',
      'sped up',
      'speed up',
      'spedup',
      'nightcore',
      'karaoke',
      '8d',
      'chipmunk',
      'cover',
      'remix',
      'mashup',
      'bootleg',
      'bass boosted',
      'bassboosted',
    };
    final targetVariants = StringNormalizer.extractVariants(targetTitle);
    var candVariantText = '${candidate.title} ${candidate.artist}';
    if (candidate.source == AudioSourceType.archiveOrg &&
        candidate.streamUrl != null) {
      try {
        candVariantText =
            '$candVariantText ${Uri.decodeFull(candidate.streamUrl!)}';
      } catch (_) {}
    }
    final candVariants = StringNormalizer.extractVariants(candVariantText);
    var variantPenalty = 0.0;
    var hasUnwantedSevereVariant = false;
    for (final v in candVariants) {
      if (!targetVariants.contains(v)) {
        variantPenalty += 0.30;
        if (severeVariants.contains(v)) {
          hasUnwantedSevereVariant = true;
        }
      }
    }
    for (final v in targetVariants) {
      if (!candVariants.contains(v)) {
        variantPenalty += 0.16;
      }
    }

    // 5. Official channel / music song bonus (5%)
    final officialBonus = candidate.isOfficialChannel ? 0.08 : 0.0;

    final isGenericArchiveArtist =
        candidate.source == AudioSourceType.archiveOrg &&
            candArtist == 'Internet Archive' &&
            titleSim >= 0.70;
    final effectiveArtistSim = isGenericArchiveArtist ? 0.72 : artistSim;

    final rawScore = (titleSim * 0.45) +
        (effectiveArtistSim * 0.30) +
        (durationScore * 0.20) +
        officialBonus -
        variantPenalty;

    var finalScore = rawScore.clamp(0.0, 1.0);
    if (hasUnwantedSevereVariant) {
      finalScore = math.min(finalScore, 0.46);
    }
    // Reject completely unrelated artist or title matches so foreign tracks never
    // accidentally match an unrelated song via duration or random shared word.
    if (titleSim < 0.25 ||
        (!isGenericArchiveArtist &&
            allTargetArtists.isNotEmpty &&
            artistSim < 0.22)) {
      finalScore = math.min(finalScore, 0.34);
    }
    // Reject truncated/short-cut/demo uploads that are missing >28% of the song.
    if (target.duration.inSeconds >= 60 && candidate.duration.inSeconds > 0) {
      final ratio = candidate.duration.inSeconds / target.duration.inSeconds;
      if (ratio < 0.72) {
        finalScore = math.min(finalScore, 0.45);
      }
    }
    final pct = (finalScore * 100).round();
    final parts = <String>[
      '$pct% match',
      if (durationNote.isNotEmpty) durationNote,
      if (candidate.isOfficialChannel) 'Official',
    ];

    return candidate.copyWith(
      matchScore: finalScore,
      matchNotes: parts.join(' · '),
    );
  }
}
