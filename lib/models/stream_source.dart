enum AudioSourceType {
  spotifyConnect,
  youtubeMusic,
  jioSaavn,
  radioJavan,
  soundCloud,
  dailymotion,
  audius,
  archiveOrg,
  hearThis,
}

extension AudioSourceTypeLabel on AudioSourceType {
  String get shortLabel {
    switch (this) {
      case AudioSourceType.spotifyConnect:
        return 'Spotify Connect';
      case AudioSourceType.youtubeMusic:
        return 'YT Music';
      case AudioSourceType.jioSaavn:
        return 'JioSaavn';
      case AudioSourceType.radioJavan:
        return 'Radio Javan';
      case AudioSourceType.soundCloud:
        return 'SoundCloud';
      case AudioSourceType.dailymotion:
        return 'Dailymotion';
      case AudioSourceType.audius:
        return 'Audius';
      case AudioSourceType.archiveOrg:
        return 'Archive';
      case AudioSourceType.hearThis:
        return 'HearThis';
    }
  }

  String get displayName {
    switch (this) {
      case AudioSourceType.spotifyConnect:
        return 'Spotify Connect';
      case AudioSourceType.youtubeMusic:
        return 'YouTube Music';
      case AudioSourceType.jioSaavn:
        return 'JioSaavn';
      case AudioSourceType.radioJavan:
        return 'Radio Javan';
      case AudioSourceType.soundCloud:
        return 'SoundCloud';
      case AudioSourceType.dailymotion:
        return 'Dailymotion';
      case AudioSourceType.audius:
        return 'Audius';
      case AudioSourceType.archiveOrg:
        return 'Internet Archive';
      case AudioSourceType.hearThis:
        return 'HearThis.at';
    }
  }

  String get storageKey => name;

  static AudioSourceType? fromStorageKey(String? key) {
    if (key == null) return null;
    for (final v in AudioSourceType.values) {
      if (v.name == key) return v;
    }
    return null;
  }
}

class StreamCandidate {
  const StreamCandidate({
    required this.source,
    required this.sourceId,
    required this.title,
    required this.artist,
    required this.duration,
    required this.matchScore,
    this.streamUrl,
    this.artworkUrl,
    this.pageUrl,
    this.isOfficialChannel = false,
    this.matchNotes = '',
    this.headers = const {},
    this.metadata = const {},
  });

  final AudioSourceType source;
  final String sourceId;
  final String title;
  final String artist;
  final Duration duration;
  final double matchScore;
  final String? streamUrl;
  final String? artworkUrl;
  final String? pageUrl;
  final bool isOfficialChannel;
  final String matchNotes;
  final Map<String, String> headers;
  final Map<String, String> metadata;

  int get matchPercent => (matchScore * 100).round().clamp(0, 100);

  StreamCandidate copyWith({
    String? streamUrl,
    Duration? duration,
    double? matchScore,
    String? matchNotes,
    Map<String, String>? headers,
    Map<String, String>? metadata,
  }) {
    return StreamCandidate(
      source: source,
      sourceId: sourceId,
      title: title,
      artist: artist,
      duration: duration ?? this.duration,
      matchScore: matchScore ?? this.matchScore,
      streamUrl: streamUrl ?? this.streamUrl,
      artworkUrl: artworkUrl,
      pageUrl: pageUrl,
      isOfficialChannel: isOfficialChannel,
      matchNotes: matchNotes ?? this.matchNotes,
      headers: headers ?? this.headers,
      metadata: metadata ?? this.metadata,
    );
  }
}

class ResolvedStream {
  const ResolvedStream({
    required this.activeCandidate,
    required this.allCandidates,
    required this.resolvedAt,
  });

  final StreamCandidate activeCandidate;
  final List<StreamCandidate> allCandidates;
  final DateTime resolvedAt;
}
