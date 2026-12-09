import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../models/music_models.dart';
import '../../providers/app_providers.dart';
import 'artwork_image.dart';

Future<void> showAddToPlaylistSheet(BuildContext context, MusifyTrack track) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AddToPlaylistSheet(track: track),
  );
}

class _AddToPlaylistSheet extends ConsumerStatefulWidget {
  const _AddToPlaylistSheet({required this.track});

  final MusifyTrack track;

  @override
  ConsumerState<_AddToPlaylistSheet> createState() =>
      _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends ConsumerState<_AddToPlaylistSheet> {
  bool _busy = false;

  Future<void> _addTrackToPlaylist(MusifyPlaylist playlist) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final api = ref.read(spotifyApiServiceProvider);
      final uri = await api.resolveSpotifyTrackUri(widget.track);
      if (uri == null || uri.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.l10n.t(
                  'Could not match this track to a Spotify catalog item.',
                  'این آهنگ در کاتالوگ اسپاتیفای پیدا نشد.',
                ),
              ),
            ),
          );
        }
        return;
      }
      await api.addTracksToPlaylist(playlist.id, [uri]);
      ref.read(playlistMemoryCacheProvider).clear();
      ref.invalidate(libraryDataProvider);
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.t(
                'Added "${widget.track.title}" to "${playlist.name}"',
                '«${widget.track.title}» به «${playlist.name}» اضافه شد',
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${context.l10n.t('Could not add track', 'خطا در افزودن آهنگ')}: $e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createAndAdd(String userId) async {
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => const _NewPlaylistNameDialog(),
    );
    if (newName == null || newName.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      final api = ref.read(spotifyApiServiceProvider);
      final created = await api.createPlaylist(
        userId: userId,
        name: newName,
      );
      final uri = await api.resolveSpotifyTrackUri(widget.track);
      if (uri != null && uri.isNotEmpty) {
        await api.addTracksToPlaylist(created.id, [uri]);
      }
      ref.invalidate(libraryDataProvider);
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              uri != null
                  ? 'Created "${created.name}" and added "${widget.track.title}"'
                  : 'Created Spotify playlist "${created.name}"',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create playlist: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authSessionProvider);
    final scheme = Theme.of(context).colorScheme;

    if (!auth.isSignedIn || auth.user == null) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.playlist_add_rounded, size: 40, color: scheme.primary),
              const SizedBox(height: 12),
              Text(
                context.l10n.t(
                  'Sign in to Spotify to add tracks to your playlists.',
                  'برای افزودن آهنگ به فهرست‌های پخش، وارد حساب اسپاتیفای شوید.',
                ),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
        ),
      );
    }

    final libAsync = ref.watch(libraryDataProvider);
    final user = auth.user!;

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.4,
        maxChildSize: 0.88,
        builder: (context, scrollCtrl) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.l10n.addToPlaylist,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(
                            widget.track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (_busy)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: scheme.primaryContainer,
                  foregroundColor: scheme.onPrimaryContainer,
                  child: const Icon(Icons.add),
                ),
                title: Text(context.l10n.newSpotifyPlaylist),
                subtitle: Text(context.l10n.createAndSyncSubtitle),
                enabled: !_busy,
                onTap: () => _createAndAdd(user.id),
              ),
              const Divider(height: 1),
              Expanded(
                child: libAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        '${context.l10n.t('Could not load playlists', 'خطا در بارگذاری فهرست‌های پخش')}: $e',
                      ),
                    ),
                  ),
                  data: (lib) {
                    final editable =
                        lib?.createdPlaylists ?? const <MusifyPlaylist>[];
                    if (editable.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            context.l10n.t(
                              'No editable playlists yet. Tap "New Spotify playlist" above to create one.',
                              'هنوز فهرست پخش قابل ویرایشی ندارید. گزینه «فهرست پخش جدید اسپاتیفای» در بالا را بزنید.',
                            ),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      );
                    }
                    return ListView.builder(
                      controller: scrollCtrl,
                      itemCount: editable.length,
                      itemBuilder: (context, index) {
                        final pl = editable[index];
                        return ListTile(
                          enabled: !_busy,
                          leading: ArtworkImage(
                            url: pl.imageUrl,
                            size: 44,
                            fallbackLabel: pl.name,
                          ),
                          title: Text(
                            pl.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            pl.trackCount > 0
                                ? context.l10n.trackCountLabel(pl.trackCount)
                                : pl.ownerName,
                          ),
                          onTap: () => _addTrackToPlaylist(pl),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NewPlaylistNameDialog extends StatefulWidget {
  const _NewPlaylistNameDialog();

  @override
  State<_NewPlaylistNameDialog> createState() => _NewPlaylistNameDialogState();
}

class _NewPlaylistNameDialogState extends State<_NewPlaylistNameDialog> {
  final _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _close([String? result]) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.newSpotifyPlaylist),
      content: TextField(
        controller: _nameCtrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) {
          final text = _nameCtrl.text.trim();
          if (text.isNotEmpty) _close(text);
        },
        decoration: InputDecoration(
          labelText: l10n.playlistName,
          hintText: l10n.t('My Playlist', 'فهرست پخش من'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _close(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            final text = _nameCtrl.text.trim();
            if (text.isNotEmpty) _close(text);
          },
          child: Text(l10n.createAndAdd),
        ),
      ],
    );
  }
}
