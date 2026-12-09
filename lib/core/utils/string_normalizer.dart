import 'dart:math' as math;

class StringNormalizer {
  static final RegExp _persianRegex = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _bracketNoise = RegExp(
    r'[\(\[\{].*?(official|video|audio|lyrics|lyric|hd|4k|hq|mv|visualizer|explicit|clean|remaster|remastered|album\s+version|single\s+version|original\s+version|feat\.?|ft\.?).*?[\)\]\}]',
    caseSensitive: false,
  );
  static final RegExp _featSuffix = RegExp(
    r'\b(feat\.?|ft\.?|featuring)\b.*$',
    caseSensitive: false,
  );
  static final RegExp _punctuation = RegExp(
    r'[^\p{L}\p{N}\s]',
    unicode: true,
  );
  static final RegExp _multiSpace = RegExp(r'\s+');

  static const List<String> variantKeywords = [
    'remix',
    'edit',
    'bootleg',
    'rework',
    'flip',
    'techno',
    'hardstyle',
    'club',
    'extended',
    'dub',
    'vip',
    'mash',
    'tribute',
    'ringtone',
    'loop',
    'type beat',
    'live',
    'acoustic',
    'instrumental',
    'slowed',
    'slow',
    'reverb',
    'sped up',
    'speed up',
    'spedup',
    'nightcore',
    'karaoke',
    'cover',
    '8d',
    'mashup',
    'bass boosted',
    'bassboosted',
    'chipmunk',
    'lofi',
    'lo fi',
    'dj',
    'unplugged',
    'demo',
    'short',
    'short version',
    'cut',
    'preview',
    'sample',
    'clip',
    'concert',
    'reaction',
    'teaser',
    'snippet',
  ];

  static final RegExp _officialEditPhrase = RegExp(
    r'\b(radio|single|album|clean|explicit)\s+edit\b',
    caseSensitive: false,
  );

  static bool containsPersian(String input) => _persianRegex.hasMatch(input);

  static String normalizePersianChars(String input) {
    return input
        .replaceAll('\u064A', '\u06CC') // Arabic Yeh -> Persian Yeh
        .replaceAll('\u0649', '\u06CC') // Alef Maksura -> Persian Yeh
        .replaceAll('\u0643', '\u06A9') // Arabic Kaf -> Persian Kaf
        .replaceAll('\u0629', '\u0647') // Teh Marbuta -> Heh
        .replaceAll('\u0623', '\u0627')
        .replaceAll('\u0625', '\u0627')
        .replaceAll('\u0622', '\u0627')
        .replaceAll('\u200C', '') // Remove ZWNJ for consistent word matching
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), ''); // Arabic diacritics
  }

  static final RegExp _leadingTrackNo = RegExp(r'^\d{1,2}\s*[\.\-]\s*');
  static final RegExp _editionSuffix = RegExp(
    r"\s*[-–]?\s*\b(radio\s+edit|mix\s*'?\d+|remaster(?:ed)?(?:\s*\d{4})?|single\s+version|album\s+version|original\s+mix)\b.*$",
    caseSensitive: false,
  );

  static String cleanTrackTitle(String input) {
    var out = normalizePersianChars(input).toLowerCase().trim();
    out = out.replaceAll(_leadingTrackNo, '');
    out = out.replaceAll(_bracketNoise, ' ');
    out = out.replaceAll(_editionSuffix, ' ');
    out = out.replaceAll(_featSuffix, ' ');
    out = out.replaceAll(_punctuation, ' ');
    out = out.replaceAll(_multiSpace, ' ').trim();
    return out;
  }

  static String cleanSimple(String input) {
    var out = normalizePersianChars(input).toLowerCase().trim();
    out = out.replaceAll(_punctuation, ' ');
    out = out.replaceAll(_multiSpace, ' ').trim();
    return out;
  }

  static List<String> tokenize(String input) {
    final cleaned = cleanSimple(input);
    if (cleaned.isEmpty) return const [];
    return cleaned.split(' ').where((t) => t.isNotEmpty).toList();
  }

  static final RegExp _spacedLetters = RegExp(
    r'(?:^|[^a-z])((?:[a-z][\s\._\-]+){2,}[a-z])(?=$|[^a-z])',
  );

  static String _collapseSpacedLetters(String input) {
    return input.replaceAllMapped(_spacedLetters, (m) {
      final full = m.group(0)!;
      final letters = m.group(1)!.replaceAll(RegExp(r'[\s\._\-]+'), '');
      final prefix = full.substring(0, full.length - m.group(1)!.length);
      return '$prefix$letters';
    });
  }

  static Set<String> extractVariants(String input) {
    final lower = normalizePersianChars(input)
        .toLowerCase()
        .replaceAll(_officialEditPhrase, ' ');
    final collapsed = _collapseSpacedLetters(lower);
    final found = <String>{};
    for (final keyword in variantKeywords) {
      final rx = RegExp('\\b${RegExp.escape(keyword)}\\b');
      if (rx.hasMatch(lower) || rx.hasMatch(collapsed)) {
        found.add(keyword);
      }
    }
    return found;
  }

  static double similarity(String a, String b) {
    final ca = cleanTrackTitle(a);
    final cb = cleanTrackTitle(b);
    if (ca.isEmpty || cb.isEmpty) return 0.0;
    if (ca == cb) return 1.0;

    final lev = _levenshteinSimilarity(ca, cb);
    final jac = _tokenJaccard(ca.split(' '), cb.split(' '));
    var score = (lev * 0.55) + (jac * 0.45);

    if (ca.contains(cb) || cb.contains(ca)) {
      score = math.max(score, 0.84);
    }
    return score.clamp(0.0, 1.0);
  }

  static double _tokenJaccard(List<String> a, List<String> b) {
    final setA = a.where((e) => e.isNotEmpty).toSet();
    final setB = b.where((e) => e.isNotEmpty).toSet();
    if (setA.isEmpty || setB.isEmpty) return 0.0;
    final intersection = setA.intersection(setB).length;
    final union = setA.union(setB).length;
    return union == 0 ? 0.0 : intersection / union;
  }

  static double _levenshteinSimilarity(String s, String t) {
    final n = s.length;
    final m = t.length;
    if (n == 0 || m == 0) return 0.0;

    var prev = List<int>.generate(m + 1, (j) => j);
    var curr = List<int>.filled(m + 1, 0);

    for (var i = 1; i <= n; i++) {
      curr[0] = i;
      for (var j = 1; j <= m; j++) {
        final cost = s.codeUnitAt(i - 1) == t.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }

    final dist = prev[m];
    final maxLen = math.max(n, m);
    return (1.0 - (dist / maxLen)).clamp(0.0, 1.0);
  }
}
