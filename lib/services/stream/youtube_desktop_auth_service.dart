import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class YouTubeDesktopAuthException implements Exception {
  YouTubeDesktopAuthException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Desktop (Windows/macOS/Linux) YouTube Music sign-in helper.
/// Launches an isolated Chrome/Edge window on an ephemeral CDP port, drains
/// stdout/stderr so Windows never pipe-deadlocks, and reads YouTube cookies
/// (`SAPISID` / `__Secure-3PAPISID`) automatically once login lands on
/// `music.youtube.com`.
class YouTubeDesktopAuthService {
  YouTubeDesktopAuthService({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  static const _loginUrl =
      'https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F';

  static final _sapisidRegex = RegExp(
    r'(?:^|;\s*)(?:SAPISID|__Secure-3PAPISID)=([^;\s]+)',
  );

  final http.Client _http;
  Process? _activeProcess;
  bool _cancelled = false;

  static bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  /// Cleans and validates a manually pasted YouTube `Cookie` header.
  /// Returns `null` if required YouTube auth cookies (`SAPISID` or
  /// `__Secure-3PAPISID`) are missing.
  static String? normalizeManualCookieInput(String raw) {
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.toLowerCase().startsWith('cookie:')) {
      cleaned = cleaned.substring('cookie:'.length).trim();
    }
    cleaned = cleaned.replaceAll(RegExp(r'[\r\n]+'), '; ');
    if (!_sapisidRegex.hasMatch(cleaned)) {
      return null;
    }
    return cleaned;
  }

  void cancel() {
    _cancelled = true;
    try {
      _activeProcess?.kill();
    } catch (_) {}
  }

  Future<String> signInWithDesktopBrowser({
    Duration timeout = const Duration(minutes: 4),
    void Function()? onBrowserLaunched,
  }) async {
    if (!isSupported) {
      throw YouTubeDesktopAuthException(
        'Desktop browser sign-in is only available on Windows, macOS, and Linux.',
      );
    }

    _cancelled = false;
    final browserPath = _findChromiumBinary();
    if (browserPath == null) {
      throw YouTubeDesktopAuthException(
        'Chrome or Microsoft Edge was not found. Please install Chrome/Edge or paste YouTube cookies manually below.',
      );
    }

    final probeSocket =
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final debugPort = probeSocket.port;
    await probeSocket.close();

    final tempProfileDir =
        await Directory.systemTemp.createTemp('musify_yt_auth_');
    Process? process;

    try {
      process = await Process.start(
        browserPath,
        [
          '--remote-debugging-port=$debugPort',
          '--user-data-dir=${tempProfileDir.path}',
          '--no-first-run',
          '--no-default-browser-check',
          '--disable-sync',
          '--disable-extensions',
          '--disable-blink-features=AutomationControlled',
          '--window-size=540,760',
          '--new-window',
          _loginUrl,
        ],
      );
      _activeProcess = process;

      // Drain stdout/stderr immediately so Windows 4KB pipe buffers never
      // deadlock Chromium into a frozen blank window.
      unawaited(process.stdout.drain<void>().catchError((_) {}));
      unawaited(process.stderr.drain<void>().catchError((_) {}));
      onBrowserLaunched?.call();

      final deadline = DateTime.now().add(timeout);
      String? capturedHeader;

      while (!_cancelled && DateTime.now().isBefore(deadline)) {
        if (await _hasProcessExited(process)) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 1000));
        if (_cancelled) break;

        capturedHeader = await _tryReadYouTubeCookiesFromCdp(debugPort);
        if (capturedHeader != null && capturedHeader.isNotEmpty) {
          break;
        }
      }

      if (_cancelled) {
        throw YouTubeDesktopAuthException('Sign-in cancelled.');
      }
      if (capturedHeader == null || capturedHeader.isEmpty) {
        throw YouTubeDesktopAuthException(
          'Browser closed before YouTube Music sign-in finished. Try again or paste cookies manually below.',
        );
      }

      return capturedHeader;
    } finally {
      _activeProcess = null;
      try {
        process?.kill();
      } catch (_) {}
      try {
        if (await tempProfileDir.exists()) {
          await tempProfileDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  Future<bool> _hasProcessExited(Process process) async {
    try {
      await process.exitCode.timeout(const Duration(milliseconds: 20));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  String? _findChromiumBinary() {
    if (Platform.isWindows) {
      final candidates = [
        r'C:\Program Files\Google\Chrome\Application\chrome.exe',
        r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',
        '${Platform.environment['LOCALAPPDATA'] ?? ''}\\Google\\Chrome\\Application\\chrome.exe',
        r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
        r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
      ];
      for (final path in candidates) {
        if (path.isNotEmpty && File(path).existsSync()) {
          return path;
        }
      }
    } else if (Platform.isMacOS) {
      const candidates = [
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) return path;
      }
    } else if (Platform.isLinux) {
      const candidates = [
        '/usr/bin/google-chrome',
        '/usr/bin/chromium',
        '/usr/bin/chromium-browser',
        '/usr/bin/microsoft-edge',
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) return path;
      }
    }
    return null;
  }

  Future<String?> _tryReadYouTubeCookiesFromCdp(int port) async {
    try {
      final resp = await _http
          .get(Uri.parse('http://127.0.0.1:$port/json'))
          .timeout(const Duration(seconds: 2));
      if (resp.statusCode != 200) return null;
      final targets = jsonDecode(resp.body) as List;

      // Wait until the browser has actually navigated onto music.youtube.com
      // or youtube.com after Google login so all YouTube session cookies exist.
      String? wsUrl;
      for (final t in targets) {
        if (t is Map<String, dynamic>) {
          final url = t['url']?.toString() ?? '';
          if (url.contains('music.youtube.com') ||
              url.contains('www.youtube.com')) {
            wsUrl = t['webSocketDebuggerUrl']?.toString();
            if (wsUrl != null && wsUrl.isNotEmpty) break;
          }
        }
      }
      if (wsUrl == null || wsUrl.isEmpty) return null;

      final ws = await WebSocket.connect(wsUrl).timeout(
        const Duration(seconds: 3),
      );
      try {
        ws.add(jsonEncode({'id': 1, 'method': 'Network.getAllCookies'}));
        await for (final msg in ws.timeout(const Duration(seconds: 3))) {
          final decoded = jsonDecode(msg.toString()) as Map<String, dynamic>;
          if (decoded['id'] == 1) {
            final cookies =
                ((decoded['result'] as Map?)?['cookies'] as List?) ?? const [];
            final ytCookies = <String, String>{};
            for (final c in cookies) {
              if (c is Map<String, dynamic>) {
                final domain = c['domain']?.toString() ?? '';
                final name = c['name']?.toString() ?? '';
                final value = c['value']?.toString() ?? '';
                if (domain.contains('youtube.com') &&
                    name.isNotEmpty &&
                    value.isNotEmpty) {
                  ytCookies[name] = value;
                }
              }
            }
            final hasAuth = ytCookies.containsKey('SAPISID') ||
                ytCookies.containsKey('__Secure-3PAPISID');
            if (hasAuth) {
              return ytCookies.entries
                  .map((e) => '${e.key}=${e.value}')
                  .join('; ');
            }
            break;
          }
        }
      } finally {
        await ws.close();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  void dispose() {
    cancel();
    _http.close();
  }
}
