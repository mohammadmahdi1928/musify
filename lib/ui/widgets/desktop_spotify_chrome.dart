import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/artwork_color_extractor.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import '../../services/share/musify_link_service.dart';
import '../../services/storage/audio_cache_service.dart';
import '../screens/artist_detail_screen.dart';
import '../screens/playlist_detail_screen.dart';
import 'artwork_image.dart';
import 'source_badge.dart';
import 'source_inspector_sheet.dart';

Color desktopOuterBg(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return isDark ? const Color(0xFF000000) : const Color(0xFFE7ECE9);
}

Color desktopPanelBg(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return isDark ? const Color(0xFF121212) : Theme.of(context).colorScheme.surface;
}

BoxDecoration desktopPanelDecoration(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    color: desktopPanelBg(context),
    borderRadius: BorderRadius.circular(10),
    border: isDark
        ? null
        : Border.all(color: context.musifyPalette.borderSubtle),
  );
}

/// Spotify Desktop top header bar (adapts cleanly to both Dark and Light mode):
/// Left: Musify logo | Center: Home circle + Search pill | Right: Settings & Profile avatar.
class DesktopTopBar extends ConsumerStatefulWidget {
  const DesktopTopBar({
    super.key,
    required this.selectedTab,
    required this.onGoHome,
    required this.onGoSearch,
    required this.onGoSettings,
    required this.onCloseLyrics,
  });

  final int selectedTab;
  final VoidCallback onGoHome;
  final VoidCallback onGoSearch;
  final VoidCallback onGoSettings;
  final VoidCallback onCloseLyrics;

  @override
  ConsumerState<DesktopTopBar> createState() => _DesktopTopBarState();
}

class _DesktopTopBarState extends ConsumerState<DesktopTopBar> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _submitSearch(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    widget.onCloseLyrics();
    final parsedLink = MusifyLinkService.parseLink(trimmed);
    if (parsedLink != null) {
      MusifyLinkService.instance.emitLocalLink(parsedLink);
      return;
    }
    widget.onGoSearch();
    ref.read(searchControllerProvider.notifier).search(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final palette = context.musifyPalette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = ref.watch(authSessionProvider);
    final userInitial = (auth.user?.displayName.trim().isNotEmpty ?? false)
        ? auth.user!.displayName.trim().characters.first.toUpperCase()
        : 'M';
    final pillFill = isDark ? const Color(0xFF1F1F1F) : scheme.surface;

    return Container(
      height: 58,
      color: desktopOuterBg(context),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          // Brand Logo
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () {
              widget.onCloseLyrics();
              widget.onGoHome();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF141816)
                          : scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      color: scheme.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Musify',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                  ),
                ],
              ),
            ),
          ),

          // Center Home Circle + Spotify Search Pill
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Tooltip(
                      message: l10n.navHome,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () {
                          widget.onCloseLyrics();
                          widget.onGoHome();
                        },
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: pillFill,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: widget.selectedTab == 0
                                  ? scheme.onSurface.withValues(alpha: 0.20)
                                  : palette.borderSubtle,
                            ),
                          ),
                          child: Icon(
                            widget.selectedTab == 0
                                ? Icons.home_rounded
                                : Icons.home_outlined,
                            color: widget.selectedTab == 0
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: TextField(
                          controller: _searchCtrl,
                          onSubmitted: _submitSearch,
                          onChanged: (_) => setState(() {}),
                          style: TextStyle(
                            fontSize: 14,
                            color: scheme.onSurface,
                          ),
                          decoration: InputDecoration(
                            hintText: l10n.t(
                              'What do you want to play?',
                              'چه آهنگی می‌خواهید پخش کنید؟',
                            ),
                            filled: true,
                            fillColor: pillFill,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 0,
                            ),
                            prefixIcon: const Icon(Icons.search_rounded, size: 20),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() {});
                                    },
                                  )
                                : null,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: isDark
                                  ? BorderSide.none
                                  : BorderSide(color: palette.borderSubtle),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: isDark
                                  ? BorderSide.none
                                  : BorderSide(color: palette.borderSubtle),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(
                                color: scheme.primary.withValues(alpha: 0.6),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Right Settings + User Profile Avatar
          IconButton(
            tooltip: l10n.navSettings,
            onPressed: () {
              widget.onCloseLyrics();
              widget.onGoSettings();
            },
            icon: Icon(
              widget.selectedTab == 3
                  ? Icons.settings_rounded
                  : Icons.settings_outlined,
              color: widget.selectedTab == 3
                  ? scheme.primary
                  : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: auth.user?.displayName ?? l10n.navSettings,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                widget.onCloseLyrics();
                widget.onGoSettings();
              },
              child: CircleAvatar(
                radius: 16,
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                child: Text(
                  userInitial,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _SidebarFilter { all, playlists, artists, downloads }

/// Spotify Desktop persistent left "Your Library" sidebar.
/// Clicking playlists or artists pushes them inside the center panel!
class DesktopLibrarySidebar extends ConsumerStatefulWidget {
  const DesktopLibrarySidebar({
    super.key,
    required this.onOpenFullLibrary,
    required this.onConnectSpotify,
    required this.onOpenCenterPage,
  });

  final VoidCallback onOpenFullLibrary;
  final VoidCallback onConnectSpotify;
  final void Function(Widget page) onOpenCenterPage;

  @override
  ConsumerState<DesktopLibrarySidebar> createState() =>
      _DesktopLibrarySidebarState();
}

class _DesktopLibrarySidebarState extends ConsumerState<DesktopLibrarySidebar> {
  _SidebarFilter _filter = _SidebarFilter.all;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final auth = ref.watch(authSessionProvider);
    final libAsync = auth.isSignedIn
        ? ref.watch(libraryDataProvider)
        : const AsyncValue<LibraryData?>.data(null);

    return Container(
      width: 280,
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      decoration: desktopPanelDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
            child: Row(
              children: [
                Icon(
                  Icons.library_music_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: widget.onOpenFullLibrary,
                    child: Text(
                      l10n.yourLibrary,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.yourLibrary,
                  visualDensity: VisualDensity.compact,
                  color: scheme.onSurfaceVariant,
                  icon: const Icon(Icons.open_in_full_rounded, size: 17),
                  onPressed: widget.onOpenFullLibrary,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _pill(l10n.t('Playlists', 'پلی‌لیست‌ها'), _SidebarFilter.playlists),
                _pill(l10n.filterArtists, _SidebarFilter.artists),
                _pill(l10n.t('Downloads', 'دانلودها'), _SidebarFilter.downloads),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _filter == _SidebarFilter.downloads
                ? _buildDownloadsList(context)
                : !auth.isSignedIn
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              l10n.t(
                                'Sign in to see your Spotify playlists and artists here.',
                                'برای دیدن پلی‌لیست‌ها و هنرمندان اسپاتیفای وارد شوید.',
                              ),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            FilledButton.tonal(
                              onPressed: widget.onConnectSpotify,
                              child: Text(l10n.goToConnect),
                            ),
                          ],
                        ),
                      )
                    : libAsync.when(
                        loading: () => const Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                        error: (_, _) => _buildDownloadsList(context),
                        data: (data) {
                          if (data == null) return const SizedBox.shrink();
                          final playlists = [
                            ...data.createdPlaylists,
                            ...data.savedPlaylists,
                          ];
                          final showPlaylists =
                              _filter == _SidebarFilter.all ||
                                  _filter == _SidebarFilter.playlists;
                          final showArtists = _filter == _SidebarFilter.all ||
                              _filter == _SidebarFilter.artists;

                          return ListView(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                            children: [
                              if (showPlaylists)
                                _sidebarTile(
                                  context,
                                  title: l10n.filterLiked,
                                  subtitle: data.likedTracks.isNotEmpty
                                      ? '${l10n.t("Playlist", "فهرست پخش")} · ${data.likedTracks.length}'
                                      : l10n.t('Playlist', 'فهرست پخش'),
                                  leading: Container(
                                    width: 46,
                                    height: 46,
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          Color(0xFF450AF5),
                                          Color(0xFFC4EFD9),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Icon(
                                      Icons.favorite_rounded,
                                      color: Colors.white,
                                      size: 22,
                                    ),
                                  ),
                                  onTap: () {
                                    if (data.likedTracks.isNotEmpty) {
                                      widget.onOpenCenterPage(
                                        PlaylistDetailScreen(
                                          playlist: MusifyPlaylist(
                                            id: 'liked_songs',
                                            name: l10n.filterLiked,
                                            description: '',
                                            ownerName:
                                                auth.user?.displayName ?? '',
                                            ownerId: auth.user?.id ?? '',
                                            isOwnedByCurrentUser: true,
                                            tracks: data.likedTracks,
                                            trackCount:
                                                data.likedTracks.length,
                                          ),
                                        ),
                                      );
                                    } else {
                                      widget.onOpenFullLibrary();
                                    }
                                  },
                                ),
                              if (showPlaylists)
                                ...playlists.map(
                                  (pl) => _sidebarTile(
                                    context,
                                    title: pl.name,
                                    subtitle:
                                        '${l10n.t("Playlist", "فهرست پخش")} · ${pl.ownerName}',
                                    leading: ArtworkImage(
                                      url: pl.imageUrl,
                                      size: 46,
                                      borderRadius: 6,
                                      fallbackLabel: pl.name,
                                    ),
                                    onTap: () => widget.onOpenCenterPage(
                                      PlaylistDetailScreen(playlist: pl),
                                    ),
                                  ),
                                ),
                              if (showArtists)
                                ...data.followedArtists.map(
                                  (artist) => _sidebarTile(
                                    context,
                                    title: artist.name,
                                    subtitle: l10n.t('Artist', 'هنرمند'),
                                    leading: ArtworkImage(
                                      url: artist.imageUrl,
                                      size: 46,
                                      circular: true,
                                      fallbackLabel: artist.name,
                                    ),
                                    onTap: () => widget.onOpenCenterPage(
                                      ArtistDetailScreen(artist: artist),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _pill(String label, _SidebarFilter target) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _filter == target;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () {
        setState(() {
          _filter = selected ? _SidebarFilter.all : target;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? scheme.onSurface : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? scheme.surface : scheme.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _sidebarTile(
    BuildContext context, {
    required String title,
    required String subtitle,
    required Widget leading,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDownloadsList(BuildContext context) {
    final l10n = context.l10n;
    return ValueListenableBuilder<int>(
      valueListenable: AudioCacheService.instance.revision,
      builder: (context, _, _) {
        return FutureBuilder<List<MusifyTrack>>(
          future: AudioCacheService.instance.getDownloadedTracks(),
          builder: (context, snap) {
            final tracks = snap.data ?? const <MusifyTrack>[];
            if (tracks.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.t('No downloaded songs yet', 'هنوز آهنگی دانلود نکرده‌اید'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
              itemCount: tracks.length,
              itemBuilder: (context, i) {
                final t = tracks[i];
                return _sidebarTile(
                  context,
                  title: t.title,
                  subtitle: t.artistDisplay,
                  leading: ArtworkImage(
                    url: t.artworkUrl,
                    size: 44,
                    borderRadius: 6,
                    fallbackLabel: t.title,
                  ),
                  onTap: () => ref
                      .read(playerProvider.notifier)
                      .playTracks(tracks, startIndex: i),
                );
              },
            );
          },
        );
      },
    );
  }
}

/// Spotify Desktop right-hand "Now Playing" side panel with big cover,
/// dynamic artwork-colored Lyrics Preview card, and Next in Queue.
class DesktopNowPlayingPanel extends ConsumerStatefulWidget {
  const DesktopNowPlayingPanel({
    super.key,
    required this.onOpenLyrics,
  });

  final VoidCallback onOpenLyrics;

  @override
  ConsumerState<DesktopNowPlayingPanel> createState() =>
      _DesktopNowPlayingPanelState();
}

class _DesktopNowPlayingPanelState
    extends ConsumerState<DesktopNowPlayingPanel> {
  String? _loadedArtUrl;
  Color _lyricsCardColor = ArtworkColorExtractor.defaultColor;

  Future<void> _updateCardColor(String? artUrl) async {
    _loadedArtUrl = artUrl;
    final cached = ArtworkColorExtractor.peekCached(artUrl);
    if (cached != null) {
      if (mounted && _lyricsCardColor != cached) {
        setState(() => _lyricsCardColor = cached);
      }
      return;
    }
    final extracted = await ArtworkColorExtractor.extract(artUrl);
    if (mounted && _loadedArtUrl == artUrl && _lyricsCardColor != extracted) {
      setState(() => _lyricsCardColor = extracted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeState = ref.watch(
      playerProvider.select(
        (s) => (
          s.currentTrack,
          s.resolvedStream?.activeCandidate,
          s.queue,
          s.currentIndex,
          s.errorMessage,
        ),
      ),
    );
    final track = activeState.$1;
    if (track == null) return const SizedBox.shrink();

    final activeCand = activeState.$2;
    final queue = activeState.$3;
    final idx = activeState.$4;
    final errorMessage = activeState.$5;
    final nextTrack =
        (idx >= 0 && idx + 1 < queue.length) ? queue[idx + 1] : null;
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final artUrl = track.artworkUrl ?? activeCand?.artworkUrl;
    if (artUrl != _loadedArtUrl) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateCardColor(artUrl);
      });
    }

    return Container(
      width: 285,
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      decoration: desktopPanelDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            track.albumName ?? l10n.t('Now Playing', 'در حال پخش'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 14),
          Center(
            child: ArtworkImage(
              url: artUrl,
              size: 250,
              borderRadius: 10,
              fallbackLabel: track.title,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            track.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            track.artistDisplay,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
          if (errorMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.errorContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                errorMessage,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
              ),
            ),
          ],
          if (activeCand != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: SourceBadge(
                source: activeCand.source,
                matchPercent:
                    activeCand.matchScore > 0 ? activeCand.matchPercent : null,
                onTap: () => showSourceInspectorSheet(context),
              ),
            ),
          ],
          const SizedBox(height: 14),
          // Dynamic cover-art colored Lyrics Preview Card
          InkWell(
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
            onTap: widget.onOpenLyrics,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 380),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _lyricsCardColor,
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        l10n.t('Lyrics preview', 'پیش‌نمایش متن آهنگ'),
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const Spacer(),
                      const Icon(
                        Icons.open_in_full_rounded,
                        size: 16,
                        color: Colors.white70,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.t(
                      'Click to open full-screen synced lyrics',
                      'برای باز کردن متن هماهنگ‌شده کلیک کنید',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                  ),
                ],
              ),
            ),
          ),
          if (nextTrack != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                border: Border.all(color: context.musifyPalette.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.t('Next in queue', 'آهنگ بعدی در صف'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => ref.read(playerProvider.notifier).skipNext(),
                    child: Row(
                      children: [
                        ArtworkImage(
                          url: nextTrack.artworkUrl,
                          size: 42,
                          borderRadius: 6,
                          fallbackLabel: nextTrack.title,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                nextTrack.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(
                                      color: scheme.onSurface,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              Text(
                                nextTrack.artistDisplay,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
