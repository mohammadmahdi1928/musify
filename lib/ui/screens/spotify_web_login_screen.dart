import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/l10n/app_strings.dart';
import '../../services/spotify/spotify_web_session_service.dart';

class WebViewSpotifyResult {
  const WebViewSpotifyResult({
    this.spDcCookie,
    this.accessToken,
    this.clientId,
    this.expiresAt,
  });

  final String? spDcCookie;
  final String? accessToken;
  final String? clientId;
  final DateTime? expiresAt;
}

class SpotifyWebLoginScreen extends StatefulWidget {
  const SpotifyWebLoginScreen({
    super.key,
    this.startWithSignUp = false,
  });

  final bool startWithSignUp;

  @override
  State<SpotifyWebLoginScreen> createState() => _SpotifyWebLoginScreenState();
}

class _SpotifyWebLoginScreenState extends State<SpotifyWebLoginScreen> {
  static const _cookieChannel = MethodChannel('ir.mmdmti.musify/cookies');
  static const _loginUrl =
      'https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F';
  static const _signUpUrl =
      'https://www.spotify.com/signup?forward_url=https%3A%2F%2Fopen.spotify.com%2F';
  // Clean Android Chrome UA (no "; wv" token and matches Android platform so
  // Spotify's reCAPTCHA / anti-fraud and Google Sign-In do not reject login).
  static const _androidChromeUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  late bool _isSignUpMode;
  Timer? _cookiePollTimer;
  bool _isLoading = true;
  bool _capturing = false;
  bool _finished = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _isSignUpMode = widget.startWithSignUp;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        !kIsWeb && Platform.isAndroid
            ? _androidChromeUa
            : SpotifyWebSessionService.desktopUserAgent,
      )
      ..addJavaScriptChannel(
        'MusifyAuth',
        onMessageReceived: (message) {
          _handleJsTokenMessage(message.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _isLoading = true);
          },
          onPageFinished: (url) async {
            if (mounted) setState(() => _isLoading = false);
            await _tryCaptureSession(currentUrl: url);
          },
        ),
      );

    unawaited(_configureAndLoad());

    if (!kIsWeb && Platform.isAndroid) {
      _cookiePollTimer = Timer.periodic(
        const Duration(milliseconds: 1400),
        (_) => _tryReadAndroidSpDc(),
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
    await _controller.loadRequest(
      Uri.parse(_isSignUpMode ? _signUpUrl : _loginUrl),
    );
  }

  void _toggleAuthMode() {
    setState(() {
      _isSignUpMode = !_isSignUpMode;
      _statusMessage = null;
    });
    _controller.loadRequest(Uri.parse(_isSignUpMode ? _signUpUrl : _loginUrl));
  }

  @override
  void dispose() {
    _cookiePollTimer?.cancel();
    super.dispose();
  }

  Future<bool> _tryReadAndroidSpDc() async {
    if (_finished || kIsWeb || !Platform.isAndroid) return false;
    try {
      for (final targetUrl in const [
        'https://open.spotify.com',
        'https://accounts.spotify.com',
      ]) {
        final rawCookies = await _cookieChannel.invokeMethod<String>(
          'getCookies',
          {'url': targetUrl},
        );
        if (rawCookies == null || rawCookies.isEmpty) continue;
        final match =
            RegExp(r'(?:^|;\s*)sp_dc=([^;\s]+)').firstMatch(rawCookies);
        if (match != null) {
          final spDc = match.group(1)!.trim();
          if (spDc.length >= 20 && !_finished && mounted) {
            _finished = true;
            _cookiePollTimer?.cancel();
            Navigator.of(context).pop(WebViewSpotifyResult(spDcCookie: spDc));
            return true;
          }
        }
      }
    } catch (_) {}
    return false;
  }

  Future<void> _tryCaptureSession({String? currentUrl}) async {
    if (_finished || _capturing) return;

    // Path 1: Native Android CookieManager (reads HttpOnly sp_dc directly,
    // even if open.spotify.com shows a browser compatibility screen).
    if (await _tryReadAndroidSpDc()) {
      return;
    }

    final url = currentUrl ?? await _controller.currentUrl() ?? '';
    if (!url.startsWith('https://open.spotify.com')) {
      return;
    }

    // Path 2: Fetch /api/token via JS channel (for iOS or fallback).
    await _attemptCaptureViaJsChannel();
  }

  Future<void> _attemptCaptureViaJsChannel() async {
    if (_capturing || _finished) return;
    _capturing = true;
    if (mounted) {
      setState(() => _statusMessage = 'Completing Spotify session...');
    }

    try {
      final serverResp = await http
          .get(Uri.https('open.spotify.com', '/api/server-time'))
          .timeout(const Duration(seconds: 8));
      final serverTimeSec = serverResp.statusCode == 200
          ? ((jsonDecode(serverResp.body) as Map)['serverTime'] as num?)
              ?.toInt()
          : null;

      final clientMs = DateTime.now().millisecondsSinceEpoch;
      final serverMs = (serverTimeSec ?? (clientMs ~/ 1000)) * 1000;

      const rawSecret = r',7/*F("rLJ2oxaKL^f+E1xvP@N';
      final secretBytes = SpotifyWebSessionService.decodeXorSecret(rawSecret);
      final totpClient =
          SpotifyWebSessionService.generateTotp(clientMs, secretBytes);
      final totpServer =
          SpotifyWebSessionService.generateTotp(serverMs, secretBytes);

      final tokenPath =
          '/api/token?reason=transport&productType=web-player&totp=$totpClient&totpServer=$totpServer&totpVer=61';

      await _controller.runJavaScript('''
        fetch("$tokenPath", { credentials: "include" })
          .then(function(res) { return res.text(); })
          .then(function(txt) { MusifyAuth.postMessage(txt); })
          .catch(function(err) { MusifyAuth.postMessage(JSON.stringify({ error: String(err) })); });
      ''');
    } catch (_) {
      if (mounted && !_finished) {
        setState(() {
          _statusMessage = 'Waiting for Spotify login to finish...';
          _capturing = false;
        });
      }
    }
  }

  void _handleJsTokenMessage(String rawText) {
    if (_finished) return;
    try {
      final data = jsonDecode(rawText) as Map<String, dynamic>;
      final token = data['accessToken']?.toString() ?? '';
      final isAnon = (data['isAnonymous'] as bool?) ?? true;
      final cid = data['clientId']?.toString() ??
          'd8a5ed958d274c2e8ee717e6a4b0971d';
      final expMs = (data['accessTokenExpirationTimestampMs'] as num?)?.toInt();

      if (token.isNotEmpty && !isAnon) {
        _finished = true;
        _cookiePollTimer?.cancel();
        if (mounted) {
          Navigator.of(context).pop(
            WebViewSpotifyResult(
              accessToken: token,
              clientId: cid,
              expiresAt: expMs != null
                  ? DateTime.fromMillisecondsSinceEpoch(expMs)
                  : DateTime.now().add(const Duration(minutes: 50)),
            ),
          );
        }
        return;
      }

      if (mounted) {
        setState(() {
          _statusMessage = 'Log in to your Spotify account above.';
          _capturing = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusMessage = 'Log in to your Spotify account above.';
          _capturing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final helperText = _statusMessage ??
        l10n.t(
          _isSignUpMode
              ? 'Create your free Spotify account below. Musify connects automatically as soon as you finish.'
              : 'Sign in with your free Spotify account below. Musify connects automatically once logged in.',
          _isSignUpMode
              ? 'حساب رایگان اسپاتیفای خود را در صفحه زیر بسازید؛ بلافاصله پس از تکمیل ثبت‌نام، برنامه به‌طور خودکار متصل می‌شود.'
              : 'وارد حساب رایگان اسپاتیفای خود شوید؛ بلافاصله پس از ورود، برنامه به‌طور خودکار متصل می‌شود.',
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isSignUpMode
              ? l10n.t('Create Spotify Account', 'ساخت حساب اسپاتیفای')
              : l10n.t('Sign in to Spotify', 'ورود به اسپاتیفای'),
        ),
        actions: [
          TextButton(
            onPressed: _toggleAuthMode,
            child: Text(
              _isSignUpMode
                  ? l10n.t('Log in', 'ورود')
                  : l10n.t('Sign up', 'ساخت حساب'),
            ),
          ),
          TextButton(
            onPressed: () => _tryCaptureSession(),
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
                  Icons.info_outline_rounded,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    helperText,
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
