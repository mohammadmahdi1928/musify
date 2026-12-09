import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/l10n/app_strings.dart';

/// Optional in-app YouTube / Google login WebView that captures authenticated
/// YouTube cookies (`SAPISID` / `__Secure-3PAPISID`) so InnerTube requests
/// stop getting blocked by VPN IP `403` / "Sign in to confirm you're not a bot".
class YouTubeWebLoginScreen extends StatefulWidget {
  const YouTubeWebLoginScreen({super.key});

  @override
  State<YouTubeWebLoginScreen> createState() => _YouTubeWebLoginScreenState();
}

class _YouTubeWebLoginScreenState extends State<YouTubeWebLoginScreen> {
  static const _cookieChannel = MethodChannel('ir.mmdmti.musify/cookies');
  static const _loginUrl =
      'https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F';
  // Clean Chrome Mobile UA without `; wv` so Google Sign-In allows login.
  static const _chromeMobileUa =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  Timer? _cookiePollTimer;
  bool _isLoading = true;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_chromeMobileUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _isLoading = true);
          },
          onPageFinished: (_) async {
            if (mounted) setState(() => _isLoading = false);
            await _tryCaptureCookies();
          },
        ),
      );

    unawaited(_configureAndLoad());

    if (!kIsWeb && Platform.isAndroid) {
      _cookiePollTimer = Timer.periodic(
        const Duration(milliseconds: 1400),
        (_) => _tryCaptureCookies(),
      );
    }
  }

  Future<void> _configureAndLoad() async {
    if (!kIsWeb && Platform.isAndroid) {
      final platform = _controller.platform;
      if (platform is AndroidWebViewController) {
        final cookieManager =
            WebViewCookieManager().platform as AndroidWebViewCookieManager;
        await cookieManager.setAcceptThirdPartyCookies(platform, true);
      }
    }
    await _controller.loadRequest(Uri.parse(_loginUrl));
  }

  @override
  void dispose() {
    _cookiePollTimer?.cancel();
    super.dispose();
  }

  Future<bool> _tryCaptureCookies() async {
    if (_finished || kIsWeb || !Platform.isAndroid) return false;
    try {
      final merged = <String, String>{};
      for (final targetUrl in const [
        'https://music.youtube.com',
        'https://www.youtube.com',
      ]) {
        final rawCookies = await _cookieChannel.invokeMethod<String>(
          'getCookies',
          {'url': targetUrl},
        );
        if (rawCookies == null || rawCookies.isEmpty) continue;
        for (final part in rawCookies.split(';')) {
          final eq = part.indexOf('=');
          if (eq <= 0) continue;
          final k = part.substring(0, eq).trim();
          final v = part.substring(eq + 1).trim();
          if (k.isNotEmpty && v.isNotEmpty) {
            merged[k] = v;
          }
        }
      }

      final hasAuth = merged.containsKey('SAPISID') ||
          merged.containsKey('__Secure-3PAPISID');
      if (hasAuth && !_finished && mounted) {
        _finished = true;
        _cookiePollTimer?.cancel();
        final header = merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
        Navigator.of(context).pop(header);
        return true;
      }
    } catch (_) {}
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n.t('Sign in to YouTube Music', 'ورود به یوتیوب موزیک'),
        ),
        actions: [
          TextButton(
            onPressed: _tryCaptureCookies,
            child: Text(l10n.t('Done', 'انجام شد')),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isLoading) const LinearProgressIndicator(minHeight: 2),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: scheme.surfaceContainerHigh,
            child: Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.t(
                      'Optional: Sign in with Google to stop YouTube VPN 403 / bot blocks. Musify connects automatically once finished.',
                      'اختیاری: با ورود به حساب گوگل، خطای ۴۰۳ و محدودیت ربات یوتیوب روی VPN برطرف می‌شود و برنامه به‌طور خودکار متصل می‌شود.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
    );
  }
}
