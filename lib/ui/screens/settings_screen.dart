import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_strings.dart';
import '../../models/stream_source.dart';
import '../../providers/app_providers.dart';
import '../../services/storage/audio_cache_service.dart';
import '../../services/stream/youtube_desktop_auth_service.dart';
import '../../services/update/app_update_service.dart';
import '../widgets/artwork_image.dart';
import '../widgets/desktop_youtube_login_dialog.dart';
import '../widgets/update_dialog.dart';
import 'spotify_web_login_screen.dart';
import 'youtube_web_login_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _clientIdCtrl = TextEditingController();
  final _spDcCtrl = TextEditingController();
  bool _preferConnect = false;
  bool _dataSaverMode = false;
  bool _audioCacheEnabled = true;
  int _audioCacheMaxMb = 500;
  AudioStorageStats? _cacheStats;
  bool _shareTasteWithSpotify = true;
  bool _hasYouTubeAuth = false;
  bool _syncingTaste = false;
  bool _checkingUpdate = false;
  double _minScore = 0.55;
  List<AudioSourceType> _fallbackOrder = const [
    AudioSourceType.youtubeMusic,
    AudioSourceType.jioSaavn,
    AudioSourceType.soundCloud,
    AudioSourceType.dailymotion,
    AudioSourceType.hearThis,
    AudioSourceType.archiveOrg,
    AudioSourceType.audius,
    AudioSourceType.radioJavan,
  ];
  bool _loaded = false;

  Future<void> _openExternalLink(String url) async {
    final uri = Uri.parse(url);
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched) {
      await launchUrl(uri, mode: LaunchMode.platformDefault);
    }
  }

  @override
  void dispose() {
    _clientIdCtrl.dispose();
    _spDcCtrl.dispose();
    super.dispose();
  }

  bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Future<void> _loadSettings() async {
    if (_loaded) return;
    _loaded = true;
    final storage = ref.read(storageServiceProvider);
    final tasteService = ref.read(tasteProfileServiceProvider);
    final clientId = await storage.getClientId();
    final spDc = await storage.getSpDcCookie();
    final ytCookies = await storage.getYouTubeCookies();
    final preferConnect = await storage.getPreferSpotifyConnect();
    final dataSaverMode = await storage.getDataSaverMode();
    final audioCacheEnabled = await storage.getAudioCacheEnabled();
    final audioCacheMaxMb = await storage.getAudioCacheMaxMb();
    final cacheStats = await AudioCacheService.instance.getStats();
    final shareTaste = await tasteService.getShareTasteWithSpotify();
    final minScore = await storage.getMinMatchScore();
    final order = await storage.getFallbackOrder();

    if (!mounted) return;
    setState(() {
      _clientIdCtrl.text = clientId ?? '';
      _spDcCtrl.text = spDc ?? '';
      _hasYouTubeAuth = ytCookies != null && ytCookies.isNotEmpty;
      _preferConnect = preferConnect;
      _dataSaverMode = dataSaverMode;
      _audioCacheEnabled = audioCacheEnabled;
      _audioCacheMaxMb = audioCacheMaxMb;
      _cacheStats = cacheStats;
      _shareTasteWithSpotify = shareTaste;
      _minScore = minScore;
      _fallbackOrder = order;
    });
  }

  Future<void> _refreshCacheStats() async {
    final stats = await AudioCacheService.instance.getStats();
    if (!mounted) return;
    setState(() => _cacheStats = stats);
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} GB';
    }
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _handleFreeSignIn({bool startWithSignUp = false}) async {
    if (_isDesktop) {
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
    }
  }

  @override
  Widget build(BuildContext context) {
    _loadSettings();
    final authState = ref.watch(authSessionProvider);
    final themeMode = ref.watch(themeModeProvider);
    final locale = ref.watch(appLocaleProvider);
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final storage = ref.read(storageServiceProvider);
    final redirectUri =
        ref.read(spotifyAuthServiceProvider).defaultRedirectUri;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.navSettings)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.account,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l10n.accountSubtitle,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            if (authState.isSignedIn) ...[
                              Row(
                                children: [
                                  ArtworkImage(
                                    url: authState.user!.imageUrl,
                                    size: 48,
                                    circular: true,
                                    fallbackLabel: authState.user!.displayName,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          authState.user!.displayName,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                        Text(
                                          [
                                            if (authState.user!.email != null)
                                              authState.user!.email!,
                                            if (authState.user!.product != null)
                                              authState.user!.product!
                                                  .toUpperCase(),
                                          ].join(' · '),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  OutlinedButton(
                                    onPressed: () => ref
                                        .read(authSessionProvider.notifier)
                                        .signOut(),
                                    child: Text(l10n.signOut),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                            ],
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                FilledButton.icon(
                                  onPressed: authState.isBusy
                                      ? null
                                      : _handleFreeSignIn,
                                  icon: const Icon(Icons.login_rounded),
                                  label: Text(
                                    authState.isSignedIn
                                        ? l10n.switchSpotifyAccount
                                        : l10n.signInWithSpotify,
                                  ),
                                ),
                                if (!authState.isSignedIn)
                                  FilledButton.tonalIcon(
                                    onPressed: authState.isBusy
                                        ? null
                                        : () => _handleFreeSignIn(
                                              startWithSignUp: true,
                                            ),
                                    icon: const Icon(
                                      Icons.person_add_alt_1_rounded,
                                    ),
                                    label: Text(
                                      l10n.t(
                                        'Create free Spotify account',
                                        'ساخت اکانت رایگان اسپاتیفای',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _spDcCtrl,
                              obscureText: true,
                              decoration: InputDecoration(
                                labelText: l10n.t(
                                  'sp_dc cookie or session JSON',
                                  'کوکی sp_dc یا JSON نشست',
                                ),
                                hintText: l10n.t(
                                  'Paste sp_dc from open.spotify.com',
                                  'مقدار sp_dc را از open.spotify.com جای‌گذاری کنید',
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton(
                              onPressed: authState.isBusy
                                  ? null
                                  : () async {
                                      await ref
                                          .read(authSessionProvider.notifier)
                                          .saveSpDcCookie(_spDcCtrl.text);
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              l10n.t(
                                                'Spotify web session updated.',
                                                'نشست وب اسپاتیفای به‌روزرسانی شد.',
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                    },
                              child: Text(
                                l10n.t('Connect with sp_dc', 'اتصال با sp_dc'),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Theme(
                              data: Theme.of(context)
                                  .copyWith(dividerColor: Colors.transparent),
                              child: ExpansionTile(
                                tilePadding: EdgeInsets.zero,
                                title: Text(
                                  l10n.t(
                                    'Advanced: Developer Client ID (OAuth PKCE)',
                                    'پیشرفته: شناسه توسعه‌دهنده (OAuth PKCE)',
                                  ),
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                subtitle: Text(
                                  l10n.t(
                                    'Only for users who already have a Spotify Premium Developer App.',
                                    'فقط برای کاربرانی که اپلیکیشن توسعه‌دهنده اسپاتیفای دارند.',
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                children: [
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _clientIdCtrl,
                                    decoration: InputDecoration(
                                      labelText: l10n.t(
                                        'Spotify Client ID',
                                        'شناسه کلاینت اسپاتیفای (Client ID)',
                                      ),
                                      hintText: l10n.t(
                                        '32-character Client ID',
                                        'شناسه ۳۲ کاراکتری',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${l10n.t('Redirect URI', 'آدرس بازگشت')}: $redirectUri',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    children: [
                                      FilledButton(
                                        onPressed: authState.isBusy
                                            ? null
                                            : () => ref
                                                .read(authSessionProvider
                                                    .notifier)
                                                .connectSpotify(
                                                    _clientIdCtrl.text),
                                        child: Text(
                                          l10n.t(
                                            'OAuth PKCE sign-in',
                                            'ورود با OAuth PKCE',
                                          ),
                                        ),
                                      ),
                                      OutlinedButton(
                                        onPressed: () async {
                                          await storage
                                              .saveClientId(_clientIdCtrl.text);
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  l10n.t(
                                                    'Client ID saved.',
                                                    'شناسه کلاینت ذخیره شد.',
                                                  ),
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                        child: Text(
                                          l10n.t(
                                            'Save Client ID',
                                            'ذخیره شناسه کلاینت',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.language,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              l10n.languageSubtitle,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            SegmentedButton<String>(
                              segments: const [
                                ButtonSegment(
                                  value: 'en',
                                  label: Text('English'),
                                  icon: Icon(Icons.language_rounded),
                                ),
                                ButtonSegment(
                                  value: 'fa',
                                  label: Text(
                                    'فارسی (Persian)',
                                    style: TextStyle(fontFamily: 'Estedad'),
                                  ),
                                  icon: Icon(Icons.translate_rounded),
                                ),
                              ],
                              selected: {locale.languageCode},
                              onSelectionChanged: (sel) {
                                ref
                                    .read(appLocaleProvider.notifier)
                                    .setLocale(Locale(sel.first));
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.appearance,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            SegmentedButton<ThemeMode>(
                              segments: [
                                ButtonSegment(
                                  value: ThemeMode.system,
                                  label: Text(l10n.themeSystem),
                                  icon: const Icon(Icons.brightness_auto_outlined),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.light,
                                  label: Text(l10n.themeLight),
                                  icon: const Icon(Icons.light_mode_outlined),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.dark,
                                  label: Text(l10n.themeDark),
                                  icon: const Icon(Icons.dark_mode_outlined),
                                ),
                              ],
                              selected: {themeMode},
                              onSelectionChanged: (sel) {
                                ref
                                    .read(themeModeProvider.notifier)
                                    .setThemeMode(sel.first);
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.t(
                                'YouTube Music Account (Optional)',
                                'حساب یوتیوب موزیک (اختیاری)',
                              ),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l10n.t(
                                'Sign in with Google to bypass YouTube VPN 403 and bot-verification blocks so 95%+ YouTube Music tracks play directly.',
                                'با ورود به حساب گوگل، خطای ۴۰۳ و محدودیت ربات یوتیوب روی VPN برطرف می‌شود تا آهنگ‌های یوتیوب موزیک مستقیماً پخش شوند.',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: (!kIsWeb &&
                                          (Platform.isAndroid ||
                                              Platform.isIOS ||
                                              YouTubeDesktopAuthService
                                                  .isSupported))
                                      ? () async {
                                          final String? cookies;
                                          if (Platform.isAndroid ||
                                              Platform.isIOS) {
                                            cookies = await Navigator.of(
                                              context,
                                            ).push<String>(
                                              MaterialPageRoute<String>(
                                                builder: (_) =>
                                                    const YouTubeWebLoginScreen(),
                                              ),
                                            );
                                          } else {
                                            cookies =
                                                await showDesktopYouTubeLoginDialog(
                                              context,
                                            );
                                          }
                                          if (cookies != null &&
                                              cookies.isNotEmpty &&
                                              mounted) {
                                            await storage
                                                .saveYouTubeCookies(cookies);
                                            ref
                                                .read(
                                                  streamResolverServiceProvider,
                                                )
                                                .setYouTubeCookies(cookies);
                                            setState(
                                              () => _hasYouTubeAuth = true,
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    l10n.t(
                                                      'YouTube Music account connected.',
                                                      'حساب یوتیوب موزیک متصل شد.',
                                                    ),
                                                  ),
                                                ),
                                              );
                                            }
                                          }
                                        }
                                      : null,
                                  icon: Icon(
                                    _hasYouTubeAuth
                                        ? Icons.check_circle_outline_rounded
                                        : Icons.play_circle_outline_rounded,
                                  ),
                                  label: Text(
                                    _hasYouTubeAuth
                                        ? l10n.t(
                                            'Reconnect YouTube Music',
                                            'اتصال مجدد یوتیوب موزیک',
                                          )
                                        : l10n.t(
                                            'Sign in to YouTube Music',
                                            'ورود به یوتیوب موزیک',
                                          ),
                                  ),
                                ),
                                if (_hasYouTubeAuth)
                                  OutlinedButton(
                                    onPressed: () async {
                                      await storage.saveYouTubeCookies(null);
                                      ref
                                          .read(streamResolverServiceProvider)
                                          .setYouTubeCookies(null);
                                      setState(() => _hasYouTubeAuth = false);
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              l10n.t(
                                                'YouTube Music disconnected.',
                                                'اتصال یوتیوب موزیک قطع شد.',
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                    child: Text(l10n.signOut),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.playbackAndSources,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(l10n.preferConnectTitle),
                              subtitle: Text(
                                l10n.t(
                                  'Plays on an active official Spotify device when available before resolving HTTP fallback streams.',
                                  'در صورت فعال بودن دستگاه رسمی اسپاتیفای، ابتدا پخش را روی آن انجام می‌دهد.',
                                ),
                              ),
                              value: _preferConnect,
                              onChanged: (v) async {
                                setState(() => _preferConnect = v);
                                await storage.setPreferSpotifyConnect(v);
                              },
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(l10n.dataSaverTitle),
                              subtitle: Text(l10n.dataSaverSubtitle),
                              value: _dataSaverMode,
                              onChanged: (v) async {
                                setState(() => _dataSaverMode = v);
                                await storage.setDataSaverMode(v);
                                ref
                                    .read(playerProvider.notifier)
                                    .setDataSaverMode(v);
                              },
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(l10n.shareTasteTitle),
                              subtitle: Text(
                                l10n.t(
                                  'Syncs played tracks into your "Musify Listening History" Spotify playlist so Spotify suggests mixes for your taste.',
                                  'آهنگ‌های پخش‌شده را با پلی‌لیست تاریخچه در اسپاتیفای همگام می‌کند تا پیشنهادهای دقیق‌تری بگیرید.',
                                ),
                              ),
                              value: _shareTasteWithSpotify,
                              onChanged: (v) async {
                                setState(() => _shareTasteWithSpotify = v);
                                await ref
                                    .read(tasteProfileServiceProvider)
                                    .setShareTasteWithSpotify(v);
                              },
                            ),
                            if (authState.isSignedIn) ...[
                              const SizedBox(height: 6),
                              OutlinedButton.icon(
                                onPressed: _syncingTaste
                                    ? null
                                    : () async {
                                        setState(() => _syncingTaste = true);
                                        try {
                                          final added = await ref
                                              .read(tasteProfileServiceProvider)
                                              .syncAllTasteToSpotify(
                                                spotifyApi: ref.read(
                                                  spotifyApiServiceProvider,
                                                ),
                                                userId: authState.user!.id,
                                              );
                                          ref.invalidate(homeFeedProvider);
                                          ref.invalidate(libraryDataProvider);
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  added > 0
                                                      ? l10n.t(
                                                          'Synced $added listened tracks to Spotify and refreshed mixes.',
                                                          '$added آهنگ با اسپاتیفای همگام شد و میکس‌ها به‌روزرسانی شدند.',
                                                        )
                                                      : l10n.t(
                                                          'Listening history is already up to date.',
                                                          'تاریخچه شنیداری از قبل به‌روز است.',
                                                        ),
                                                ),
                                              ),
                                            );
                                          }
                                        } catch (e) {
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  '${l10n.t('Taste sync error', 'خطای همگام‌سازی سلیقه')}: $e',
                                                ),
                                              ),
                                            );
                                          }
                                        } finally {
                                          if (mounted) {
                                            setState(() => _syncingTaste = false);
                                          }
                                        }
                                      },
                                icon: _syncingTaste
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.auto_awesome_outlined),
                                label: Text(
                                  l10n.t(
                                    'Sync Taste Playlist & Refresh Mixes',
                                    'همگام‌سازی سلیقه و به‌روزرسانی میکس‌ها',
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Text(
                              l10n.t(
                                'Fallback source tie-break priority',
                                'اولویت منابع جایگزین پخش',
                              ),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              l10n.t(
                                'Sources are scored by title, artist, duration, and version accuracy. This order breaks ties.',
                                'منابع بر اساس عنوان، هنرمند، مدت‌زمان و دقت نسخه امتیازدهی می‌شوند؛ این ترتیب اولویت نهایی را تعیین می‌کند.',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 10),
                            ...List.generate(_fallbackOrder.length, (i) {
                              final src = _fallbackOrder[i];
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: scheme.surfaceContainerHigh,
                                  child: Text('${i + 1}'),
                                ),
                                title: Text(src.displayName),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: l10n.t('Move up', 'انتقال به بالا'),
                                      onPressed: i == 0
                                          ? null
                                          : () async {
                                              final updated =
                                                  List<AudioSourceType>.from(
                                                _fallbackOrder,
                                              );
                                              final item = updated.removeAt(i);
                                              updated.insert(i - 1, item);
                                              setState(
                                                () => _fallbackOrder = updated,
                                              );
                                              await storage
                                                  .setFallbackOrder(updated);
                                            },
                                      icon: const Icon(Icons.arrow_upward),
                                    ),
                                    IconButton(
                                      tooltip: l10n.t('Move down', 'انتقال به پایین'),
                                      onPressed: i == _fallbackOrder.length - 1
                                          ? null
                                          : () async {
                                              final updated =
                                                  List<AudioSourceType>.from(
                                                _fallbackOrder,
                                              );
                                              final item = updated.removeAt(i);
                                              updated.insert(i + 1, item);
                                              setState(
                                                () => _fallbackOrder = updated,
                                              );
                                              await storage
                                                  .setFallbackOrder(updated);
                                            },
                                      icon: const Icon(Icons.arrow_downward),
                                    ),
                                  ],
                                ),
                              );
                            }),
                            const SizedBox(height: 12),
                            Text(
                              '${l10n.t('Minimum match threshold', 'حداقل دقت تطبیق آهنگ')}: ${(_minScore * 100).round()}%',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Slider(
                              value: _minScore,
                              min: 0.35,
                              max: 0.85,
                              divisions: 10,
                              onChanged: (v) => setState(() => _minScore = v),
                              onChangeEnd: (v) => storage.setMinMatchScore(v),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: () async {
                                await storage.clearStreamMatchCache();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        l10n.t(
                                          'Cleared cached stream source matches.',
                                          'کش منابع پخش پاک شد.',
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(Icons.cleaning_services_outlined),
                              label: Text(l10n.clearStreamCache),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.t('Storage & Audio Cache', 'حافظه و کش آهنگ‌ها'),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l10n.t(
                                'Played songs are cached locally for instant replay and lower mobile data usage. Pinned downloads are stored separately and never cleared here.',
                                'آهنگ‌هایی که پخش می‌کنید برای پخش فوری و کاهش مصرف اینترنت به‌صورت خودکار کش می‌شوند. آهنگ‌های دانلودشده جداگانه ذخیره می‌شوند و با پاک کردن کش حذف نمی‌شوند.',
                              ),
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 10),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                l10n.t('Cache played songs', 'کش خودکار آهنگ‌های پخش‌شده'),
                              ),
                              value: _audioCacheEnabled,
                              onChanged: (v) async {
                                setState(() => _audioCacheEnabled = v);
                                await storage.setAudioCacheEnabled(v);
                              },
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.t('Audio cache used', 'فضای اشغال‌شده کش'),
                                    style: Theme.of(context).textTheme.labelLarge,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '${_formatBytes(_cacheStats?.cacheBytes ?? 0)} / $_audioCacheMaxMb MB · ${_cacheStats?.cacheCount ?? 0} ${l10n.t("songs", "آهنگ")}',
                                    textAlign: TextAlign.end,
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LinearProgressIndicator(
                                value: _cacheStats?.cacheUsageFraction ?? 0.0,
                                minHeight: 8,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              l10n.t('Maximum cache size', 'حداکثر حجم کش'),
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [250, 500, 1024, 2048].map((mb) {
                                final label = mb >= 1024
                                    ? '${mb ~/ 1024} GB'
                                    : '$mb MB';
                                return ChoiceChip(
                                  label: Text(label),
                                  selected: _audioCacheMaxMb == mb,
                                  onSelected: (_) async {
                                    setState(() => _audioCacheMaxMb = mb);
                                    await AudioCacheService.instance
                                        .setMaxCacheMb(mb);
                                    await _refreshCacheStats();
                                  },
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.t('Permanent downloads', 'دانلودهای دائمی'),
                                    style: Theme.of(context).textTheme.bodyMedium,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '${_formatBytes(_cacheStats?.downloadBytes ?? 0)} · ${_cacheStats?.downloadCount ?? 0} ${l10n.t("songs", "آهنگ")}',
                                    textAlign: TextAlign.end,
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: (_cacheStats?.cacheBytes ?? 0) == 0
                                  ? null
                                  : () async {
                                      await AudioCacheService.instance
                                          .clearAutoCache();
                                      await _refreshCacheStats();
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              l10n.t(
                                                'Audio cache cleared. Downloaded songs were kept.',
                                                'کش آهنگ‌ها پاک شد. آهنگ‌های دانلودشده حفظ شدند.',
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                    },
                              icon: const Icon(Icons.delete_sweep_outlined),
                              label: Text(
                                l10n.t('Clear audio cache', 'پاک کردن کش آهنگ‌ها'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.t('Community & Support', 'انجمن و پشتیبانی'),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                backgroundColor: scheme.primaryContainer,
                                child: Icon(
                                  Icons.campaign_rounded,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                              title: Text(
                                l10n.t(
                                  'Musify Telegram Channel',
                                  'کانال تلگرام موزیفای',
                                ),
                              ),
                              subtitle: const Text(
                                '@MusifyClient',
                                textDirection: TextDirection.ltr,
                              ),
                              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                              onTap: () => _openExternalLink(
                                'https://t.me/MusifyClient',
                              ),
                            ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                backgroundColor: scheme.secondaryContainer,
                                child: Icon(
                                  Icons.favorite_outline_rounded,
                                  color: scheme.onSecondaryContainer,
                                ),
                              ),
                              title: Text(
                                l10n.t('Sponsor Channel', 'کانال اسپانسر'),
                              ),
                              subtitle: const Text(
                                '@Themmdmtichannel',
                                textDirection: TextDirection.ltr,
                              ),
                              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                              onTap: () => _openExternalLink(
                                'https://t.me/Themmdmtichannel',
                              ),
                            ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                backgroundColor: scheme.errorContainer,
                                child: Icon(
                                  Icons.bug_report_outlined,
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                              title: Text(
                                l10n.t('Report a Bug', 'گزارش باگ'),
                              ),
                              subtitle: const Text(
                                '@mohammadmahdi1928',
                                textDirection: TextDirection.ltr,
                              ),
                              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                              onTap: () => _openExternalLink(
                                'https://t.me/mohammadmahdi1928',
                              ),
                            ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                backgroundColor: scheme.surfaceContainerHigh,
                                child: Icon(
                                  Icons.system_update_rounded,
                                  color: scheme.primary,
                                ),
                              ),
                              title: Text(
                                l10n.t('Check for Updates', 'بررسی به‌روزرسانی'),
                              ),
                              subtitle: const Text(
                                'v${AppUpdateService.currentAppVersion}',
                                textDirection: TextDirection.ltr,
                              ),
                              trailing: _checkingUpdate
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.refresh_rounded, size: 18),
                              onTap: _checkingUpdate
                                  ? null
                                  : () async {
                                      setState(() => _checkingUpdate = true);
                                      final info = await AppUpdateService
                                          .instance
                                          .checkForUpdate(forceCheck: true);
                                      if (!mounted) return;
                                      setState(() => _checkingUpdate = false);
                                      if (info != null && context.mounted) {
                                        await showUpdateAvailableDialog(
                                          context,
                                          info,
                                        );
                                      } else if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              l10n.t(
                                                'You are on the latest version (v${AppUpdateService.currentAppVersion}).',
                                                'شما آخرین نسخه را دارید (v${AppUpdateService.currentAppVersion}).',
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                    },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
