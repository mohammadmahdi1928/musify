import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import '../../services/network/ip_region_service.dart';
import '../../services/storage/audio_cache_service.dart';
import '../widgets/artwork_image.dart';
import '../widgets/source_inspector_sheet.dart';
import '../widgets/state_views.dart';
import '../widgets/track_tile.dart';
import 'artist_detail_screen.dart';
import 'playlist_detail_screen.dart';

enum _LibraryFilter { all, created, saved, liked, downloads, albums, artists }

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    required this.onConnectSpotify,
  });

  final VoidCallback onConnectSpotify;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  _LibraryFilter _filter = _LibraryFilter.all;

  Future<void> _showCreatePlaylistDialog(String userId) async {
    final createdName = await showDialog<String>(
      context: context,
      builder: (_) => _CreatePlaylistDialog(
        onCreate: (name, description) => ref
            .read(spotifyApiServiceProvider)
            .createPlaylist(
              userId: userId,
              name: name,
              description: description,
            ),
      ),
    );

    if (createdName != null && mounted) {
      ref.invalidate(libraryDataProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.t(
              'Created "$createdName" on Spotify',
              'فهرست پخش «$createdName» در اسپاتیفای ساخته شد',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final authState = ref.watch(authSessionProvider);
    if (!authState.isSignedIn) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.yourLibrary)),
        body: ValueListenableBuilder<int>(
          valueListenable: AudioCacheService.instance.revision,
          builder: (context, _, _) {
            return FutureBuilder<List<MusifyTrack>>(
              future: AudioCacheService.instance.getDownloadedTracks(),
              builder: (context, snapshot) {
                final downloads = snapshot.data ?? const <MusifyTrack>[];
                if (downloads.isEmpty) {
                  return MusifyEmptyState(
                    icon: Icons.library_music_outlined,
                    title: l10n.signInLibraryTitle,
                    description: l10n.t(
                      'Connect your Spotify account to load every playlist you created or saved, Liked Songs, albums, and followed artists.',
                      'حساب اسپاتیفای خود را متصل کنید تا فهرست‌های پخش، آهنگ‌هایی که پسندیده‌اید، آلبوم‌ها و هنرمندان شما بارگذاری شوند.',
                    ),
                    actionLabel: l10n.goToConnect,
                    onAction: widget.onConnectSpotify,
                  );
                }
                final activePlayback = ref.watch(
                  playerProvider.select(
                    (s) => (
                      s.currentTrack?.id,
                      s.resolvedStream?.activeCandidate.source,
                    ),
                  ),
                );
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.library_music_outlined),
                          title: Text(
                            l10n.t('Connect Spotify', 'اتصال به اسپاتیفای'),
                          ),
                          subtitle: Text(
                            l10n.t(
                              'Sign in to sync playlists & Liked Songs',
                              'برای همگام‌سازی پلی‌لیست‌ها و لایک‌ها وارد شوید',
                            ),
                          ),
                          trailing: FilledButton.tonal(
                            onPressed: widget.onConnectSpotify,
                            child: Text(l10n.goToConnect),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          '${l10n.t("Downloads", "دانلودها")} (${downloads.length})',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 112),
                        itemCount: downloads.length,
                        itemBuilder: (context, index) {
                          final track = downloads[index];
                          final isActive = activePlayback.$1 == track.id;
                          return TrackTile(
                            track: track,
                            isActive: isActive,
                            activeSource: isActive ? activePlayback.$2 : null,
                            onTap: () => ref
                                .read(playerProvider.notifier)
                                .playTracks(downloads, startIndex: index),
                            onAddToQueue: () {
                              ref
                                  .read(playerProvider.notifier)
                                  .addToQueue(track);
                            },
                            onInspectSources: isActive
                                ? () => showSourceInspectorSheet(context)
                                : null,
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      );
    }

    final libAsync = ref.watch(libraryDataProvider);
    final user = authState.user!;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.yourLibrary),
        actions: [
          IconButton(
            tooltip: l10n.newSpotifyPlaylist,
            onPressed: () => _showCreatePlaylistDialog(user.id),
            icon: const Icon(Icons.add),
          ),
          IconButton(
            tooltip: l10n.retry,
            onPressed: () => ref.invalidate(libraryDataProvider),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _chip(l10n.filterAll, _LibraryFilter.all),
                  const SizedBox(width: 8),
                  _chip(l10n.filterCreated, _LibraryFilter.created),
                  const SizedBox(width: 8),
                  _chip(l10n.filterSaved, _LibraryFilter.saved),
                  const SizedBox(width: 8),
                  _chip(l10n.filterLiked, _LibraryFilter.liked),
                  const SizedBox(width: 8),
                  _chip(l10n.t('Downloads', 'دانلودها'), _LibraryFilter.downloads),
                  const SizedBox(width: 8),
                  _chip(l10n.filterAlbums, _LibraryFilter.albums),
                  const SizedBox(width: 8),
                  _chip(l10n.filterArtists, _LibraryFilter.artists),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _filter == _LibraryFilter.downloads
                  ? _buildDownloadsTab(context)
                  : libAsync.when(
                loading: () => MusifyLoadingState(
                  message: l10n.loadingLibrary,
                ),
                error: (err, _) => Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.wifi_off_rounded),
                          title: Text(
                            l10n.t('You are offline', 'شما آفلاین هستید'),
                          ),
                          subtitle: Text(
                            l10n.t(
                              'Showing your downloaded songs. Check your internet connection to sync Spotify.',
                              'آهنگ‌های دانلودشده شما نمایش داده می‌شوند. برای همگام‌سازی اسپاتیفای اینترنت را بررسی کنید.',
                            ),
                          ),
                          trailing: IconButton(
                            tooltip: l10n.retry,
                            onPressed: () {
                              IpRegionService.instance.checkStatus();
                              ref.invalidate(libraryDataProvider);
                            },
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: _buildDownloadsTab(context)),
                  ],
                ),
                data: (data) {
                  if (data == null) {
                    return const SizedBox.shrink();
                  }
                  return _buildFilteredContent(context, data);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, _LibraryFilter target) {
    return ChoiceChip(
      label: Text(label),
      selected: _filter == target,
      onSelected: (_) => setState(() => _filter = target),
    );
  }

  Widget _buildDownloadsTab(BuildContext context) {
    final l10n = context.l10n;
    final activePlayback = ref.watch(
      playerProvider.select(
        (s) => (s.currentTrack?.id, s.resolvedStream?.activeCandidate.source),
      ),
    );
    return ValueListenableBuilder<int>(
      valueListenable: AudioCacheService.instance.revision,
      builder: (context, _, _) {
        return FutureBuilder<List<MusifyTrack>>(
          future: AudioCacheService.instance.getDownloadedTracks(),
          builder: (context, snapshot) {
            final tracks = snapshot.data ?? const <MusifyTrack>[];
            if (snapshot.connectionState == ConnectionState.waiting &&
                tracks.isEmpty) {
              return MusifyLoadingState(
                message: l10n.t('Loading downloads...', 'در حال بارگذاری دانلودها...'),
              );
            }
            if (tracks.isEmpty) {
              return MusifyEmptyState(
                icon: Icons.download_for_offline_outlined,
                title: l10n.t('No downloaded songs yet', 'هنوز آهنگی دانلود نکرده‌اید'),
                description: l10n.t(
                  'Tap Download on any song to keep it permanently on your phone for offline playback.',
                  'روی دکمه دانلود هر آهنگ بزنید تا همیشه روی گوشی شما ذخیره بماند و بدون اینترنت پخش شود.',
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 112),
              itemCount: tracks.length,
              itemBuilder: (context, index) {
                final track = tracks[index];
                final isActive = activePlayback.$1 == track.id;
                return TrackTile(
                  track: track,
                  isActive: isActive,
                  activeSource: isActive ? activePlayback.$2 : null,
                  onTap: () => ref
                      .read(playerProvider.notifier)
                      .playTracks(tracks, startIndex: index),
                  onAddToQueue: () {
                    ref.read(playerProvider.notifier).addToQueue(track);
                  },
                  onInspectSources: isActive
                      ? () => showSourceInspectorSheet(context)
                      : null,
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildFilteredContent(BuildContext context, LibraryData data) {
    final l10n = context.l10n;

    if (_filter == _LibraryFilter.liked) {
      final activePlayback = ref.watch(
        playerProvider.select(
          (s) => (s.currentTrack?.id, s.resolvedStream?.activeCandidate.source),
        ),
      );
      if (data.likedTracks.isEmpty) {
        return MusifyEmptyState(
          icon: Icons.favorite_border,
          title: l10n.t('No liked songs found', 'آهنگ پسندیده‌ای پیدا نشد'),
          description: l10n.t(
            'Songs you like on Spotify appear here.',
            'آهنگ‌هایی که در اسپاتیفای می‌پسندید اینجا نمایش داده می‌شوند.',
          ),
        );
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 112),
        itemCount: data.likedTracks.length,
        itemBuilder: (context, index) {
          final track = data.likedTracks[index];
          final isActive = activePlayback.$1 == track.id;
          return TrackTile(
            track: track,
            isActive: isActive,
            activeSource: isActive ? activePlayback.$2 : null,
            onTap: () => ref
                .read(playerProvider.notifier)
                .playTracks(data.likedTracks, startIndex: index),
            onAddToQueue: () {
              ref.read(playerProvider.notifier).addToQueue(track);
            },
            onInspectSources:
                isActive ? () => showSourceInspectorSheet(context) : null,
          );
        },
      );
    }

    if (_filter == _LibraryFilter.albums) {
      if (data.savedAlbums.isEmpty) {
        return MusifyEmptyState(
          icon: Icons.album_outlined,
          title: l10n.t('No saved albums', 'آلبوم ذخیره‌شده‌ای وجود ندارد'),
          description: l10n.t(
            'Albums saved to your Spotify library appear here.',
            'آلبوم‌های ذخیره‌شده در کتابخانه اسپاتیفای شما اینجا نمایش داده می‌شوند.',
          ),
        );
      }
      final isWide = MediaQuery.sizeOf(context).width >= 760;
      if (isWide) {
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 205,
            childAspectRatio: 0.78,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
          ),
          itemCount: data.savedAlbums.length,
          itemBuilder: (context, index) {
            final album = data.savedAlbums[index];
            return _DesktopLibraryCard(
              title: album.name,
              subtitle:
                  '${album.artistName} · ${l10n.trackCountLabel(album.totalTracks)}',
              imageUrl: album.imageUrl,
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PlaylistDetailScreen(album: album),
                  ),
                );
              },
            );
          },
        );
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 112),
        itemCount: data.savedAlbums.length,
        itemBuilder: (context, index) {
          final album = data.savedAlbums[index];
          return ListTile(
            leading: ArtworkImage(
              url: album.imageUrl,
              size: 52,
              fallbackLabel: album.name,
            ),
            title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${album.artistName} · ${l10n.trackCountLabel(album.totalTracks)}'),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlaylistDetailScreen(album: album),
                ),
              );
            },
          );
        },
      );
    }

    if (_filter == _LibraryFilter.artists) {
      if (data.followedArtists.isEmpty) {
        return MusifyEmptyState(
          icon: Icons.person_outline,
          title: l10n.t('No followed artists', 'هنرمند دنبال‌شده‌ای وجود ندارد'),
          description: l10n.t(
            'Artists you follow on Spotify appear here.',
            'هنرمندانی که در اسپاتیفای دنبال می‌کنید اینجا نمایش داده می‌شوند.',
          ),
        );
      }
      final isWide = MediaQuery.sizeOf(context).width >= 760;
      if (isWide) {
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 195,
            childAspectRatio: 0.80,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
          ),
          itemCount: data.followedArtists.length,
          itemBuilder: (context, index) {
            final artist = data.followedArtists[index];
            return _DesktopLibraryCard(
              title: artist.name,
              subtitle: artist.genres.isNotEmpty
                  ? artist.genres.take(2).join(' · ')
                  : l10n.t('Artist', 'هنرمند'),
              imageUrl: artist.imageUrl,
              circular: true,
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ArtistDetailScreen(artist: artist),
                  ),
                );
              },
            );
          },
        );
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 112),
        itemCount: data.followedArtists.length,
        itemBuilder: (context, index) {
          final artist = data.followedArtists[index];
          return ListTile(
            leading: ArtworkImage(
              url: artist.imageUrl,
              size: 50,
              circular: true,
              fallbackLabel: artist.name,
            ),
            title: Text(artist.name),
            subtitle: artist.genres.isNotEmpty
                ? Text(artist.genres.take(2).join(' · '))
                : Text(l10n.t('Artist', 'هنرمند')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ArtistDetailScreen(artist: artist),
                ),
              );
            },
          );
        },
      );
    }

    final playlists = switch (_filter) {
      _LibraryFilter.created => data.createdPlaylists,
      _LibraryFilter.saved => data.savedPlaylists,
      _ => [...data.createdPlaylists, ...data.savedPlaylists],
    };

    if (playlists.isEmpty && data.likedTracks.isEmpty) {
      return MusifyEmptyState(
        icon: Icons.queue_music,
        title: l10n.t('No playlists in this view', 'فهرست پخشی در این بخش وجود ندارد'),
        description: l10n.t(
          'Tap the + button in the top bar to create a new playlist on your Spotify account.',
          'دکمه + در نوار بالا را بزنید تا فهرست پخش جدیدی در حساب اسپاتیفای بسازید.',
        ),
      );
    }

    final isWide = MediaQuery.sizeOf(context).width >= 760;
    if (isWide) {
      final showLikedCard = _filter == _LibraryFilter.all;
      final totalItems = playlists.length + (showLikedCard ? 1 : 0);
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 205,
          childAspectRatio: 0.78,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        itemCount: totalItems,
        itemBuilder: (context, index) {
          if (showLikedCard && index == 0) {
            return _DesktopLibraryCard(
              title: l10n.filterLiked,
              subtitle: data.likedTracks.isNotEmpty
                  ? l10n.t(
                      '${data.likedTracks.length} songs',
                      '${data.likedTracks.length} آهنگ',
                    )
                  : l10n.t('Playlist', 'فهرست پخش'),
              customIcon: Icons.favorite_rounded,
              onTap: () => setState(() => _filter = _LibraryFilter.liked),
            );
          }
          final pl = playlists[showLikedCard ? index - 1 : index];
          final tag = pl.isOwnedByCurrentUser
              ? l10n.t('Created', 'ساخته‌شده')
              : l10n.t('Saved', 'ذخیره‌شده');
          return _DesktopLibraryCard(
            title: pl.name,
            subtitle: pl.trackCount > 0
                ? '$tag · ${pl.ownerName} · ${l10n.trackCountLabel(pl.trackCount)}'
                : '$tag · ${pl.ownerName}',
            imageUrl: pl.imageUrl,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlaylistDetailScreen(playlist: pl),
                ),
              );
            },
          );
        },
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 112),
      children: [
        if (_filter == _LibraryFilter.all)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              leading: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppTheme.radiusThumb),
                ),
                child: Icon(
                  Icons.favorite,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
              title: Text(context.l10n.filterLiked),
              subtitle: Text(
                data.likedTracks.isNotEmpty
                    ? context.l10n.t(
                        '${data.likedTracks.length} loaded tracks',
                        'فهرست پخش • ${data.likedTracks.length} آهنگ',
                      )
                    : context.l10n.t(
                        'Tap to open or refresh your liked songs',
                        'برای مشاهده آهنگ‌هایی که پسندیده‌اید لمس کنید',
                      ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => setState(() => _filter = _LibraryFilter.liked),
            ),
          ),
        ...playlists.map((pl) {
          final tag = pl.isOwnedByCurrentUser
              ? l10n.t('Created', 'ساخته‌شده')
              : l10n.t('Saved', 'ذخیره‌شده');
          return ListTile(
            leading: ArtworkImage(
              url: pl.imageUrl,
              size: 52,
              fallbackLabel: pl.name,
            ),
            title: Text(pl.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              pl.trackCount > 0
                  ? '$tag · ${pl.ownerName} · ${l10n.trackCountLabel(pl.trackCount)}'
                  : '$tag · ${pl.ownerName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlaylistDetailScreen(playlist: pl),
                ),
              );
            },
          );
        }),
      ],
    );
  }
}

class _DesktopLibraryCard extends StatelessWidget {
  const _DesktopLibraryCard({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.imageUrl,
    this.circular = false,
    this.customIcon,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? imageUrl;
  final bool circular;
  final IconData? customIcon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Center(
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final artSize =
                          (c.maxWidth < c.maxHeight ? c.maxWidth : c.maxHeight)
                              .clamp(80.0, 220.0);
                      if (customIcon != null) {
                        return Container(
                          width: artSize,
                          height: artSize,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                scheme.primary,
                                scheme.primaryContainer,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            customIcon,
                            size: artSize * 0.38,
                            color: scheme.onPrimary,
                          ),
                        );
                      }
                      return ArtworkImage(
                        url: imageUrl,
                        size: artSize,
                        circular: circular,
                        borderRadius: 10,
                        fallbackLabel: title,
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 3),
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
      ),
    );
  }
}

class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog({required this.onCreate});

  final Future<void> Function(String name, String description) onCreate;

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  bool _creating = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _close([String? result]) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(result);
  }

  Future<void> _submit() async {
    final trimmed = _nameCtrl.text.trim();
    if (trimmed.isEmpty || _creating) return;
    setState(() => _creating = true);
    try {
      await widget.onCreate(trimmed, _descCtrl.text);
      if (mounted) _close(trimmed);
    } catch (e) {
      if (mounted) {
        setState(() => _creating = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${context.l10n.t('Failed to create playlist', 'خطا در ساخت فهرست پخش')}: $e',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.newSpotifyPlaylist),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            enabled: !_creating,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: l10n.playlistName,
              hintText: l10n.t('Late night acoustic', 'موزیک شبانه'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _descCtrl,
            enabled: !_creating,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: l10n.descriptionOptional,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _creating ? null : () => _close(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _creating ? null : _submit,
          child: _creating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.create),
        ),
      ],
    );
  }
}
