import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/main.dart';
import 'package:musify/models/music_models.dart';
import 'package:musify/models/stream_source.dart';
import 'package:musify/providers/app_providers.dart';
import 'package:musify/services/audio/audio_player_controller.dart';
import 'package:musify/ui/widgets/desktop_spotify_chrome.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAuthNotifier extends AuthSessionNotifier {
  _TestAuthNotifier(this._initial);
  final AuthSessionState _initial;

  @override
  AuthSessionState build() => _initial;
}

class _TestPlayerNotifier extends AudioPlayerController {
  _TestPlayerNotifier(this._initial);
  final PlayerUiState _initial;

  @override
  PlayerUiState build() => _initial;

  @override
  Future<void> togglePlayPause() async {
    state = state.copyWith(isPlaying: !state.isPlaying);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('App renders signed-out Connect view across tabs without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            () => _TestAuthNotifier(
              const AuthSessionState(isInitialized: true),
            ),
          ),
          homeFeedProvider.overrideWith((ref) async => null),
        ],
        child: const MusifyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connect your Spotify account'), findsOneWidget);
    expect(find.text('Sign in with Spotify'), findsOneWidget);

    // Navigate to Search
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('Search any track or artist'), findsOneWidget);

    // Navigate to Library
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to view your Spotify Library'), findsOneWidget);

    // Navigate to Settings and toggle Light/Dark theme
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
  });

  testWidgets('Signed-in Home renders Daily Mixes and Desktop NavigationRail',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const testUser = SpotifyUserProfile(
      id: 'user_1',
      displayName: 'Mahdi',
      email: 'mahdi@example.com',
      product: 'premium',
    );

    const sampleTrack = MusifyTrack(
      id: 't1',
      title: 'Midnight City',
      artists: ['M83'],
      duration: Duration(minutes: 4, seconds: 3),
    );

    const dailyMix = MusifyPlaylist(
      id: 'dm_1',
      name: 'Daily Mix 1',
      description: 'M83, Daft Punk',
      ownerName: 'Spotify',
      ownerId: 'spotify',
      isOwnedByCurrentUser: false,
      isMadeForYou: true,
      isDailyMix: true,
      trackCount: 25,
      tracks: [sampleTrack],
    );

    final feed = HomeFeed(
      hasPathfinderData: false,
      fetchedAt: DateTime(2026, 12, 7),
      sections: const [
        HomeSection(
          id: 'spotlight',
          title: 'Jump back in',
          layout: HomeSectionLayout.spotlight,
          playlists: [dailyMix],
        ),
        HomeSection(
          id: 'quick_grid',
          title: 'Quick picks',
          layout: HomeSectionLayout.quickGrid,
          playlists: [dailyMix],
        ),
        HomeSection(
          id: 'made_for_you',
          title: 'Made for Mahdi',
          layout: HomeSectionLayout.horizontalPlaylists,
          playlists: [dailyMix],
        ),
        HomeSection(
          id: 'recently_played',
          title: 'Recently played',
          layout: HomeSectionLayout.trackList,
          tracks: [sampleTrack],
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            () => _TestAuthNotifier(
              const AuthSessionState(
                isInitialized: true,
                user: testUser,
              ),
            ),
          ),
          homeFeedProvider.overrideWith((ref) async => feed),
        ],
        child: const MusifyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DesktopTopBar), findsOneWidget);
    expect(find.byType(DesktopLibrarySidebar), findsOneWidget);
    expect(find.text('Mahdi'), findsWidgets);
    expect(find.text('Daily Mix 1'), findsWidgets);
    expect(find.text('Midnight City'), findsOneWidget);
  });

  testWidgets('Tablet breakpoint shows Library playlists, MiniPlayer, and NowPlaying Source Inspector',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(768, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const testUser = SpotifyUserProfile(
      id: 'user_1',
      displayName: 'Mahdi',
    );

    const activeTrack = MusifyTrack(
      id: 'sp_1',
      title: 'Tasvir',
      artists: ['Shadmehr Aghili'],
      duration: Duration(minutes: 3, seconds: 55),
    );

    const candRj = StreamCandidate(
      source: AudioSourceType.radioJavan,
      sourceId: 'rj_1',
      title: 'Tasvir',
      artist: 'Shadmehr Aghili',
      duration: Duration(minutes: 3, seconds: 55),
      matchScore: 0.96,
      streamUrl: 'https://host.rj.example/tasvir.mp3',
      matchNotes: '96% match · ±0s · Official',
    );

    const candYt = StreamCandidate(
      source: AudioSourceType.youtubeMusic,
      sourceId: 'yt_1',
      title: 'Tasvir',
      artist: 'Shadmehr Aghili',
      duration: Duration(minutes: 3, seconds: 56),
      matchScore: 0.92,
      matchNotes: '92% match · ±1s',
    );

    final libData = LibraryData(
      createdPlaylists: const [
        MusifyPlaylist(
          id: 'c1',
          name: 'My Persian Picks',
          description: 'Created by me',
          ownerName: 'Mahdi',
          ownerId: 'user_1',
          isOwnedByCurrentUser: true,
          trackCount: 12,
        ),
      ],
      savedPlaylists: const [
        MusifyPlaylist(
          id: 's1',
          name: 'Daily Mix 2',
          description: 'Saved from Spotify',
          ownerName: 'Spotify',
          ownerId: 'spotify',
          isOwnedByCurrentUser: false,
          isMadeForYou: true,
          isDailyMix: true,
          trackCount: 50,
        ),
      ],
      likedTracks: const [activeTrack],
      savedAlbums: const [],
      followedArtists: const [],
    );

    final playerState = PlayerUiState(
      queue: const [activeTrack],
      currentIndex: 0,
      isPlaying: true,
      position: const Duration(seconds: 42),
      duration: const Duration(minutes: 3, seconds: 55),
      resolvedStream: ResolvedStream(
        activeCandidate: candRj,
        allCandidates: const [candRj, candYt],
        resolvedAt: DateTime(2026, 12, 7),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            () => _TestAuthNotifier(
              const AuthSessionState(
                isInitialized: true,
                user: testUser,
              ),
            ),
          ),
          homeFeedProvider.overrideWith((ref) async => null),
          libraryDataProvider.overrideWith((ref) async => libData),
          playerProvider.overrideWith(() => _TestPlayerNotifier(playerState)),
        ],
        child: const MusifyApp(),
      ),
    );
    await tester.pumpAndSettle();

    // MiniPlayerBar is visible with Radio Javan badge
    expect(find.text('Tasvir'), findsOneWidget);
    expect(find.text('Radio Javan · 96%'), findsOneWidget);

    // Open Library tab and verify created & saved playlists
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.text('My Persian Picks'), findsOneWidget);
    expect(find.text('Daily Mix 2'), findsOneWidget);

    // Open Now Playing by tapping MiniPlayerBar
    await tester.tap(find.text('Tasvir').last);
    await tester.pumpAndSettle();
    expect(find.text('Switch source'), findsOneWidget);

    // Open Source Inspector sheet
    await tester.tap(find.text('Switch source'));
    await tester.pumpAndSettle();
    expect(find.text('Audio source matches'), findsOneWidget);
    expect(find.textContaining('YT Music'), findsOneWidget);
  });
}
