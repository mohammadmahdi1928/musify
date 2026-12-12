import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/music_models.dart';
import '../models/stream_source.dart';
import '../services/audio/audio_player_controller.dart';
import '../services/lyrics/lyrics_service.dart';
import '../services/network/ip_region_service.dart';
import '../services/spotify/spotify_api_service.dart';
import '../services/spotify/spotify_auth_service.dart';
import '../services/spotify/spotify_home_aggregator.dart';
import '../services/spotify/spotify_web_session_service.dart';
import '../services/storage/app_storage_service.dart';
import '../services/storage/playlist_memory_cache.dart';
import '../services/storage/taste_profile_service.dart';
import '../services/stream/stream_resolver_service.dart';

final storageServiceProvider = Provider<AppStorageService>((ref) {
  return AppStorageService.instance;
});

final playlistMemoryCacheProvider = Provider<PlaylistMemoryCache>((ref) {
  final cache = PlaylistMemoryCache();
  ref.onDispose(cache.dispose);
  return cache;
});

final tasteProfileServiceProvider = Provider<TasteProfileService>((ref) {
  return TasteProfileService();
});

final spotifyAuthServiceProvider = Provider<SpotifyAuthService>((ref) {
  return SpotifyAuthService(storage: ref.watch(storageServiceProvider));
});

final spotifyWebSessionServiceProvider =
    Provider<SpotifyWebSessionService>((ref) {
  return SpotifyWebSessionService(storage: ref.watch(storageServiceProvider));
});

final spotifyApiServiceProvider = Provider<SpotifyApiService>((ref) {
  return SpotifyApiService(
    auth: ref.watch(spotifyAuthServiceProvider),
    webSession: ref.watch(spotifyWebSessionServiceProvider),
  );
});

final spotifyHomeAggregatorProvider = Provider<SpotifyHomeAggregator>((ref) {
  return SpotifyHomeAggregator(
    api: ref.watch(spotifyApiServiceProvider),
    auth: ref.watch(spotifyAuthServiceProvider),
    tasteProfile: ref.watch(tasteProfileServiceProvider),
  );
});

final streamResolverServiceProvider = Provider<StreamResolverService>((ref) {
  final resolver = StreamResolverService(
    spotifyApi: ref.watch(spotifyApiServiceProvider),
    storage: ref.watch(storageServiceProvider),
  );
  ref.onDispose(resolver.dispose);
  return resolver;
});

final lyricsServiceProvider = Provider<LyricsService>((ref) {
  return LyricsService(
    spotifyApi: ref.watch(spotifyApiServiceProvider),
  );
});

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    _load();
    return ThemeMode.system;
  }

  Future<void> _load() async {
    final saved = await ref.read(storageServiceProvider).getThemeMode();
    state = saved;
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = mode;
    await ref.read(storageServiceProvider).setThemeMode(mode);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class AppLocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() {
    _load();
    return const Locale('en');
  }

  Future<void> _load() async {
    final code = await ref.read(storageServiceProvider).getAppLocale();
    state = Locale(code);
  }

  Future<void> setLocale(Locale locale) async {
    final normalized = locale.languageCode == 'fa' ? const Locale('fa') : const Locale('en');
    state = normalized;
    await ref.read(storageServiceProvider).setAppLocale(normalized.languageCode);
  }
}

final appLocaleProvider = NotifierProvider<AppLocaleNotifier, Locale>(
  AppLocaleNotifier.new,
);

class AuthSessionState {
  const AuthSessionState({
    this.isInitialized = false,
    this.isBusy = false,
    this.user,
    this.clientId,
    this.hasSpDc = false,
    this.pendingAuth,
    this.error,
  });

  final bool isInitialized;
  final bool isBusy;
  final SpotifyUserProfile? user;
  final String? clientId;
  final bool hasSpDc;
  final SpotifyPendingAuth? pendingAuth;
  final String? error;

  bool get isSignedIn => user != null;

  AuthSessionState copyWith({
    bool? isInitialized,
    bool? isBusy,
    SpotifyUserProfile? user,
    bool clearUser = false,
    String? clientId,
    bool? hasSpDc,
    SpotifyPendingAuth? pendingAuth,
    bool clearPendingAuth = false,
    String? error,
    bool clearError = false,
  }) {
    return AuthSessionState(
      isInitialized: isInitialized ?? this.isInitialized,
      isBusy: isBusy ?? this.isBusy,
      user: clearUser ? null : (user ?? this.user),
      clientId: clientId ?? this.clientId,
      hasSpDc: hasSpDc ?? this.hasSpDc,
      pendingAuth:
          clearPendingAuth ? null : (pendingAuth ?? this.pendingAuth),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class AuthSessionNotifier extends Notifier<AuthSessionState> {
  @override
  AuthSessionState build() {
    Future.microtask(_restoreSession);
    return const AuthSessionState();
  }

  Future<void> _restoreSession() async {
    final storage = ref.read(storageServiceProvider);
    final auth = ref.read(spotifyAuthServiceProvider);
    final webSession = ref.read(spotifyWebSessionServiceProvider);
    final api = ref.read(spotifyApiServiceProvider);

    final clientId = await storage.getClientId();
    final spDc = await storage.getSpDcCookie();
    final oauthToken = await auth.getValidAccessToken();
    final webTokens = await webSession.getTokens(allowAnonymous: false);

    final hasAnyCreds = (oauthToken != null && oauthToken.isNotEmpty) ||
        (webTokens != null && !webTokens.isAnonymous);

    if (hasAnyCreds) {
      try {
        final user = await api.getCurrentUser();
        state = state.copyWith(
          isInitialized: true,
          user: user,
          clientId: clientId,
          hasSpDc: spDc != null && spDc.isNotEmpty,
          clearError: true,
        );
        return;
      } catch (e) {
        state = state.copyWith(
          isInitialized: true,
          clientId: clientId,
          hasSpDc: spDc != null && spDc.isNotEmpty,
          error: 'Stored Spotify session could not be restored: $e',
        );
        return;
      }
    }

    state = state.copyWith(
      isInitialized: true,
      clientId: clientId,
      hasSpDc: spDc != null && spDc.isNotEmpty,
    );
  }

  /// Primary Free Spotify sign-in on Desktop via automated Chromium/Edge popup.
  Future<void> signInWithDesktopBrowser() async {
    final webSession = ref.read(spotifyWebSessionServiceProvider);
    final api = ref.read(spotifyApiServiceProvider);

    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await webSession.signInViaDesktopBrowser();
      final user = await api.getCurrentUser();
      state = state.copyWith(
        isBusy: false,
        user: user,
        hasSpDc: true,
        clearError: true,
      );
      ref.invalidate(homeFeedProvider);
      ref.invalidate(libraryDataProvider);
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
    }
  }

  /// Primary Free Spotify sign-in on Mobile via in-app WebView capture.
  Future<void> completeWebViewSignIn({
    required String accessToken,
    required String clientId,
    required DateTime expiresAt,
  }) async {
    final webSession = ref.read(spotifyWebSessionServiceProvider);
    final api = ref.read(spotifyApiServiceProvider);

    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await webSession.completeWebViewTokenCapture(
        accessToken: accessToken,
        clientId: clientId,
        expiresAt: expiresAt,
      );
      final user = await api.getCurrentUser();
      state = state.copyWith(
        isBusy: false,
        user: user,
        hasSpDc: true,
        clearError: true,
      );
      ref.invalidate(homeFeedProvider);
      ref.invalidate(libraryDataProvider);
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
    }
  }

  /// Cross-platform fallback: paste `sp_dc` cookie or `/api/token` JSON.
  Future<void> signInWithManualSession(String input) async {
    final webSession = ref.read(spotifyWebSessionServiceProvider);
    final api = ref.read(spotifyApiServiceProvider);

    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await webSession.signInWithManualInput(input);
      final user = await api.getCurrentUser();
      state = state.copyWith(
        isBusy: false,
        user: user,
        hasSpDc: true,
        clearError: true,
      );
      ref.invalidate(homeFeedProvider);
      ref.invalidate(libraryDataProvider);
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
    }
  }

  Future<void> connectSpotify(String clientId) async {
    final auth = ref.read(spotifyAuthServiceProvider);
    final api = ref.read(spotifyApiServiceProvider);

    state = state.copyWith(
      isBusy: true,
      clientId: clientId.trim(),
      clearError: true,
    );

    try {
      await auth.authenticateWithPkce(
        clientId: clientId,
        onPendingAuthCreated: (pending) {
          state = state.copyWith(pendingAuth: pending);
        },
      );
      final user = await api.getCurrentUser();
      state = state.copyWith(
        isBusy: false,
        user: user,
        clearPendingAuth: true,
        clearError: true,
      );
      ref.invalidate(homeFeedProvider);
      ref.invalidate(libraryDataProvider);
    } catch (e) {
      state = state.copyWith(
        isBusy: false,
        error: e.toString(),
      );
    }
  }

  Future<void> completeManualCallback(String callbackUrl) async {
    final pending = state.pendingAuth;
    if (pending == null) {
      state = state.copyWith(
        error: 'Start Spotify sign-in first so an OAuth state is active.',
      );
      return;
    }
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final uri = Uri.parse(callbackUrl.trim());
      await ref
          .read(spotifyAuthServiceProvider)
          .completeAuthFromCallbackUri(uri, pending);
      final user = await ref.read(spotifyApiServiceProvider).getCurrentUser();
      state = state.copyWith(
        isBusy: false,
        user: user,
        clearPendingAuth: true,
        clearError: true,
      );
      ref.invalidate(homeFeedProvider);
      ref.invalidate(libraryDataProvider);
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
    }
  }

  Future<void> saveSpDcCookie(String cookie) async {
    if (cookie.trim().isEmpty) {
      await ref.read(storageServiceProvider).saveSpDcCookie(null);
      state = state.copyWith(hasSpDc: false);
      return;
    }
    await signInWithManualSession(cookie);
  }

  Future<void> signOut() async {
    await ref.read(spotifyAuthServiceProvider).signOut();
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await const MethodChannel('ir.mmdmti.musify/cookies')
            .invokeMethod('clearCookies');
      } catch (_) {}
    }
    state = state.copyWith(
      clearUser: true,
      hasSpDc: false,
      clearPendingAuth: true,
      clearError: true,
    );
    ref.invalidate(homeFeedProvider);
    ref.invalidate(libraryDataProvider);
  }
}

final authSessionProvider =
    NotifierProvider<AuthSessionNotifier, AuthSessionState>(
  AuthSessionNotifier.new,
);

final homeFeedProvider = FutureProvider<HomeFeed?>((ref) async {
  final authState = ref.watch(authSessionProvider);
  final aggregator = ref.watch(spotifyHomeAggregatorProvider);
  final user = authState.user;
  if (user == null) {
    return aggregator.buildAnonymousHomeFeed();
  }
  return aggregator.buildHomeFeed(user: user);
});

class LibraryData {
  const LibraryData({
    required this.createdPlaylists,
    required this.savedPlaylists,
    required this.likedTracks,
    required this.savedAlbums,
    required this.followedArtists,
  });

  final List<MusifyPlaylist> createdPlaylists;
  final List<MusifyPlaylist> savedPlaylists;
  final List<MusifyTrack> likedTracks;
  final List<MusifyAlbum> savedAlbums;
  final List<MusifyArtist> followedArtists;
}

final libraryDataProvider = FutureProvider<LibraryData?>((ref) async {
  final authState = ref.watch(authSessionProvider);
  final user = authState.user;
  if (user == null) return null;

  final api = ref.watch(spotifyApiServiceProvider);
  final results = await Future.wait([
    api.getUserPlaylists(currentUserId: user.id).catchError((_) => <MusifyPlaylist>[]),
    api.getSavedTracks(limit: 100).catchError((_) => <MusifyTrack>[]),
    api.getSavedAlbums(limit: 30).catchError((_) => <MusifyAlbum>[]),
    api.getFollowedArtists(limit: 30).catchError((_) => <MusifyArtist>[]),
  ]);

  final allPlaylists = results[0] as List<MusifyPlaylist>;
  final created =
      allPlaylists.where((p) => p.isOwnedByCurrentUser).toList();
  final saved =
      allPlaylists.where((p) => !p.isOwnedByCurrentUser).toList();

  return LibraryData(
    createdPlaylists: created,
    savedPlaylists: saved,
    likedTracks: results[1] as List<MusifyTrack>,
    savedAlbums: results[2] as List<MusifyAlbum>,
    followedArtists: results[3] as List<MusifyArtist>,
  );
});

final playerProvider =
    NotifierProvider<AudioPlayerController, PlayerUiState>(
  AudioPlayerController.new,
);

class SearchResultsState {
  const SearchResultsState({
    this.query = '',
    this.isSearching = false,
    this.filter,
    this.spotifyTracks = const [],
    this.spotifyArtists = const [],
    this.spotifyAlbums = const [],
    this.spotifyPlaylists = const [],
    this.fallbackCandidates = const [],
    this.recentSearches = const [],
    this.error,
  });

  final String query;
  final bool isSearching;
  final AudioSourceType? filter;
  final List<MusifyTrack> spotifyTracks;
  final List<MusifyArtist> spotifyArtists;
  final List<MusifyAlbum> spotifyAlbums;
  final List<MusifyPlaylist> spotifyPlaylists;
  final List<StreamCandidate> fallbackCandidates;
  final List<String> recentSearches;
  final String? error;

  SearchResultsState copyWith({
    String? query,
    bool? isSearching,
    AudioSourceType? filter,
    bool clearFilter = false,
    List<MusifyTrack>? spotifyTracks,
    List<MusifyArtist>? spotifyArtists,
    List<MusifyAlbum>? spotifyAlbums,
    List<MusifyPlaylist>? spotifyPlaylists,
    List<StreamCandidate>? fallbackCandidates,
    List<String>? recentSearches,
    String? error,
    bool clearError = false,
  }) {
    return SearchResultsState(
      query: query ?? this.query,
      isSearching: isSearching ?? this.isSearching,
      filter: clearFilter ? null : (filter ?? this.filter),
      spotifyTracks: spotifyTracks ?? this.spotifyTracks,
      spotifyArtists: spotifyArtists ?? this.spotifyArtists,
      spotifyAlbums: spotifyAlbums ?? this.spotifyAlbums,
      spotifyPlaylists: spotifyPlaylists ?? this.spotifyPlaylists,
      fallbackCandidates: fallbackCandidates ?? this.fallbackCandidates,
      recentSearches: recentSearches ?? this.recentSearches,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class SearchController extends Notifier<SearchResultsState> {
  @override
  SearchResultsState build() {
    Future.microtask(_loadRecent);
    return const SearchResultsState();
  }

  Future<void> _loadRecent() async {
    final recents = await ref.read(storageServiceProvider).getRecentSearches();
    state = state.copyWith(recentSearches: recents);
  }

  void setFilter(AudioSourceType? filter) {
    state = state.copyWith(filter: filter, clearFilter: filter == null);
    if (state.query.trim().isNotEmpty) {
      search(state.query);
    }
  }

  Future<void> clearRecent() async {
    await ref.read(storageServiceProvider).clearRecentSearches();
    state = state.copyWith(recentSearches: const []);
  }

  Future<void> search(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(
        query: '',
        isSearching: false,
        spotifyTracks: const [],
        spotifyArtists: const [],
        spotifyAlbums: const [],
        spotifyPlaylists: const [],
        fallbackCandidates: const [],
        clearError: true,
      );
      return;
    }

    state = state.copyWith(query: trimmed, isSearching: true, clearError: true);
    await ref.read(storageServiceProvider).addRecentSearch(trimmed);
    final recents = await ref.read(storageServiceProvider).getRecentSearches();

    final auth = ref.read(authSessionProvider);
    final api = ref.read(spotifyApiServiceProvider);
    final resolver = ref.read(streamResolverServiceProvider);
    final filter = state.filter;

    try {
      final netStatus = await IpRegionService.instance.checkStatus();
      if (netStatus == NetworkRegionStatus.offline) {
        state = state.copyWith(
          isSearching: false,
          spotifyTracks: const [],
          spotifyArtists: const [],
          spotifyAlbums: const [],
          spotifyPlaylists: const [],
          fallbackCandidates: const [],
          recentSearches: recents,
          error: 'OFFLINE',
        );
        return;
      }

      SpotifySearchResult spResult = const SpotifySearchResult();
      List<StreamCandidate> fallbackHits = const [];

      final shouldSearchSpotify = auth.isSignedIn &&
          (filter == null || filter == AudioSourceType.spotifyConnect);
      final shouldSearchFallback =
          filter == null || filter != AudioSourceType.spotifyConnect;

      await Future.wait([
        if (shouldSearchSpotify)
          api
              .search(trimmed, currentUserId: auth.user?.id)
              .then((r) => spResult = r)
              .catchError((_) => const SpotifySearchResult()),
        if (shouldSearchFallback)
          resolver
              .searchMultiSource(trimmed, filter: filter)
              .then((r) => fallbackHits = r)
              .catchError((_) => <StreamCandidate>[]),
      ]);

      final hasAny = spResult.tracks.isNotEmpty ||
          spResult.artists.isNotEmpty ||
          spResult.albums.isNotEmpty ||
          spResult.playlists.isNotEmpty ||
          fallbackHits.isNotEmpty;
      if (!hasAny) {
        final afterStatus = await IpRegionService.instance.checkStatus();
        if (afterStatus == NetworkRegionStatus.offline) {
          state = state.copyWith(
            isSearching: false,
            spotifyTracks: const [],
            spotifyArtists: const [],
            spotifyAlbums: const [],
            spotifyPlaylists: const [],
            fallbackCandidates: const [],
            recentSearches: recents,
            error: 'OFFLINE',
          );
          return;
        }
      }

      state = state.copyWith(
        isSearching: false,
        spotifyTracks: spResult.tracks,
        spotifyArtists: spResult.artists,
        spotifyAlbums: spResult.albums,
        spotifyPlaylists: spResult.playlists,
        fallbackCandidates: fallbackHits,
        recentSearches: recents,
      );
    } catch (e) {
      state = state.copyWith(
        isSearching: false,
        recentSearches: recents,
        error: e.toString(),
      );
    }
  }
}

final searchControllerProvider =
    NotifierProvider<SearchController, SearchResultsState>(
  SearchController.new,
);
