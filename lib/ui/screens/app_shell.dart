import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import '../../services/network/ip_region_service.dart';
import '../../services/share/musify_link_service.dart';
import '../../services/stream/youtube_music_provider.dart';
import '../../services/update/app_update_service.dart';
import '../widgets/desktop_lyrics_view.dart';
import '../widgets/desktop_spotify_chrome.dart';
import '../widgets/mini_player_bar.dart';
import '../widgets/update_dialog.dart';
import 'artist_detail_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'now_playing_screen.dart';
import 'playlist_detail_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  int _selectedIndex = 0;
  final Set<int> _visitedTabs = {0};
  StreamSubscription<ParsedMusifyLink>? _linkSub;
  Timer? _updateCheckTimer;
  NetworkRegionStatus _networkStatus = NetworkRegionStatus.onlineForeign;
  bool _bannerDismissed = false;
  bool _ytBotBlocked = false;
  bool _ytBotBannerDismissed = false;
  bool _checkingIp = false;
  String? _lastHandledLinkKey;
  DateTime _lastHandledLinkAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _nowPlayingRouteOpen = false;
  bool _desktopLyricsOpen = false;
  final GlobalKey<NavigatorState> _desktopCenterNavKey =
      GlobalKey<NavigatorState>();
  final ValueNotifier<int> _desktopTabNotifier = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ytBotBlocked = YouTubeMusicProvider.botCheckBlocked.value;
    YouTubeMusicProvider.botCheckBlocked.addListener(_onYouTubeBotBlockChanged);
    _initDeepLinks();
    unawaited(_checkIpRegion());
    _updateCheckTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_checkForAppUpdate());
    });
  }

  Future<void> _checkForAppUpdate() async {
    if (!mounted || IpRegionService.instance.isOffline) return;
    final info = await AppUpdateService.instance.checkForUpdate();
    if (info != null && mounted) {
      await showUpdateAvailableDialog(context, info);
    }
  }

  @override
  void dispose() {
    YouTubeMusicProvider.botCheckBlocked.removeListener(
      _onYouTubeBotBlockChanged,
    );
    _updateCheckTimer?.cancel();
    _desktopTabNotifier.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _linkSub?.cancel();
    super.dispose();
  }

  void _onYouTubeBotBlockChanged() {
    if (!mounted) return;
    final blocked = YouTubeMusicProvider.botCheckBlocked.value;
    if (blocked == _ytBotBlocked) return;
    setState(() {
      _ytBotBlocked = blocked;
      if (blocked) {
        _ytBotBannerDismissed = false;
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkIpRegion(resetDismissIfChanged: false));
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      unawaited(ref.read(playerProvider.notifier).persistPlaybackSession());
    }
  }

  Future<void> _checkIpRegion({bool resetDismissIfChanged = false}) async {
    if (_checkingIp) return;
    if (mounted) setState(() => _checkingIp = true);
    final prevStatus = _networkStatus;
    final nextStatus = await IpRegionService.instance.checkStatus();
    if (!mounted) return;
    setState(() {
      _checkingIp = false;
      _networkStatus = nextStatus;
      if (nextStatus != prevStatus ||
          nextStatus == NetworkRegionStatus.onlineForeign ||
          resetDismissIfChanged) {
        _bannerDismissed = false;
      }
    });
    if (prevStatus == NetworkRegionStatus.offline &&
        nextStatus != NetworkRegionStatus.offline) {
      ref.invalidate(libraryDataProvider);
      ref.invalidate(homeFeedProvider);
    }
  }

  Future<void> _initDeepLinks() async {
    _linkSub = MusifyLinkService.instance.incomingLinks.listen(_handleIncomingLink);
    final initial = await MusifyLinkService.instance.initializeAndGetInitialLink();
    if (initial != null && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleIncomingLink(initial);
      });
    }
  }

  Future<void> _openNowPlayingOnce() async {
    if (!mounted || _nowPlayingRouteOpen) return;
    _nowPlayingRouteOpen = true;
    try {
      await Navigator.of(context).push(NowPlayingScreen.route());
    } finally {
      _nowPlayingRouteOpen = false;
    }
  }

  Future<void> _enqueueRelatedRadioTracks(MusifyTrack seed) async {
    final query = seed.primaryArtist.trim().isNotEmpty
        ? seed.primaryArtist.trim()
        : seed.title.trim();
    if (query.isEmpty) return;

    final related = <MusifyTrack>[];
    try {
      final auth = ref.read(authSessionProvider);
      if (auth.isSignedIn) {
        final sp = await ref
            .read(spotifyApiServiceProvider)
            .search(query, currentUserId: auth.user?.id);
        related.addAll(sp.tracks);
      }
    } catch (_) {}

    if (related.length < 5) {
      try {
        final candidates = await ref
            .read(streamResolverServiceProvider)
            .searchMultiSource(query);
        related.addAll(candidates.map(MusifyTrack.fromCandidate));
      } catch (_) {}
    }

    if (!mounted || related.isEmpty) return;
    ref
        .read(playerProvider.notifier)
        .appendRelatedTracksIfActive(seed.id, related);
  }

  Future<void> _handleIncomingLink(ParsedMusifyLink link) async {
    if (!mounted) return;
    final linkKey = '${link.type.name}:${link.id}';
    final now = DateTime.now();
    if (_lastHandledLinkKey == linkKey &&
        now.difference(_lastHandledLinkAt) < const Duration(seconds: 3)) {
      return;
    }
    _lastHandledLinkKey = linkKey;
    _lastHandledLinkAt = now;

    final l10n = context.l10n;
    switch (link.type) {
      case MusifyLinkType.track:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              l10n.t('Opening shared track...', 'در حال باز کردن آهنگ اشتراک‌گذاری‌شده...'),
            ),
          ),
        );
        final track = await ref
            .read(spotifyApiServiceProvider)
            .getTrackById(link.id);
        if (!mounted) return;
        if (track != null) {
          unawaited(ref.read(playerProvider.notifier).playSingleTrack(track));
          unawaited(_enqueueRelatedRadioTracks(track));
          await _openNowPlayingOnce();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                l10n.t('Could not load shared track.', 'بارگذاری آهنگ اشتراک‌گذاری‌شده ممکن نشد.'),
              ),
            ),
          );
        }
        break;
      case MusifyLinkType.directTrack:
        final track = MusifyTrack(
          id: link.id,
          title: link.title ?? 'Shared Track',
          artists: [if (link.artist != null && link.artist!.isNotEmpty) link.artist!],
          duration: Duration.zero,
        );
        unawaited(ref.read(playerProvider.notifier).playSingleTrack(track));
        unawaited(_enqueueRelatedRadioTracks(track));
        await _openNowPlayingOnce();
        break;
      case MusifyLinkType.playlist:
        final playlistPage = PlaylistDetailScreen(
          playlist: MusifyPlaylist(
            id: link.id,
            name: l10n.t('Shared Playlist', 'فهرست پخش اشتراک‌گذاری‌شده'),
            description: '',
            ownerName: 'Spotify',
            ownerId: 'spotify',
            isOwnedByCurrentUser: false,
            uri: 'spotify:playlist:${link.id}',
          ),
        );
        if (MediaQuery.sizeOf(context).width >= 960) {
          _openDesktopCenterPage(playlistPage);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => playlistPage),
          );
        }
        break;
      case MusifyLinkType.album:
        final albumPage = PlaylistDetailScreen(
          album: MusifyAlbum(
            id: link.id,
            name: l10n.t('Shared Album', 'آلبوم اشتراک‌گذاری‌شده'),
            artistName: 'Spotify',
          ),
        );
        if (MediaQuery.sizeOf(context).width >= 960) {
          _openDesktopCenterPage(albumPage);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => albumPage),
          );
        }
        break;
      case MusifyLinkType.artist:
        final artistPage = ArtistDetailScreen(
          artist: MusifyArtist(
            id: link.id,
            name: l10n.t('Artist', 'هنرمند'),
          ),
        );
        if (MediaQuery.sizeOf(context).width >= 960) {
          _openDesktopCenterPage(artistPage);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => artistPage),
          );
        }
        break;
    }
  }

  void _goTo(int index) {
    setState(() {
      _selectedIndex = index;
      _visitedTabs.add(index);
    });
    _desktopTabNotifier.value = index;
    _desktopCenterNavKey.currentState?.popUntil((r) => r.isFirst);
  }

  void _openDesktopCenterPage(Widget page) {
    if (_desktopLyricsOpen) {
      setState(() => _desktopLyricsOpen = false);
    }
    final nav = _desktopCenterNavKey.currentState;
    if (nav != null) {
      nav.popUntil((r) => r.isFirst);
      nav.push(MaterialPageRoute<void>(builder: (_) => page));
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasActiveTrack =
        ref.watch(playerProvider.select((s) => s.hasActiveTrack));

    final pages = [
      HomeScreen(
        onNavigateToSearch: () => _goTo(1),
        onNavigateToSettings: () => _goTo(3),
      ),
      if (_visitedTabs.contains(1)) const SearchScreen() else const SizedBox.shrink(),
      if (_visitedTabs.contains(2))
        LibraryScreen(onConnectSpotify: () => _goTo(0))
      else
        const SizedBox.shrink(),
      if (_visitedTabs.contains(3))
        const SettingsScreen()
      else
        const SizedBox.shrink(),
    ];

    final l10n = context.l10n;
    final destinations = [
      (Icons.home_outlined, Icons.home_rounded, l10n.navHome),
      (Icons.search_outlined, Icons.search_rounded, l10n.navSearch),
      (Icons.library_music_outlined, Icons.library_music_rounded, l10n.navLibrary),
      (Icons.settings_outlined, Icons.settings_rounded, l10n.navSettings),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isTabletOrDesktop = width >= 640;
        final isFullDesktop = width >= 960;
        final isExtendedDesktop = width >= 1024;

        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        final tabDuration =
            reduceMotion ? Duration.zero : const Duration(milliseconds: 200);
        final content = Stack(
          fit: StackFit.expand,
          children: List.generate(pages.length, (i) {
            final isSelected = i == _selectedIndex;
            return ExcludeSemantics(
              excluding: !isSelected,
              child: IgnorePointer(
                ignoring: !isSelected,
                child: AnimatedSlide(
                  duration: tabDuration,
                  curve: Curves.easeOutCubic,
                  offset: isSelected ? Offset.zero : const Offset(0, 0.014),
                  child: AnimatedOpacity(
                    duration: tabDuration,
                    curve: Curves.easeOutCubic,
                    opacity: isSelected ? 1.0 : 0.0,
                    child: TickerMode(
                      enabled: isSelected,
                      child: pages[i],
                    ),
                  ),
                ),
              ),
            );
          }),
        );

        final miniPlayerAnimDuration =
            reduceMotion ? Duration.zero : const Duration(milliseconds: 240);
        Widget animatedMiniPlayer({required bool isWideLayout}) {
          return AnimatedSwitcher(
            duration: miniPlayerAnimDuration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) => SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(anim),
              child: FadeTransition(opacity: anim, child: child),
            ),
            child: hasActiveTrack
                ? (isWideLayout
                    ? SafeArea(
                        key: const ValueKey('mini_wide'),
                        top: false,
                        child: MiniPlayerBar(
                          isWideLayout: true,
                          isLyricsOpen: _desktopLyricsOpen,
                          onToggleLyrics: isFullDesktop
                              ? () => setState(
                                    () =>
                                        _desktopLyricsOpen = !_desktopLyricsOpen,
                                  )
                              : null,
                        ),
                      )
                    : const MiniPlayerBar(
                        key: ValueKey('mini_compact'),
                        isWideLayout: false,
                      ))
                : const SizedBox.shrink(key: ValueKey('mini_none')),
          );
        }

        Widget body;
        if (isFullDesktop) {
          // Pure Spotify Desktop 4-zone layout (NO NavigationRail):
          // Top search bar | Left Your Library | Center nested Navigator | Right Now Playing | Smooth Lyrics overlay | Bottom player bar.
          final showRightPanel = hasActiveTrack && width >= 1180;
          final lyricsAnimDuration =
              reduceMotion ? Duration.zero : const Duration(milliseconds: 300);
          final lyricsReverseDuration =
              reduceMotion ? Duration.zero : const Duration(milliseconds: 260);

          final nestedCenterContent = Navigator(
            key: _desktopCenterNavKey,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => ValueListenableBuilder<int>(
                valueListenable: _desktopTabNotifier,
                builder: (context, activeTab, _) {
                  final desktopPages = [
                    HomeScreen(
                      onNavigateToSearch: () => _goTo(1),
                      onNavigateToSettings: () => _goTo(3),
                    ),
                    if (_visitedTabs.contains(1))
                      const SearchScreen()
                    else
                      const SizedBox.shrink(),
                    if (_visitedTabs.contains(2))
                      LibraryScreen(onConnectSpotify: () => _goTo(0))
                    else
                      const SizedBox.shrink(),
                    if (_visitedTabs.contains(3))
                      const SettingsScreen()
                    else
                      const SizedBox.shrink(),
                  ];
                  return Stack(
                    fit: StackFit.expand,
                    children: List.generate(desktopPages.length, (i) {
                      final isSelected = i == activeTab;
                      return ExcludeSemantics(
                        excluding: !isSelected,
                        child: IgnorePointer(
                          ignoring: !isSelected,
                          child: AnimatedOpacity(
                            duration: tabDuration,
                            curve: Curves.easeOutCubic,
                            opacity: isSelected ? 1.0 : 0.0,
                            child: TickerMode(
                              enabled: isSelected,
                              child: desktopPages[i],
                            ),
                          ),
                        ),
                      );
                    }),
                  );
                },
              ),
            ),
          );

          body = ColoredBox(
            color: desktopOuterBg(context),
            child: Column(
              children: [
                DesktopTopBar(
                  selectedTab: _selectedIndex,
                  onGoHome: () => _goTo(0),
                  onGoSearch: () => _goTo(1),
                  onGoSettings: () => _goTo(3),
                  onCloseLyrics: () {
                    if (_desktopLyricsOpen) {
                      setState(() => _desktopLyricsOpen = false);
                    }
                  },
                ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Row(
                        children: [
                          DesktopLibrarySidebar(
                            onOpenFullLibrary: () {
                              setState(() => _desktopLyricsOpen = false);
                              _goTo(2);
                            },
                            onConnectSpotify: () {
                              setState(() => _desktopLyricsOpen = false);
                              _goTo(0);
                            },
                            onOpenCenterPage: _openDesktopCenterPage,
                          ),
                          Expanded(
                            child: Container(
                              margin: EdgeInsets.fromLTRB(
                                0,
                                0,
                                showRightPanel ? 0 : 8,
                                8,
                              ),
                              clipBehavior: Clip.antiAlias,
                              decoration: desktopPanelDecoration(context),
                              child: nestedCenterContent,
                            ),
                          ),
                          if (showRightPanel)
                            DesktopNowPlayingPanel(
                              onOpenLyrics: () => setState(
                                () => _desktopLyricsOpen = true,
                              ),
                            ),
                        ],
                      ),
                      AnimatedSwitcher(
                        duration: lyricsAnimDuration,
                        reverseDuration: lyricsReverseDuration,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) {
                          final slide = Tween<Offset>(
                            begin: const Offset(0, 0.05),
                            end: Offset.zero,
                          ).animate(animation);
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: slide,
                              child: child,
                            ),
                          );
                        },
                        child: _desktopLyricsOpen
                            ? Padding(
                                key: const ValueKey('desktop_lyrics_overlay'),
                                padding:
                                    const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: DesktopLyricsView(
                                    onClose: () => setState(
                                      () => _desktopLyricsOpen = false,
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('desktop_lyrics_closed'),
                              ),
                      ),
                    ],
                  ),
                ),
                animatedMiniPlayer(isWideLayout: true),
              ],
            ),
          );
        } else if (isTabletOrDesktop) {
          final scheme = Theme.of(context).colorScheme;
          body = Column(
            children: [
              Expanded(
                child: ColoredBox(
                  color: isExtendedDesktop
                      ? const Color(0xFF0A0C0B)
                      : scheme.surface,
                  child: Row(
                    children: [
                      Container(
                        margin: isExtendedDesktop
                            ? const EdgeInsets.fromLTRB(8, 8, 8, 8)
                            : EdgeInsets.zero,
                        clipBehavior: isExtendedDesktop
                            ? Clip.antiAlias
                            : Clip.none,
                        decoration: isExtendedDesktop
                            ? BoxDecoration(
                                color: scheme.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(12),
                              )
                            : null,
                        child: NavigationRail(
                          backgroundColor: isExtendedDesktop
                              ? scheme.surfaceContainerLow
                              : null,
                          extended: isExtendedDesktop,
                          minExtendedWidth: 210,
                          selectedIndex: _selectedIndex,
                          onDestinationSelected: _goTo,
                          labelType: isExtendedDesktop
                              ? NavigationRailLabelType.none
                              : NavigationRailLabelType.all,
                          leading: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.graphic_eq_rounded,
                                  color: scheme.primary,
                                  size: 28,
                                ),
                                if (isExtendedDesktop) ...[
                                  const SizedBox(width: 10),
                                  Text(
                                    'Musify',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          destinations: destinations
                              .map(
                                (d) => NavigationRailDestination(
                                  icon: Icon(d.$1),
                                  selectedIcon: Icon(d.$2),
                                  label: Text(d.$3),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                      if (!isExtendedDesktop) const VerticalDivider(width: 1),
                      Expanded(
                        child: Container(
                          margin: isExtendedDesktop
                              ? const EdgeInsets.fromLTRB(0, 8, 8, 8)
                              : EdgeInsets.zero,
                          clipBehavior: isExtendedDesktop
                              ? Clip.antiAlias
                              : Clip.none,
                          decoration: isExtendedDesktop
                              ? BoxDecoration(
                                  color: scheme.surface,
                                  borderRadius: BorderRadius.circular(12),
                                )
                              : null,
                          child: content,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              animatedMiniPlayer(isWideLayout: true),
            ],
          );
        } else {
          body = Stack(
            children: [
              content,
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: animatedMiniPlayer(isWideLayout: false),
              ),
            ],
          );
        }

        final showStatusBanner =
            _networkStatus != NetworkRegionStatus.onlineForeign &&
                !_bannerDismissed;
        final showYtBotBanner =
            !showStatusBanner && _ytBotBlocked && !_ytBotBannerDismissed;
        final vpnBanner = AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: showStatusBanner
              ? _NetworkStatusBanner(
                  status: _networkStatus,
                  checking: _checkingIp,
                  isPersianLocale: l10n.isPersian,
                  onRefresh: () => _checkIpRegion(resetDismissIfChanged: true),
                  onDismiss: () => setState(() => _bannerDismissed = true),
                )
              : showYtBotBanner
                  ? _YouTubeBlockedBanner(
                      message: l10n.youtubeBotBlockedBanner,
                      settingsLabel: l10n.navSettings,
                      dismissTooltip: l10n.dismiss,
                      onOpenSettings: () {
                        setState(() => _ytBotBannerDismissed = true);
                        _goTo(3);
                      },
                      onDismiss: () =>
                          setState(() => _ytBotBannerDismissed = true),
                    )
                  : const SizedBox.shrink(),
        );

        return Focus(
          autofocus: false,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.space) {
              final focusCtx = FocusManager.instance.primaryFocus?.context;
              final isTyping = focusCtx?.widget is EditableText ||
                  (focusCtx
                          ?.findAncestorWidgetOfExactType<EditableText>() !=
                      null);
              if (isTyping) {
                return KeyEventResult.ignored;
              }
              if (hasActiveTrack) {
                ref.read(playerProvider.notifier).togglePlayPause();
                return KeyEventResult.handled;
              }
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            body: Column(
              children: [
                vpnBanner,
                Expanded(child: body),
              ],
            ),
            bottomNavigationBar: isTabletOrDesktop
                ? null
                : NavigationBar(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: _goTo,
                    destinations: destinations
                        .map(
                          (d) => NavigationDestination(
                            icon: Icon(d.$1),
                            selectedIcon: Icon(d.$2),
                            label: d.$3,
                          ),
                        )
                        .toList(),
                  ),
          ),
        );
      },
    );
  }
}

class _NetworkStatusBanner extends StatelessWidget {
  const _NetworkStatusBanner({
    required this.status,
    required this.checking,
    required this.isPersianLocale,
    required this.onRefresh,
    required this.onDismiss,
  });

  final NetworkRegionStatus status;
  final bool checking;
  final bool isPersianLocale;
  final VoidCallback onRefresh;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isOffline = status == NetworkRegionStatus.offline;
    final persianMsg = isOffline
        ? 'شما آفلاین هستید — اتصال اینترنت خود را بررسی کنید'
        : 'لطفاً وی‌پی‌ان (VPN) خود را روشن کنید';
    final englishMsg = isOffline
        ? 'You are offline — Check your internet connection'
        : 'Please turn on your VPN';
    final bgColor =
        isOffline ? scheme.surfaceContainerHighest : scheme.errorContainer;
    final fgColor = isOffline ? scheme.onSurface : scheme.onErrorContainer;

    return Material(
      color: bgColor,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                isOffline ? Icons.wifi_off_rounded : Icons.vpn_lock_rounded,
                size: 20,
                color: fgColor,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isPersianLocale ? persianMsg : englishMsg,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              IconButton(
                tooltip: isPersianLocale ? 'بررسی مجدد' : 'Check again',
                visualDensity: VisualDensity.compact,
                onPressed: checking ? null : onRefresh,
                icon: checking
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: fgColor,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: fgColor,
                      ),
              ),
              IconButton(
                tooltip: isPersianLocale ? 'بستن' : 'Dismiss',
                visualDensity: VisualDensity.compact,
                onPressed: onDismiss,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: fgColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _YouTubeBlockedBanner extends StatelessWidget {
  const _YouTubeBlockedBanner({
    required this.message,
    required this.settingsLabel,
    required this.dismissTooltip,
    required this.onOpenSettings,
    required this.onDismiss,
  });

  final String message;
  final String settingsLabel;
  final String dismissTooltip;
  final VoidCallback onOpenSettings;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bgColor = scheme.tertiaryContainer;
    final fgColor = scheme.onTertiaryContainer;

    return Material(
      color: bgColor,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 20,
                color: fgColor,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: fgColor,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onOpenSettings,
                child: Text(
                  settingsLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: dismissTooltip,
                visualDensity: VisualDensity.compact,
                onPressed: onDismiss,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: fgColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
