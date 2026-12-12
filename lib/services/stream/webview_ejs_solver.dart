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
  Process? _desktopProcess;
  File? _desktopWorkerFile;
  Completer<void>? _initCompleter;
  bool _failedInit = false;
  int _seq = 0;
  final Map<String, Completer<String>> _pending = {};
  final Map<String, String> _tasks = {};
  final Map<String, String> _playerCache = {};
  final Map<String, String> _preprocPlayer = {};
  final Map<String, Future<void>> _prewarmFutures = {};
  final Map<String, Future<String>> _playerFetchFutures = {};
  final Map<(String, String, JSChallengeType), String> _sigCache = {};
  Future<void> _desktopWriteChain = Future<void>.value();

  static String _hashUrl(String url) {
    // Fast deterministic FNV-1a 64-bit-like hex hash for temp cache filenames.
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final code in url.codeUnits) {
      h1 = ((h1 ^ code) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 ^ (code * 31)) * 0x01000193) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static File _diskPreprocFile(String playerUrl) => File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}musify_ejs_preproc_${_hashUrl(playerUrl)}.js',
      );

  static File _diskMetaFile() => File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}musify_yt_player_meta.json',
      );

  /// Loads persisted `(playerUrl, sts)` from the previous run (< 3 days old)
  /// so cold-start YouTube playback skips the initial WatchPage/player.js wait.
  static ({String playerUrl, String sts})? loadDiskCachedPlayerMeta() {
    if (kIsWeb) return null;
    try {
      final f = _diskMetaFile();
      if (!f.existsSync()) return null;
      final stat = f.statSync();
      if (DateTime.now().difference(stat.modified) > const Duration(days: 3)) {
        return null;
      }
      final map = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final url = map['playerUrl']?.toString() ?? '';
      final sts = map['sts']?.toString() ?? '';
      if (url.isNotEmpty && sts.isNotEmpty) {
        return (playerUrl: url, sts: sts);
      }
    } catch (_) {}
    return null;
  }

  static void saveDiskCachedPlayerMeta(String playerUrl, String sts) {
    if (kIsWeb || playerUrl.isEmpty || sts.isEmpty) return;
    try {
      _diskMetaFile().writeAsString(
        jsonEncode({'playerUrl': playerUrl, 'sts': sts}),
        flush: false,
      );
    } catch (_) {}
  }

  String? _tryLoadPreprocessedFromDisk(String playerUrl) {
    if (kIsWeb) return null;
    try {
      final f = _diskPreprocFile(playerUrl);
      if (!f.existsSync()) return null;
      final stat = f.statSync();
      if (DateTime.now().difference(stat.modified) > const Duration(days: 7)) {
        return null;
      }
      final content = f.readAsStringSync();
      if (content.length > 200) {
        _preprocPlayer[playerUrl] = content;
        debugPrint(
          '[MusifyYouTube] Loaded disk-cached preprocessed player.js (${content.length}B)',
        );
        return content;
      }
    } catch (_) {}
    return null;
  }

  void _savePreprocessedToDisk(String playerUrl, String preprocessed) {
    if (kIsWeb || preprocessed.length < 200) return;
    try {
      _diskPreprocFile(playerUrl).writeAsString(preprocessed, flush: false);
    } catch (_) {}
  }

  Future<String> _fetchPlayerScriptDedup(String playerUrl) {
    final cached = _playerCache[playerUrl];
    if (cached != null) return Future<String>.value(cached);
    final inFlight = _playerFetchFutures[playerUrl];
    if (inFlight != null) return inFlight;

    final future = () async {
      final dlSw = Stopwatch()..start();
      final resp = await http
          .get(Uri.parse(playerUrl))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200 || resp.body.isEmpty) {
        throw Exception('player.js HTTP ${resp.statusCode}');
      }
      debugPrint(
        '[MusifyYouTube] Fetched player.js (${resp.body.length}B) in ${dlSw.elapsedMilliseconds}ms',
      );
      _playerCache[playerUrl] = resp.body;
      return resp.body;
    }();
    _playerFetchFutures[playerUrl] = future;
    future.whenComplete(() => _playerFetchFutures.remove(playerUrl));
    return future;
  }

  /// Pre-downloads and preprocesses [playerUrl] in the background right after app
  /// startup so even the first YouTube track solves in ~200-300ms instead of 5-9s.
  Future<void> prewarmPlayer(String playerUrl) {
    if (!isSupportedPlatform || playerUrl.isEmpty) {
      return Future<void>.value();
    }
    if (_preprocPlayer.containsKey(playerUrl) ||
        _tryLoadPreprocessedFromDisk(playerUrl) != null) {
      return _ensureReady();
    }
    final existing = _prewarmFutures[playerUrl];
    if (existing != null) return existing;

    final future = () async {
      try {
        await _ensureReady();
        final playerScript = await _fetchPlayerScriptDedup(playerUrl);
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
          final pre = data['preprocessed_player'] as String;
          _preprocPlayer[playerUrl] = pre;
          _savePreprocessedToDisk(playerUrl, pre);
          debugPrint(
            '[MusifyYouTube] Preprocessed player.js ready for fast ~250ms solves',
          );
        }
      } catch (e) {
        debugPrint('[MusifyYouTube] player.js warm-up skipped: $e');
      }
    }();
    _prewarmFutures[playerUrl] = future;
    future.whenComplete(() => _prewarmFutures.remove(playerUrl));
    return future;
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

    // If prewarm is already in-flight for this exact playerUrl, wait for it
    // instead of downloading & AST-parsing the 3MB player.js a second time!
    final inFlightPrewarm = _prewarmFutures[playerUrl];
    if (!_preprocPlayer.containsKey(playerUrl) && inFlightPrewarm != null) {
      await inFlightPrewarm.timeout(
        const Duration(seconds: 12),
        onTimeout: () {},
      );
    }

    late String playerScript;
    var isPreprocessed = false;
    final preprocHit = _preprocPlayer[playerUrl] ??
        _tryLoadPreprocessedFromDisk(playerUrl);
    if (preprocHit != null) {
      playerScript = preprocHit;
      isPreprocessed = true;
    } else {
      playerScript = await _fetchPlayerScriptDedup(playerUrl);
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
    if (data['preprocessed_player'] is String &&
        (data['preprocessed_player'] as String).isNotEmpty) {
      final pre = data['preprocessed_player'] as String;
      _preprocPlayer[playerUrl] = pre;
      _savePreprocessedToDisk(playerUrl, pre);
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
var _ejsRequire = function(name) {
  if (_ejsMods && _ejsMods[name]) return _ejsMods[name];
  throw new Error('Missing EJS module: ' + name);
};
globalThis.require = _ejsRequire;
(function(require) {
$coreJs
if (typeof jsc !== 'function' && jsc && typeof jsc.default === 'function') {
  jsc = jsc.default;
}
globalThis.jsc = jsc;
})(_ejsRequire);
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

  static bool _desktopRuntimeChecked = false;
  static String? _desktopNodePath;

  static String? _findDesktopNodePath() {
    if (_desktopRuntimeChecked) return _desktopNodePath;
    _desktopRuntimeChecked = true;
    if (kIsWeb || Platform.isAndroid || Platform.isIOS) return null;

    final candidates = <String>[
      if (Platform.isWindows) ...const [
        r'C:\Program Files\nodejs\node.exe',
        r'C:\Program Files (x86)\nodejs\node.exe',
      ],
      'node',
      'bun',
    ];
    for (final bin in candidates) {
      try {
        if (bin.contains(Platform.pathSeparator) && !File(bin).existsSync()) {
          continue;
        }
        final probe = Process.runSync(bin, const ['--version']);
        if (probe.exitCode == 0) {
          _desktopNodePath = bin;
          debugPrint('[MusifyYouTube] Desktop JS runtime detected: $bin');
          return _desktopNodePath;
        }
      } catch (_) {}
    }
    return null;
  }

  @visibleForTesting
  static bool allowDesktopInTests = false;

  static bool get _isDesktopJsPlatform =>
      !kIsWeb &&
      (allowDesktopInTests || !Platform.environment.containsKey('FLUTTER_TEST')) &&
      (Platform.isWindows || Platform.isLinux || Platform.isMacOS) &&
      _findDesktopNodePath() != null;

  static bool get isSupportedPlatform =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS || _isDesktopJsPlatform);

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
    _desktopProcess?.kill();
    _desktopProcess = null;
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

  Future<void> _ensureDesktopWorkerReady(Completer<void> completer) async {
    final nodeBin = _findDesktopNodePath();
    if (nodeBin == null) {
      throw UnsupportedError('No desktop Node.js runtime available.');
    }
    final modulesJs = await _loadEjsModules();
    final workerScript = '''
const readline = require('readline');
$modulesJs
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
process.stdout.write(JSON.stringify({ id: '__check', ok: typeof globalThis.jsc === 'function', res: String(typeof globalThis.jsc === 'function') }) + '\\n');
rl.on('line', (line) => {
  if (!line || !line.trim()) return;
  let req;
  try { req = JSON.parse(line); } catch (e) { return; }
  const id = req.id;
  try {
    let out;
    if (req.rawCode) {
      out = (0, eval)(req.rawCode);
      if (typeof out !== 'string') out = JSON.stringify(out);
    } else {
      const resObj = globalThis.jsc(req.arg);
      out = JSON.stringify(resObj);
    }
    process.stdout.write(JSON.stringify({ id, ok: true, res: out }) + '\\n');
  } catch (e) {
    process.stdout.write(JSON.stringify({ id, ok: false, err: String(e && e.message ? e.message : e) }) + '\\n');
  }
});
''';

    final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}musify_ejs_worker_$pid.js',
    );
    await file.writeAsString(workerScript);
    _desktopWorkerFile = file;

    final checkCompleter = Completer<String>();
    _pending['__check'] = checkCompleter;

    final proc = await Process.start(nodeBin, [file.path]);
    _desktopProcess = proc;
    // Drain stderr so Node warnings can never fill the 4KB Windows pipe buffer.
    unawaited(proc.stderr.drain<void>().catchError((_) {}));

    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('{')) return;
      try {
        final msg = jsonDecode(trimmed) as Map<String, dynamic>;
        final id = msg['id']?.toString() ?? '';
        final pending = _pending.remove(id);
        if (pending == null || pending.isCompleted) return;
        if (msg['ok'] == true) {
          pending.complete(msg['res']?.toString() ?? '');
        } else {
          pending.completeError(
            Exception(msg['err']?.toString() ?? 'Desktop EJS execution failed'),
          );
        }
      } catch (_) {}
    });

    unawaited(
      proc.exitCode.then((_) {
        if (_desktopProcess == proc) {
          _desktopProcess = null;
          _initCompleter = null;
        }
      }),
    );

    final ready = await checkCompleter.future.timeout(const Duration(seconds: 8));
    debugPrint('[MusifyYouTube] Desktop Node EJS solver ready (jsc=$ready)');
    completer.complete();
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

    if (_isDesktopJsPlatform) {
      try {
        await _ensureDesktopWorkerReady(completer);
        return;
      } catch (e) {
        _pending.remove('__check');
        _failedInit = true;
        if (!completer.isCompleted) completer.completeError(e);
        rethrow;
      }
    }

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

      final reqId = 'ejs_${++_seq}';
      final completer = Completer<String>();
      _pending[reqId] = completer;

      try {
        debugPrint(
          '[MusifyYouTube] EJS start req=$reqId json=${jsonArg != null} len=${jsCode.length}',
        );
        if (_isDesktopJsPlatform) {
          final proc = _desktopProcess;
          if (proc == null) {
            throw StateError('Desktop EJS worker process not running.');
          }
          final payload = jsonArg != null
              ? '{"id":${jsonEncode(reqId)},"arg":$jsonArg}\n'
              : '${jsonEncode({'id': reqId, 'rawCode': jsCode})}\n';
          // Serialize writes/flushes to Node stdin so concurrent EJS calls
          // never throw "Bad state: StreamSink is bound to a stream".
          final writeFuture = _desktopWriteChain.then((_) async {
            if (_desktopProcess != proc) {
              throw StateError('Desktop EJS worker process restarted.');
            }
            proc.stdin.write(payload);
            await proc.stdin.flush();
          });
          _desktopWriteChain = writeFuture.catchError((_) {});
          await writeFuture;
        } else {
          final ctrl = _controller;
          if (ctrl == null) {
            throw StateError('WebViewController not initialized.');
          }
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
    _desktopProcess?.kill();
    _desktopProcess = null;
    try {
      await _desktopWorkerFile?.delete();
    } catch (_) {}
    _desktopWorkerFile = null;
    await _localServer?.close(force: true);
    _localServer = null;
    _controller = null;
  }
}
