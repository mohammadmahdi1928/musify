import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
// ignore: implementation_imports
import 'package:youtube_explode_dart/src/reverse_engineering/challenges/ejs/base_ejs_solver.dart';
// ignore: implementation_imports
import 'package:youtube_explode_dart/src/reverse_engineering/challenges/ejs/ejs.dart';
// ignore: implementation_imports
import 'package:youtube_explode_dart/src/reverse_engineering/challenges/js_challenge.dart';

/// Runs YouTube's EJS (`n` + `sig`) challenge solver inside a headless
/// [WebViewController] hosted on a local `127.0.0.1` loopback HTTP origin so
/// Chromium Trusted Types CSP (`youtube.com`) and `eval()` restrictions never trigger.
class WebViewEJSSolver extends BaseEJSSolver {
  WebViewEJSSolver._();

  static final WebViewEJSSolver instance = WebViewEJSSolver._();

  WebViewController? _controller;
  HttpServer? _localServer;
  Completer<void>? _initCompleter;
  bool _failedInit = false;
  int _seq = 0;
  final Map<String, Completer<String>> _pending = {};
  final Map<String, String> _tasks = {};
  final Map<String, String> _playerCache = {};
  final Map<String, String> _preprocPlayer = {};
  final Set<String> _prewarmingPlayers = {};
  final Map<(String, String, JSChallengeType), String> _sigCache = {};

  /// Pre-downloads and preprocesses [playerUrl] in the background right after app
  /// startup so even the first YouTube track solves in ~300ms instead of 5-9s.
  Future<void> prewarmPlayer(String playerUrl) async {
    if (!isSupportedPlatform ||
        playerUrl.isEmpty ||
        _preprocPlayer.containsKey(playerUrl) ||
        !_prewarmingPlayers.add(playerUrl)) {
      return;
    }
    try {
      await _ensureReady();
      String playerScript;
      if (_playerCache.containsKey(playerUrl)) {
        playerScript = _playerCache[playerUrl]!;
      } else {
        final dlSw = Stopwatch()..start();
        final resp = await http
            .get(Uri.parse(playerUrl))
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode != 200 || resp.body.isEmpty) return;
        debugPrint(
          '[MusifyYouTube] Pre-warmed player.js (${resp.body.length}B) in ${dlSw.elapsedMilliseconds}ms',
        );
        playerScript = _playerCache[playerUrl] = resp.body;
      }
      final jsCall = EJSBuilder.buildJSCall(
        playerScript,
        const {
          JSChallengeType.n: ['musify_warmup'],
        },
        isPreprocessed: false,
      );
      final resultJson = await executeJavaScript(jsCall);
      final data = jsonDecode(resultJson) as Map<String, dynamic>;
      if (data['preprocessed_player'] is String &&
          (data['preprocessed_player'] as String).isNotEmpty) {
        _preprocPlayer[playerUrl] = data['preprocessed_player'] as String;
        debugPrint('[MusifyYouTube] Preprocessed player.js ready for fast ~300ms solves');
      }
    } catch (e) {
      debugPrint('[MusifyYouTube] player.js warm-up skipped: $e');
    } finally {
      _prewarmingPlayers.remove(playerUrl);
    }
  }

  @override
  Future<Map<String, String?>> solveBulk(
    String playerUrl,
    Map<JSChallengeType, List<String>> requests,
  ) async {
    final uncachedRequests = <JSChallengeType, List<String>>{};
    final cachedResults = <String, String?>{};

    for (final entry in requests.entries) {
      final type = entry.key;
      final uncached = <String>[];
      for (final challenge in entry.value) {
        final key = (playerUrl, challenge, type);
        if (_sigCache.containsKey(key)) {
          cachedResults[challenge] = _sigCache[key]!;
        } else {
          uncached.add(challenge);
        }
      }
      if (uncached.isNotEmpty) {
        uncachedRequests[type] = uncached;
      }
    }

    if (uncachedRequests.isEmpty) {
      return cachedResults;
    }

    late String playerScript;
    var isPreprocessed = false;
    if (_preprocPlayer.containsKey(playerUrl)) {
      playerScript = _preprocPlayer[playerUrl]!;
      isPreprocessed = true;
    } else if (_playerCache.containsKey(playerUrl)) {
      playerScript = _playerCache[playerUrl]!;
    } else {
      final dlSw = Stopwatch()..start();
      final resp = await http
          .get(Uri.parse(playerUrl))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200 || resp.body.isEmpty) {
        throw Exception('player.js HTTP ${resp.statusCode}');
      }
      debugPrint(
        '[MusifyYouTube] Fetched player.js (${resp.body.length}B) in ${dlSw.elapsedMilliseconds}ms',
      );
      playerScript = _playerCache[playerUrl] = resp.body;
    }

    final jsCall = EJSBuilder.buildJSCall(
      playerScript,
      uncachedRequests,
      isPreprocessed: isPreprocessed,
    );
    final resultJson = await executeJavaScript(jsCall);
    final data = jsonDecode(resultJson) as Map<String, dynamic>;

    if (data['type'] != 'result') {
      throw Exception('Unexpected response type: ${data['type']}');
    }
    if (data['preprocessed_player'] != null) {
      _preprocPlayer[playerUrl] = data['preprocessed_player'] as String;
    }

    final responses = data['responses'] as List;
    String? lastItemError;
    var solvedCount = 0;
    for (final response in responses) {
      if (response is! Map || response['type'] != 'result') {
        lastItemError =
            response is Map ? '${response['type']}: ${response['error'] ?? ''}' : '$response';
        debugPrint('[MusifyYouTube] EJS item error: $lastItemError');
        continue;
      }
      final responseData = response['data'] as Map<String, dynamic>;
      for (final entry in responseData.entries) {
        final challenge = entry.key;
        final decoded = entry.value as String?;
        JSChallengeType? challengeType;
        for (final typeEntry in uncachedRequests.entries) {
          if (typeEntry.value.contains(challenge)) {
            challengeType = typeEntry.key;
            break;
          }
        }
        if (challengeType != null) {
          final key = (playerUrl, challenge, challengeType);
          if (decoded != null) {
            _sigCache[key] = decoded;
            cachedResults[challenge] = decoded;
            solvedCount++;
          } else {
            cachedResults[challenge] = null;
          }
        }
      }
    }
    if (solvedCount == 0 && lastItemError != null) {
      throw Exception('Unexpected item response type: $lastItemError');
    }
    return cachedResults;
  }

  static String _wrapEjs090(String libJs, String coreJs) => '''
$libJs
var _ejsMods = (lib && lib.lib) || (lib && lib.default) || lib;
Object.assign(globalThis, _ejsMods);
globalThis.require = function(name) {
  if (_ejsMods && _ejsMods[name]) return _ejsMods[name];
  throw new Error('Missing EJS module: ' + name);
};
$coreJs
if (typeof jsc !== 'function' && jsc && typeof jsc.default === 'function') {
  jsc = jsc.default;
}
''';

  static Future<String> _loadEjsModules() async {
    // 1. Load bundled offline yt-dlp/ejs 0.9.0 assets (~150KB) in <20ms with zero
    // GitHub timeout risk so modern 2.97MB YouTube player.js scripts always solve.
    try {
      final bundled = await Future.wait([
        rootBundle.loadString('assets/ejs/yt.solver.lib.min.js'),
        rootBundle.loadString('assets/ejs/yt.solver.core.min.js'),
      ]);
      if (bundled[0].isNotEmpty && bundled[1].isNotEmpty) {
        debugPrint('[MusifyYouTube] Loaded bundled offline yt-dlp/ejs 0.9.0 solver');
        return _wrapEjs090(bundled[0], bundled[1]);
      }
    } catch (e) {
      debugPrint('[MusifyYouTube] Bundled ejs 0.9.0 asset load failed: $e');
    }

    // 2. Fallback: fetch yt-dlp/ejs 0.9.0 from GitHub releases.
    const libUrl =
        'https://github.com/yt-dlp/ejs/releases/download/0.9.0/yt.solver.lib.min.js';
    const coreUrl =
        'https://github.com/yt-dlp/ejs/releases/download/0.9.0/yt.solver.core.min.js';
    try {
      final results = await Future.wait([
        http.get(Uri.parse(libUrl)).timeout(const Duration(seconds: 12)),
        http.get(Uri.parse(coreUrl)).timeout(const Duration(seconds: 12)),
      ]);
      if (results[0].statusCode == 200 &&
          results[0].body.isNotEmpty &&
          results[1].statusCode == 200 &&
          results[1].body.isNotEmpty) {
        debugPrint('[MusifyYouTube] Loaded remote yt-dlp/ejs 0.9.0 solver modules');
        return _wrapEjs090(results[0].body, results[1].body);
      }
    } catch (e) {
      debugPrint('[MusifyYouTube] yt-dlp/ejs 0.9.0 fetch failed, falling back to bundled 0.8.0: $e');
    }
    return EJSBuilder.getJSModules().timeout(const Duration(seconds: 12));
  }

  static bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  void warmUp() {
    if (!isSupportedPlatform || _initCompleter != null) return;
    unawaited(_ensureReady().catchError((_) {}));
  }

  Future<void> _resetSolver() async {
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('WebViewEJSSolver reset'));
      }
    }
    _pending.clear();
    _tasks.clear();
    _controller = null;
    _initCompleter = null;
    _failedInit = false;
    final oldServer = _localServer;
    _localServer = null;
    if (oldServer != null) {
      try {
        await oldServer.close(force: true);
      } catch (_) {}
    }
  }

  Future<void> _ensureReady() async {
    if (_failedInit) {
      throw StateError('WebViewEJSSolver previously failed initialization.');
    }
    if (_initCompleter != null) {
      return _initCompleter!.future;
    }

    final completer = Completer<void>();
    _initCompleter = completer;

    try {
      final modulesJs = await _loadEjsModules();

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _localServer = server;

      const htmlBody = '''<!DOCTYPE html>
<html>
<head><meta charset="utf-8"></head>
<body>
<script>
(function() {
  var worker = new Worker('/ejs-worker.js');
  worker.onmessage = function(ev) {
    var d = ev.data || {};
    if (d.type === '__worker_ready') {
      MusifyEjs.postMessage(JSON.stringify({id: '__check', ok: !!d.ok, res: String(!!d.ok), err: 'worker jsc missing'}));
      return;
    }
    MusifyEjs.postMessage(JSON.stringify(d));
  };
  worker.onerror = function(err) {
    MusifyEjs.postMessage(JSON.stringify({id: '__check', ok: false, res: 'false', err: String(err && err.message ? err.message : err)}));
  };
  globalThis.__runEjsTask = function(reqId) {
    worker.postMessage({id: reqId});
  };
})();
</script>
</body>
</html>''';

      const workerJs = '''
importScripts('/ejs.js');
const _jsc = globalThis.jsc;
self.postMessage({type: '__worker_ready', ok: (typeof _jsc === 'function')});
self.onmessage = async function(ev) {
  const data = ev.data || {};
  const id = data.id;
  try {
    if (typeof _jsc !== 'function') {
      self.postMessage({id: id, ok: false, err: 'ReferenceError: jsc is not defined'});
      return;
    }
    const resp = await fetch('/task/' + encodeURIComponent(id));
    if (!resp.ok) {
      throw new Error('Task fetch HTTP ' + resp.status);
    }
    const arg = await resp.json();
    const out = JSON.stringify(_jsc(arg));
    self.postMessage({id: id, ok: true, res: out});
  } catch (e) {
    self.postMessage({id: id, ok: false, err: String(e)});
  }
};
''';

      final jsPayload = '$modulesJs\nglobalThis.jsc = jsc;';
      unawaited(_serveSolverAssets(server, htmlBody, workerJs, jsPayload));

      final checkCompleter = Completer<String>();
      _pending['__check'] = checkCompleter;

      final pageFinished = Completer<void>();
      final allowedPrefix = 'http://127.0.0.1:${server.port}/';
      final ctrl = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..addJavaScriptChannel(
          'MusifyEjs',
          onMessageReceived: (msg) {
            try {
              final data = jsonDecode(msg.message) as Map<String, dynamic>;
              final id = data['id']?.toString();
              final pending = id == null ? null : _pending.remove(id);
              if (pending == null || pending.isCompleted) return;
              if (data['ok'] == true) {
                pending.complete((data['res'] ?? '').toString());
              } else {
                pending.completeError(
                  Exception(data['err']?.toString() ?? 'EJS eval failed'),
                );
              }
            } catch (e) {
              debugPrint('[MusifyYouTube] WebViewEJS channel parse error: $e');
            }
          },
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              return request.url.startsWith(allowedPrefix)
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            },
            onPageFinished: (_) {
              if (!pageFinished.isCompleted) pageFinished.complete();
            },
          ),
        );

      await ctrl.loadRequest(
        Uri.parse('http://127.0.0.1:${server.port}/solver.html'),
      );
      await pageFinished.future.timeout(const Duration(seconds: 8));
      final ready = await checkCompleter.future.timeout(const Duration(seconds: 8));
      debugPrint('[MusifyYouTube] WebViewEJSSolver ready on loopback worker (jsc=$ready)');

      _controller = ctrl;
      completer.complete();
    } catch (e) {
      _pending.remove('__check');
      _failedInit = true;
      if (!completer.isCompleted) {
        completer.completeError(e);
      }
      rethrow;
    }
  }

  Future<void> _serveSolverAssets(
    HttpServer server,
    String htmlBody,
    String workerJs,
    String jsPayload,
  ) async {
    await for (final req in server) {
      final res = req.response;
      final path = req.uri.path;
      if (path == '/ejs.js') {
        res.headers.contentType =
            ContentType('application', 'javascript', charset: 'utf-8');
        res.write(jsPayload);
      } else if (path == '/ejs-worker.js') {
        res.headers.contentType =
            ContentType('application', 'javascript', charset: 'utf-8');
        res.write(workerJs);
      } else if (path.startsWith('/task/')) {
        final taskId = Uri.decodeComponent(path.substring(6));
        final jsonArg = _tasks.remove(taskId);
        if (jsonArg == null) {
          res.statusCode = HttpStatus.notFound;
        } else {
          res.headers.contentType = ContentType.json;
          res.write(jsonArg);
        }
      } else {
        res.headers.contentType = ContentType.html;
        res.write(htmlBody);
      }
      await res.close();
    }
  }

  @override
  Future<String> executeJavaScript(String jsCode) async {
    if (!isSupportedPlatform) {
      throw UnsupportedError('WebViewEJSSolver requires Android or iOS.');
    }

    const prefix = 'JSON.stringify(jsc(';
    const suffix = '))';
    final jsonArg = (jsCode.startsWith(prefix) && jsCode.endsWith(suffix))
        ? jsCode.substring(prefix.length, jsCode.length - suffix.length)
        : null;

    for (var attempt = 0; attempt < 2; attempt++) {
      final sw = Stopwatch()..start();
      await _ensureReady();
      final ctrl = _controller;
      if (ctrl == null) {
        throw StateError('WebViewController not initialized.');
      }

      final reqId = 'ejs_${++_seq}';
      final completer = Completer<String>();
      _pending[reqId] = completer;

      try {
        debugPrint(
          '[MusifyYouTube] EJS start req=$reqId json=${jsonArg != null} len=${jsCode.length}',
        );
        if (jsonArg != null) {
          _tasks[reqId] = jsonArg;
          await ctrl.runJavaScript('globalThis.__runEjsTask("$reqId");');
        } else {
          final wrapped = '''
(function() {
  try {
    var out = $jsCode;
    MusifyEjs.postMessage(JSON.stringify({id: "$reqId", ok: true, res: out}));
  } catch (e) {
    MusifyEjs.postMessage(JSON.stringify({id: "$reqId", ok: false, err: String(e)}));
  }
})();
''';
          await ctrl.runJavaScript(wrapped);
        }
        final res = await completer.future.timeout(const Duration(seconds: 22));
        debugPrint(
          '[MusifyYouTube] EJS done req=$reqId in ${sw.elapsedMilliseconds}ms (outLen=${res.length})',
        );
        if (res.length < 300) {
          debugPrint('[MusifyYouTube] EJS out req=$reqId: $res');
        }
        return res;
      } catch (e) {
        _pending.remove(reqId);
        _tasks.remove(reqId);
        debugPrint(
          '[MusifyYouTube] EJS error req=$reqId after ${sw.elapsedMilliseconds}ms: $e',
        );
        final msg = e.toString();
        if (attempt == 0 &&
            (msg.contains('not defined') ||
                msg.contains('TimeoutException') ||
                msg.contains('HTTP 404'))) {
          debugPrint('[MusifyYouTube] Resetting WebViewEJSSolver after error: $e');
          await _resetSolver();
          continue;
        }
        rethrow;
      }
    }
    throw StateError('WebViewEJSSolver exhausted retries');
  }

  @override
  void dispose() {
    // Keep singleton solver alive across provider recreations; clean pending only.
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('WebViewEJSSolver disposed'));
      }
    }
    _pending.clear();
  }

  Future<void> shutdown() async {
    dispose();
    await _localServer?.close(force: true);
    _localServer = null;
    _controller = null;
  }
}
