import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import '../widgets/artwork_image.dart';
import '../widgets/source_inspector_sheet.dart';
import '../widgets/state_views.dart';
import '../widgets/track_tile.dart';
import 'artist_detail_screen.dart';
import 'playlist_detail_screen.dart';
import 'spotify_web_login_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    super.key,
    required this.onNavigateToSearch,
    required this.onNavigateToSettings,
  });

  final VoidCallback onNavigateToSearch;
  final VoidCallback onNavigateToSettings;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _spDcController = TextEditingController();

  @override
  void dispose() {
    _spDcController.dispose();
    super.dispose();
  }

  String _greeting(BuildContext context) {
    final l10n = context.l10n;
    final hour = DateTime.now().hour;
    if (hour < 12) return l10n.goodMorning;
    if (hour < 18) return l10n.goodAfternoon;
    return l10n.goodEvening;
  }

  bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Future<void> _handleFreeSignIn({bool startWithSignUp = false}) async {
    if (_isDesktop) {
      if (startWithSignUp) {
        await launchUrl(
          Uri.parse('https://www.spotify.com/signup'),
          mode: LaunchMode.externalApplication,
        );
        return;
      }
      await ref.read(authSessionProvider.notifier).signInWithDesktopBrowser();
      return;
    }

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      final result = await Navigator.of(context).push<WebViewSpotifyResult>(
        MaterialPageRoute<WebViewSpotifyResult>(
          builder: (_) =>
              SpotifyWebLoginScreen(startWithSignUp: startWithSignUp),
        ),
      );
      if (result != null && mounted) {
        if (result.spDcCookie != null && result.spDcCookie!.isNotEmpty) {
          await ref
              .read(authSessionProvider.notifier)
              .signInWithManualSession(result.spDcCookie!);
        } else if (result.accessToken != null && result.clientId != null) {
          await ref.read(authSessionProvider.notifier).completeWebViewSignIn(
                accessToken: result.accessToken!,
                clientId: result.clientId!,
                expiresAt: result.expiresAt ??
                    DateTime.now().add(const Duration(minutes: 50)),
              );
        }
      }
      return;
    }

    await launchUrl(
      Uri.parse(
        startWithSignUp
            ? 'https://www.spotify.com/signup'
            : 'https://open.spotify.com',
      ),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authSessionProvider);

    final l10n = context.l10n;
    if (!authState.isInitialized) {
      return Scaffold(
        body: MusifyLoadingState(
          message: l10n.t(
            'Checking Spotify session...',
            'در حال بررسی نشست اسپاتیفای...',
          ),
        ),
      );
    }

    if (!authState.isSignedIn) {
      return _buildSignedOutConnectView(context, authState);
    }

    final homeAsync = ref.watch(homeFeedProvider);
    final user = authState.user!;

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(homeFeedProvider);
            await ref.read(homeFeedProvider.future);
          },
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
                  child: Row(
                    children: [
                      ArtworkImage(
                        url: user.imageUrl,
                        size: 42,
                        circular: true,
                        fallbackLabel: user.displayName,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _greeting(context),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            Text(
                              user.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.t('Refresh home feed', 'به‌روزرسانی صفحه اصلی'),
                        onPressed: () => ref.invalidate(homeFeedProvider),
                        icon: const Icon(Icons.refresh),
                      ),
                      IconButton(
                        tooltip: l10n.navSettings,
                        onPressed: widget.onNavigateToSettings,
                        icon: const Icon(Icons.settings_outlined),
                      ),
                    ],
                  ),
                ),
              ),
              ...homeAsync.when(
                loading: () => [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: MusifyLoadingState(
                      message: l10n.t(
                        'Loading your Spotify Home, Daily Mixes, and recent history...',
                        'در حال بارگذاری صفحه اصلی، میکس‌های روزانه و تاریخچه شما...',
                      ),
                    ),
                  ),
                ],
                error: (err, _) => [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: MusifyErrorState(
                      title: l10n.t(
                        'Could not load Spotify Home',
                        'خطا در بارگذاری صفحه اصلی اسپاتیفای',
                      ),
                      errorMessage: err.toString(),
                      retryLabel: l10n.retry,
                      onRetry: () => ref.invalidate(homeFeedProvider),
                    ),
                  ),
                ],
                data: (feed) {
                  if (feed == null || feed.sections.isEmpty) {
                    return [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: MusifyEmptyState(
                          icon: Icons.library_music_outlined,
                          title: l10n.t(
                            'Your Spotify feed has no items yet',
                            'هنوز موردی در صفحه اصلی شما نیست',
                          ),
                          description: l10n.t(
                            'Play or save a few tracks on Spotify, or search directly across Spotify, YouTube Music, Radio Javan, and SoundCloud.',
                            'چند آهنگ پخش یا ذخیره کنید یا مستقیماً در اسپاتیفای، یوتیوب موزیک، رادیو جوان و ساندکلود جستجو کنید.',
                          ),
                          actionLabel: l10n.t('Search music', 'جستجوی موزیک'),
                          onAction: widget.onNavigateToSearch,
                        ),
                      ),
                    ];
                  }

                  return [
                    for (final section in feed.sections)
                      SliverToBoxAdapter(
                        child: _HomeSectionBlock(
                          section: section,
                          onSearchTap: widget.onNavigateToSearch,
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 112)),
                  ];
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSignedOutConnectView(
    BuildContext context,
    AuthSessionState authState,
  ) {
    final l10n = context.l10n;
    final locale = ref.watch(appLocaleProvider);
    final isFa = locale.languageCode == 'fa';
    final scheme = Theme.of(context).colorScheme;
    final guestFeedAsync = ref.watch(homeFeedProvider);

    Widget stepRow(String number, String text) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Text(
                number,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface,
                      height: 1.45,
                    ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded, color: scheme.primary),
            const SizedBox(width: 8),
            const Text('Musify'),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              ref
                  .read(appLocaleProvider.notifier)
                  .setLocale(Locale(isFa ? 'en' : 'fa'));
            },
            icon: const Icon(Icons.translate_rounded, size: 18),
            label: Text(isFa ? 'EN' : 'فارسی'),
          ),
          IconButton(
            tooltip: l10n.navSettings,
            onPressed: widget.onNavigateToSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Material(
                      color: scheme.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusCard),
                        side: BorderSide(
                          color: context.musifyPalette.borderSubtle,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                          Text(
                            l10n.t(
                              'Connect your Spotify account',
                              'اتصال حساب اسپاتیفای برای شروع',
                            ),
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            l10n.t(
                              'To unlock playlists, Liked Songs, and personalized mixes, create a free Spotify account or sign in right inside Musify (no Premium needed).',
                              'برای دسترسی کامل به فهرست‌های پخش، آهنگ‌های پسندیده‌شده و میکس‌های روزانه، کافی است یک حساب رایگان اسپاتیفای بسازید یا وارد شوید (نیازی به اشتراک پرمیوم نیست).',
                            ),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          stepRow(
                            isFa ? '۱' : '1',
                            l10n.t(
                              'New to Spotify? Tap "Create free Spotify account" to register in seconds.',
                              'اگر اکانت اسپاتیفای ندارید، دکمه «ساخت اکانت رایگان اسپاتیفای» را بزنید و در چند ثانیه بسازید.',
                            ),
                          ),
                          stepRow(
                            isFa ? '۲' : '2',
                            l10n.t(
                              'Already have one? Tap "Sign in with Spotify" and log in with email or Google.',
                              'اگر اکانت دارید، «ورود با اسپاتیفای» را بزنید و با ایمیل یا گوگل وارد شوید.',
                            ),
                          ),
                          stepRow(
                            isFa ? '۳' : '3',
                            l10n.t(
                              'Once signed in, Musify connects automatically and syncs your library.',
                              'بلافاصله پس از ورود، برنامه به‌طور خودکار متصل شده و کتابخانه شما همگام می‌شود.',
                            ),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              FilledButton.icon(
                                onPressed:
                                    authState.isBusy ? null : _handleFreeSignIn,
                                icon: authState.isBusy
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.login_rounded),
                                label: Text(
                                  authState.isBusy
                                      ? l10n.t(
                                          'Waiting for Spotify login...',
                                          'در انتظار ورود به اسپاتیفای...',
                                        )
                                      : l10n.signInWithSpotify,
                                ),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: authState.isBusy
                                    ? null
                                    : () => _handleFreeSignIn(
                                          startWithSignUp: true,
                                        ),
                                icon: const Icon(Icons.person_add_alt_1_rounded),
                                label: Text(
                                  l10n.t(
                                    'Create free Spotify account',
                                    'ساخت اکانت رایگان اسپاتیفای',
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: widget.onNavigateToSearch,
                                icon: const Icon(Icons.search),
                                label: Text(
                                  l10n.t(
                                    'Search & stream now',
                                    'جستجو و پخش بدون حساب',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (authState.error != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              authState.error!,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.error),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Theme(
                            data: Theme.of(context)
                                .copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: Text(
                                l10n.t(
                                  'Or paste sp_dc cookie manually',
                                  'یا کوکی sp_dc را دستی وارد کنید',
                                ),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              children: [
                                Text(
                                  l10n.t(
                                    '1. Open open.spotify.com in your browser and log in.\n'
                                    '2. Open DevTools (F12) -> Application -> Cookies -> https://open.spotify.com -> copy the "sp_dc" value.\n'
                                    '3. Paste it below.',
                                    '۱. سایت open.spotify.com را در مرورگر باز کرده و وارد شوید.\n'
                                    '۲. از بخش DevTools -> Application -> Cookies مقدار کوکی «sp_dc» را کپی کنید.\n'
                                    '۳. آن را در کادر زیر وارد کنید.',
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _spDcController,
                                  obscureText: true,
                                  decoration: InputDecoration(
                                    labelText: l10n.t(
                                      'sp_dc cookie or session JSON',
                                      'کوکی sp_dc یا JSON نشست',
                                    ),
                                    hintText: 'AQ...',
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: OutlinedButton(
                                    onPressed: authState.isBusy
                                        ? null
                                        : () {
                                            ref
                                                .read(authSessionProvider
                                                    .notifier)
                                                .signInWithManualSession(
                                                  _spDcController.text,
                                                );
                                          },
                                    child: Text(
                                      l10n.t('Connect with sp_dc', 'اتصال با sp_dc'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ...guestFeedAsync.when(
              loading: () => const [SliverToBoxAdapter(child: SizedBox.shrink())],
              error: (_, _) => const [SliverToBoxAdapter(child: SizedBox.shrink())],
              data: (feed) {
                if (feed == null || feed.sections.isEmpty) {
                  return const [SliverToBoxAdapter(child: SizedBox(height: 96))];
                }
                return [
                  for (final section in feed.sections)
                    SliverToBoxAdapter(
                      child: _HomeSectionBlock(
                        section: section,
                        onSearchTap: widget.onNavigateToSearch,
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 112)),
                ];
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeSectionBlock extends ConsumerWidget {
  const _HomeSectionBlock({
    required this.section,
    required this.onSearchTap,
  });

  final HomeSection section;
  final VoidCallback onSearchTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    switch (section.layout) {
      case HomeSectionLayout.spotlight:
        return _buildSpotlight(context, ref);
      case HomeSectionLayout.quickGrid:
        return _buildQuickGrid(context);
      case HomeSectionLayout.horizontalPlaylists:
        return _buildHorizontalPlaylists(context);
      case HomeSectionLayout.trackList:
        return _buildTrackList(context, ref);
      case HomeSectionLayout.artistStrip:
        return _buildArtistStrip(context);
      case HomeSectionLayout.albumShelf:
        return _buildAlbumShelf(context);
    }
  }

  Widget _sectionHeader(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.localizeHomeTitle(section.title),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (section.subtitle != null && section.subtitle!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              l10n.localizeHomeSubtitle(section.subtitle!),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSpotlight(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final playlist = section.playlists.firstOrNull;
    final track = section.tracks.firstOrNull;
    if (playlist == null && track == null) return const SizedBox.shrink();

    final title = playlist?.name ?? track!.title;
    final subtitle = playlist != null
        ? (playlist.description.isEmpty
            ? l10n.byOwner(playlist.ownerName)
            : playlist.description)
        : track!.artistDisplay;
    final artwork = playlist?.imageUrl ?? track?.artworkUrl;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusCard),
          side: BorderSide(color: context.musifyPalette.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (playlist != null) {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlaylistDetailScreen(playlist: playlist),
                ),
              );
            } else if (track != null) {
              ref.read(playerProvider.notifier).playSingleTrack(track);
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                ArtworkImage(
                  url: artwork,
                  size: 92,
                  borderRadius: AppTheme.radiusThumb,
                  fallbackLabel: title,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.localizeHomeTitle(section.title),
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: () async {
                    if (playlist != null) {
                      final tracks = playlist.tracks.isNotEmpty
                          ? playlist.tracks
                          : await ref
                              .read(spotifyApiServiceProvider)
                              .getPlaylistTracks(playlist.id);
                      if (tracks.isNotEmpty) {
                        await ref
                            .read(playerProvider.notifier)
                            .playTracks(tracks);
                      }
                    } else if (track != null) {
                      await ref
                          .read(playerProvider.notifier)
                          .playSingleTrack(track);
                    }
                  },
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(14),
                  ),
                  child: const Icon(Icons.play_arrow_rounded),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickGrid(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cols = constraints.maxWidth >= 900 ? 3 : 2;
          const spacing = 10.0;
          final itemWidth =
              (constraints.maxWidth - (spacing * (cols - 1))) / cols;

          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: section.playlists.map((pl) {
              return SizedBox(
                width: itemWidth,
                height: 58,
                child: Material(
                  color: scheme.surfaceContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusThumb),
                    side: BorderSide(color: context.musifyPalette.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PlaylistDetailScreen(playlist: pl),
                        ),
                      );
                    },
                    child: Row(
                      children: [
                        ArtworkImage(
                          url: pl.imageUrl,
                          size: 58,
                          borderRadius: 0,
                          fallbackLabel: pl.name,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text(
                              pl.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontSize: 13),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          );
        },
      ),
    );
  }

  Widget _buildHorizontalPlaylists(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(context),
        SizedBox(
          height: 224,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: section.playlists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final pl = section.playlists[index];
              return SizedBox(
                width: 152,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PlaylistDetailScreen(playlist: pl),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ArtworkImage(
                          url: pl.imageUrl,
                          size: 144,
                          borderRadius: AppTheme.radiusCard,
                          fallbackLabel: pl.name,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          pl.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontSize: 14),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          pl.description.isNotEmpty
                              ? pl.description
                              : pl.ownerName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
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
  }

  Widget _buildTrackList(BuildContext context, WidgetRef ref) {
    final activePlayback = ref.watch(
      playerProvider.select(
        (s) => (s.currentTrack?.id, s.resolvedStream?.activeCandidate.source),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(context),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            children: List.generate(section.tracks.length, (index) {
              final track = section.tracks[index];
              final isActive = activePlayback.$1 == track.id;
              return TrackTile(
                track: track,
                isActive: isActive,
                activeSource: isActive ? activePlayback.$2 : null,
                onTap: () => ref
                    .read(playerProvider.notifier)
                    .playTracks(section.tracks, startIndex: index),
                onAddToQueue: () {
                  ref.read(playerProvider.notifier).addToQueue(track);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.addedToQueue(track.title))),
                  );
                },
                onInspectSources: isActive
                    ? () => showSourceInspectorSheet(context)
                    : null,
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _buildArtistStrip(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(context),
        SizedBox(
          height: 152,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: section.artists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final artist = section.artists[index];
              return SizedBox(
                width: 108,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ArtistDetailScreen(artist: artist),
                      ),
                    );
                  },
                  child: Column(
                    children: [
                      ArtworkImage(
                        url: artist.imageUrl,
                        size: 98,
                        circular: true,
                        fallbackLabel: artist.name,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        artist.name,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAlbumShelf(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(context),
        SizedBox(
          height: 218,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: section.albums.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final album = section.albums[index];
              return SizedBox(
                width: 152,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PlaylistDetailScreen(album: album),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ArtworkImage(
                          url: album.imageUrl,
                          size: 144,
                          borderRadius: AppTheme.radiusThumb,
                          fallbackLabel: album.name,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          album.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontSize: 14),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          album.artistName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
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
  }
}
