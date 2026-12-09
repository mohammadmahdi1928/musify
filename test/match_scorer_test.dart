import 'package:flutter_test/flutter_test.dart';
import 'package:musify/core/utils/persian_artist_detector.dart';
import 'package:musify/core/utils/string_normalizer.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/models/stream_source.dart';
import 'package:musify/services/stream/track_match_scorer.dart';
import 'package:musify/services/stream/youtube_music_provider.dart';

void main() {
  group('StringNormalizer', () {
    test('normalizes Persian/Arabic characters and ZWNJ', () {
      expect(
        StringNormalizer.cleanTrackTitle('عشق\u200Cي با تو (Official Audio)'),
        'عشقی با تو',
      );
      expect(StringNormalizer.containsPersian('شادمهر عقیلی'), isTrue);
      expect(StringNormalizer.containsPersian('Daft Punk'), isFalse);
    });

    test('extracts variant keywords accurately', () {
      expect(
        StringNormalizer.extractVariants('Blinding Lights (Slowed + Reverb)'),
        containsAll(['slowed', 'reverb']),
      );
      expect(
        StringNormalizer.extractVariants('Track Title (Official Video)'),
        isEmpty,
      );
    });
  });

  group('TrackMatchScorer', () {
    const target = MusifyTrack(
      id: 'sp_1',
      title: 'Instant Crush',
      artists: ['Daft Punk', 'Julian Casablancas'],
      duration: Duration(minutes: 5, seconds: 37),
    );

    test('ranks exact song higher than remix or slowed versions', () {
      const exact = StreamCandidate(
        source: AudioSourceType.youtubeMusic,
        sourceId: 'yt_exact',
        title: 'Instant Crush (feat. Julian Casablancas)',
        artist: 'Daft Punk',
        duration: Duration(minutes: 5, seconds: 38),
        matchScore: 0,
        isOfficialChannel: true,
      );

      const slowed = StreamCandidate(
        source: AudioSourceType.soundCloud,
        sourceId: 'sc_slowed',
        title: 'Instant Crush (Slowed + Reverb)',
        artist: 'Random Uploader',
        duration: Duration(minutes: 6, seconds: 25),
        matchScore: 0,
      );

      const snippet = StreamCandidate(
        source: AudioSourceType.soundCloud,
        sourceId: 'sc_short',
        title: 'Instant Crush',
        artist: 'Daft Punk',
        duration: Duration(seconds: 32),
        matchScore: 0,
      );

      final scoredExact =
          TrackMatchScorer.scoreCandidate(target: target, candidate: exact);
      final scoredSlowed =
          TrackMatchScorer.scoreCandidate(target: target, candidate: slowed);
      final scoredSnippet =
          TrackMatchScorer.scoreCandidate(target: target, candidate: snippet);

      expect(scoredExact.matchScore, greaterThan(0.85));
      expect(scoredExact.matchScore, greaterThan(scoredSlowed.matchScore));
      expect(scoredExact.matchScore, greaterThan(scoredSnippet.matchScore));
    });

    test('parses Artist - Title formatted candidates accurately', () {
      const persianTarget = MusifyTrack(
        id: 'sp_fa',
        title: 'تقدیر',
        artists: ['Shadmehr Aghili'],
        duration: Duration(minutes: 4, seconds: 12),
      );

      const combinedTitleCandidate = StreamCandidate(
        source: AudioSourceType.radioJavan,
        sourceId: 'rj_1',
        title: 'Shadmehr Aghili - تقدیر',
        artist: 'Radio Javan',
        duration: Duration(minutes: 4, seconds: 11),
        matchScore: 0,
        isOfficialChannel: true,
      );

      final scored = TrackMatchScorer.scoreCandidate(
        target: persianTarget,
        candidate: combinedTitleCandidate,
      );

      expect(scored.matchScore, greaterThan(0.80));
    });

    test('rejects spaced-letter (s l o w e d) and Archive.org slowed uploads below threshold', () {
      const target = MusifyTrack(
        id: 'sp_selena',
        title: 'Love You Like A Love Song',
        artists: ['Selena Gomez & The Scene'],
        duration: Duration(minutes: 3, seconds: 8),
      );

      const spacedSlowed = StreamCandidate(
        source: AudioSourceType.archiveOrg,
        sourceId: 'arch_1',
        title: 'Love You Like A Love Song - Selena Gomez (s l o w e d)',
        artist: 'Internet Archive',
        streamUrl:
            'https://archive.org/download/item/love%20you%20like%20a%20love%20song%20(s%20l%20o%20w%20e%20d).mp3',
        duration: Duration(minutes: 3, seconds: 10),
        matchScore: 0,
      );

      expect(
        StringNormalizer.extractVariants('Love Song (s l o w e d) + r e v e r b'),
        containsAll(['slowed', 'reverb']),
      );
      final scored = TrackMatchScorer.scoreCandidate(
        target: target,
        candidate: spacedSlowed,
      );
      expect(scored.matchScore, lessThan(0.50));
    });

    test('caps Instrumental uploads below threshold and tolerates Dailymotion official MV intro', () {
      const target = MusifyTrack(
        id: 'sp_blinding',
        title: 'Blinding Lights',
        artists: ['The Weeknd'],
        duration: Duration(minutes: 3, seconds: 20),
      );

      const instrumental = StreamCandidate(
        source: AudioSourceType.archiveOrg,
        sourceId: 'arch_inst',
        title: '01 Blinding Lights - Instrumental',
        artist: 'The Weeknd',
        duration: Duration(minutes: 3, seconds: 22),
        matchScore: 0,
      );

      const dmMusicVideo = StreamCandidate(
        source: AudioSourceType.dailymotion,
        sourceId: 'x7qabcd',
        title: 'The Weeknd - Blinding Lights (Official Video)',
        artist: 'The Weeknd',
        duration: Duration(minutes: 4, seconds: 22),
        matchScore: 0,
        isOfficialChannel: true,
      );

      final scoredInst = TrackMatchScorer.scoreCandidate(
        target: target,
        candidate: instrumental,
      );
      final scoredDm = TrackMatchScorer.scoreCandidate(
        target: target,
        candidate: dmMusicVideo,
      );

      expect(scoredInst.matchScore, lessThan(0.50));
      expect(scoredDm.matchScore, greaterThanOrEqualTo(0.75));
    });

    test('YouTubeMusicProvider.buildSapisidHash generates valid SAPISIDHASH header', () {
      final hash = YouTubeMusicProvider.buildSapisidHash(
        'PREF=f4=4000000; SAPISID=abc123XYZ/def456; SID=xyz',
        timestampSec: 1700000000,
      );
      expect(hash, isNotNull);
      expect(hash, startsWith('SAPISIDHASH 1700000000_'));
      expect(hash!.split('_').last.length, 40);
    });
  });

  group('PersianArtistDetector', () {
    test('detects Iranian artists written in both Persian and English', () {
      expect(
        PersianArtistDetector.isLikelyIranian(
          title: 'Tasvir',
          artists: ['Shadmehr Aghili'],
        ),
        isTrue,
      );
      expect(
        PersianArtistDetector.isLikelyIranian(
          title: 'تقدیر',
          artists: ['شادمهر عقیلی'],
        ),
        isTrue,
      );
      expect(
        PersianArtistDetector.isLikelyIranian(
          title: 'Aman Az Darde Doori',
          artists: ['Homayra'],
        ),
        isTrue,
      );
      expect(
        PersianArtistDetector.isLikelyIranian(
          title: 'Blinding Lights',
          artists: ['The Weeknd'],
        ),
        isFalse,
      );
    });
  });
}
