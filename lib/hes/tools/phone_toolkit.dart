import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../phone_agent/services/app_launcher_service.dart';
import '../../phone_agent/services/navigator.dart';
import '../../phone_agent/services/screen_automation_service.dart';
import 'self_debugger.dart';

/// What the toolkit can do on the phone. [HesPhoneOps] is the real one; tests pass a fake.
abstract class PhoneOps {
  Future<Map<String, Object?>> screen();
  Future<Map<String, Object?>> tap({int? index, String? text, double? x, double? y});
  Future<Map<String, Object?>> type(String text, {int? index});
  Future<Map<String, Object?>> swipe({String? direction, double? x1, double? y1, double? x2, double? y2});
  Future<Map<String, Object?>> key(String key);
  Future<Map<String, Object?>> openApp(String name);
  Future<Map<String, Object?>> screenshot();
  Future<Map<String, Object?>> task(String goal);
}

/// The HES phone toolkit: a small HTTP API on the phone that the HES Android toolkit MCP
/// (tools/android-toolkit/android_toolkit_mcp.py) talks to, from Termux on the phone or from the laptop over
/// Tailscale. Agent CLIs (Claude Code, Gemini CLI, Codex) and Assimilis drive the phone through it.
///
/// Safety: off by default; loopback only unless "over Tailscale / Wi-Fi" is on (then only private and Tailscale
/// addresses); a bearer token kept in secure storage; every action goes through AUTO MODE's "Call tools" gate and
/// lands in the action log; the kill switch refuses everything; money and deleting still hit the native Allow card.
class PhoneToolkit {
  PhoneToolkit._();
  static final PhoneToolkit instance = PhoneToolkit._();

  static const port = 8765;
  static const _kOn = 'hes_toolkit_on';
  static const _kLan = 'hes_toolkit_lan';
  static const _kToken = 'hes_toolkit_token';
  static const _secure = FlutterSecureStorage();
  static const maxBody = 64 * 1024;
  static const actions = {'tap', 'type', 'swipe', 'key', 'open_app', 'task'};
  static const reads = {'screen', 'screenshot'};

  HttpServer? _server;
  PhoneOps? ops;
  String _token = '';
  DateTime? _pairUntil;

  /// Runs an action under AUTO MODE (set by HesController to `guarded('tools', ...)`).
  Future<String> Function(String what, Future<String> Function() run)? gate;

  /// True while the kill switch is on (set by HesController).
  bool Function() killed = () => false;

  /// The HES core, for agents (set by HesController): [coreState] is the player's System as text; [coreAct] runs one
  /// HES action (the same `BrainAction` JSON the brain answers in, through the same checks) and says what happened.
  Future<String> Function()? coreState;
  Future<String> Function(Map<String, dynamic> action)? coreAct;
  /// Artemis / HES extended MCP hooks (set by HesController).
  Future<Map<String, Object?>> Function()? ocrScreen;
  Future<String> Function(String idOrName, Map<String, String> vars)? runScript;
  Future<List<Map<String, Object?>>> Function(String query, int limit)? memoryQuery;
  Future<String> Function(Map<String, dynamic> spec)? showOverlay;
  Future<Map<String, Object?>> Function()? composioAccounts;
  Future<Map<String, Object?>> Function(String query, String toolkit, int limit)? composioSearch;
  Future<Map<String, Object?>> Function(String slug, Map<String, dynamic> args)? composioExecute;
  Future<Map<String, Object?>> Function(String query, String engine, String? location, int limit)? serpSearch;

  bool _externalRunning = false;
  bool get running => _server != null || _externalRunning;
  bool get lan => _server != null && _server!.address.address == InternetAddress.anyIPv4.address;

  static Future<bool> wantedOn() async => (await SharedPreferences.getInstance()).getBool(_kOn) ?? false;
  static Future<bool> wantedLan() async => (await SharedPreferences.getInstance()).getBool(_kLan) ?? false;

  Future<String> token() async {
    if (_token.isNotEmpty) return _token;
    var t = await _secure.read(key: _kToken) ?? '';
    if (t.length < 32) {
      final r = Random.secure();
      t = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await _secure.write(key: _kToken, value: t);
    }
    return _token = t;
  }

  /// A new token: every paired CLI and laptop must pair again.
  Future<void> rotateToken() async {
    _token = '';
    await _secure.delete(key: _kToken);
    await token();
  }

  /// Probes whether an already-running HES toolkit server is healthy on 127.0.0.1:[port].
  Future<bool> probeHealthy() async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await c.getUrl(Uri.parse('http://127.0.0.1:$port/v1/ping'));
      final res = await req.close().timeout(const Duration(seconds: 2));
      if (res.statusCode != 200) return false;
      final body = await utf8.decoder.bind(res).join();
      final j = jsonDecode(body);
      return j is Map && j['ok'] == true && j['app'] == 'hes';
    } catch (_) {
      return false;
    } finally {
      c.close(force: true);
    }
  }

  /// Start (or restart) the server. Remembers the choice for the next launch.
  Future<String> start({bool? overLan}) async {
    final p = await SharedPreferences.getInstance();
    final wantLan = overLan ?? p.getBool(_kLan) ?? false;
    await p.setBool(_kOn, true);
    await p.setBool(_kLan, wantLan);
    await stop(remember: false);
    await token();
    try {
      _server = await HttpServer.bind(wantLan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4, port);
      _externalRunning = false;
    } on SocketException catch (e) {
      if (await probeHealthy()) {
        _externalRunning = true;
        return 'Phone toolkit already active on 127.0.0.1:$port.';
      }
      return 'The phone toolkit could not start on port $port: $e';
    } catch (e) {
      return 'The phone toolkit could not start on port $port: $e';
    }
    _server!.listen(_serve, onError: (_) {});
    return 'Phone toolkit on at ${wantLan ? 'this phone\'s Wi-Fi / Tailscale address' : '127.0.0.1'}:$port.';
  }

  Future<void> stop({bool remember = true}) async {
    if (remember) await (await SharedPreferences.getInstance()).setBool(_kOn, false);
    await _server?.close(force: true);
    _server = null;
    _externalRunning = false;
  }

  /// Opens a 2-minute window in which Termux on this phone can fetch the token once (setup.sh calls /pair).
  void openPairing() => _pairUntil = DateTime.now().add(const Duration(minutes: 2));
  bool get pairing => _pairUntil != null && DateTime.now().isBefore(_pairUntil!);

  /// Loopback always; with LAN on, also private Wi-Fi ranges and Tailscale (100.64.0.0/10).
  static bool allowedPeer(InternetAddress a, {required bool lan}) {
    if (a.isLoopback) return true;
    if (!lan || a.type != InternetAddressType.IPv4) return false;
    final b = a.rawAddress;
    return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }

  static bool sameToken(String a, String b) {
    if (a.length != b.length || a.isEmpty) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return d == 0;
  }

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    Future<void> send(int status, Object body) async {
      res.statusCode = status;
      if (body is String) {
        res.headers.contentType = ContentType.text;
        res.write(body);
      } else {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(body));
      }
      await res.close();
    }

    try {
      final peer = req.connectionInfo?.remoteAddress;
      if (peer == null || !allowedPeer(peer, lan: lan)) return await send(403, {'ok': false, 'error': 'not allowed from this address'});
      final path = req.uri.path;
      if (path == '/v1/ping') return await send(200, {'ok': true, 'app': 'hes'});
      if (path == '/pair') {
        if (!peer.isLoopback || !pairing) return await send(403, 'Pairing is closed: in HES tap SET UP TERMUX, then run the script within 2 minutes.');
        _pairUntil = null; // one use
        return await send(200, await token());
      }
      final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
      if (!sameToken(auth.replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), ''), await token())) {
        return await send(401, {'ok': false, 'error': 'wrong or missing token: pair again (HES → System → Agent CLIs)'});
      }
      if (req.method != 'POST' || !path.startsWith('/v1/')) return await send(404, {'ok': false, 'error': 'POST /v1/<tool>'});
      final bytes = <int>[];
      await for (final chunk in req) {
        bytes.addAll(chunk);
        if (bytes.length > maxBody) return await send(413, {'ok': false, 'error': 'too large'});
      }
      Map<String, dynamic> body = {};
      if (bytes.isNotEmpty) {
        final j = jsonDecode(utf8.decode(bytes));
        if (j is Map) body = j.cast<String, dynamic>();
      }
      final out = await handle(path.substring(4), body);
      return await send(out.$1, out.$2);
    } catch (e) {
      try {
        await send(500, {'ok': false, 'error': '$e'});
      } catch (_) {}
    }
  }

  /// One toolkit call (after the token check): reads run as is; actions go through the AUTO MODE gate.
  Future<(int, Map<String, Object?>)> handle(String tool, Map<String, dynamic> a) async {
    final o = ops;
    if (o == null) return (503, <String, Object?>{'ok': false, 'error': 'HES is still starting'});
    if (killed()) return (423, <String, Object?>{'ok': false, 'error': 'The HES kill switch is on: no agent may act on this phone.'});
    double? n(String k) => (a[k] as num?)?.toDouble();
    int? i(String k) => (a[k] as num?)?.toInt();
    if (reads.contains(tool)) return (200, tool == 'screen' ? await o.screen() : await o.screenshot());
    if (tool == 'core_state') {
      final f = coreState;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'The HES core is still starting'});
      return (200, <String, Object?>{'ok': true, 'text': await f()});
    }
    if (tool == 'core_action') {
      final f = coreAct;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'The HES core is still starting'});
      final act = a['action'] is Map ? (a['action'] as Map).cast<String, dynamic>() : a;
      if ('${act['type'] ?? ''}'.isEmpty) return (400, <String, Object?>{'ok': false, 'error': 'Give an action: {"type": "...", ...}'});
      try {
        return (200, <String, Object?>{'ok': true, 'result': await f(act)});
      } catch (e) {
        return (200, <String, Object?>{'ok': false, 'error': '$e'.replaceFirst('Exception: ', '')});
      }
    }
    if (tool == 'ocr_screen') {
      final f = ocrScreen;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'Screen OCR is not wired yet'});
      return (200, await f());
    }
    if (tool == 'memory_query') {
      final f = memoryQuery;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'HES memory is still starting'});
      final hits = await f('${a['query'] ?? ''}', (a['limit'] as num?)?.toInt() ?? 10);
      return (200, <String, Object?>{'ok': true, 'hits': hits, 'text': hits.map((h) => '[${h['kind']}] ${h['text']}').join('\n')});
    }
    if (tool == 'run_script') {
      final f = runScript;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'Script runner is still starting'});
      final name = '${a['script'] ?? a['name'] ?? a['id'] ?? ''}'.trim();
      if (name.isEmpty) return (400, <String, Object?>{'ok': false, 'error': 'Provide script name or id'});
      final vars = <String, String>{
        for (final e in ((a['vars'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}',
      };
      var resText = 'not run';
      final g = gate;
      if (g != null) {
        await g('Agent CLI: run script $name', () async => resText = await f(name, vars));
      } else {
        resText = await f(name, vars);
      }
      return (200, <String, Object?>{'ok': true, 'result': resText});
    }
    if (tool == 'show_overlay') {
      final f = showOverlay;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'Overlay engine is still starting'});
      return (200, <String, Object?>{'ok': true, 'result': await f(a)});
    }
    if (tool == 'diagnose') {
      final report = await SelfDebugger.instance.diagnose(includeLogcat: a['logcat'] != false);
      return (200, <String, Object?>{'ok': true, 'text': report, 'errors': SelfDebugger.instance.entries.take(20).toList()});
    }
    if (tool == 'composio_accounts') {
      final f = composioAccounts;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'Composio is not wired yet'});
      return (200, await f());
    }
    if (tool == 'composio_search_tools') {
      final f = composioSearch;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'Composio is not wired yet'});
      final q = '${a['query'] ?? a['q'] ?? ''}'.trim();
      final tk = '${a['toolkit'] ?? a['toolkit_slug'] ?? ''}'.trim();
      final limit = (a['limit'] as num?)?.toInt() ?? 12;
      return (200, await f(q, tk, limit));
    }
    if (tool == 'composio_execute') {
      final f = composioExecute;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'Composio is not wired yet'});
      final slug = '${a['slug'] ?? a['tool'] ?? ''}'.trim().toUpperCase();
      if (slug.isEmpty) return (400, <String, Object?>{'ok': false, 'error': 'Provide a Composio tool slug (call composio_search_tools first).'});
      final args = a['args'] is Map
          ? (a['args'] as Map).cast<String, dynamic>()
          : a['arguments'] is Map
              ? (a['arguments'] as Map).cast<String, dynamic>()
              : <String, dynamic>{};
      return (200, await f(slug, args));
    }
    if (tool == 'serp_search') {
      final f = serpSearch;
      if (f == null) return (503, <String, Object?>{'ok': false, 'error': 'SerpApi search is not wired yet'});
      final q = '${a['query'] ?? a['q'] ?? ''}'.trim();
      if (q.isEmpty) return (400, <String, Object?>{'ok': false, 'error': 'Provide a search query.'});
      final engine = '${a['engine'] ?? 'google'}'.trim();
      final loc = '${a['location'] ?? ''}'.trim();
      final limit = (a['limit'] as num?)?.toInt() ?? 8;
      return (200, await f(q, engine, loc.isEmpty ? null : loc, limit));
    }
    if (!actions.contains(tool)) return (404, <String, Object?>{'ok': false, 'error': 'unknown tool $tool'});
    final what = switch (tool) {
      'tap' => 'tap ${a['index'] != null ? '[${a['index']}]' : a['text'] ?? '(${a['x']},${a['y']})'}',
      'type' => 'type "${_cut('${a['text'] ?? ''}', 60)}"',
      'open_app' => 'open ${a['name']}',
      'task' => 'task: ${_cut('${a['goal'] ?? ''}', 120)}',
      _ => '$tool ${a['direction'] ?? a['key'] ?? ''}'.trim(),
    };
    Map<String, Object?> result = {'ok': false, 'error': 'not run'};
    Future<String> run() async {
      result = switch (tool) {
        'tap' => await o.tap(index: i('index'), text: a['text'] as String?, x: n('x'), y: n('y')),
        'type' => await o.type('${a['text'] ?? ''}', index: i('index')),
        'swipe' => await o.swipe(direction: a['direction'] as String?, x1: n('x1'), y1: n('y1'), x2: n('x2'), y2: n('y2')),
        'key' => await o.key('${a['key'] ?? ''}'),
        'open_app' => await o.openApp('${a['name'] ?? ''}'),
        _ => await o.task('${a['goal'] ?? ''}'),
      };
      return '${result['result'] ?? result['error'] ?? ''}';
    }

    final g = gate;
    if (g != null) {
      await g('Agent CLI: $what', run);
    } else {
      await run();
    }
    return (200, result);
  }

  static String _cut(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';
}

/// The real phone: the HES accessibility service and the navigator's target checks.
class HesPhoneOps implements PhoneOps {
  final ScreenAutomationService s;
  final Future<String> Function(String goal) runTask;
  ScreenIndex _seen = const ScreenIndex([]);
  HesPhoneOps(this.runTask, {ScreenAutomationService? screen}) : s = screen ?? ScreenAutomationService();

  Map<String, Object?> _ok(String r) => {'ok': true, 'result': r};
  Map<String, Object?> _no(String e) => {'ok': false, 'error': e};

  @override
  Future<Map<String, Object?>> screen() async {
    final text = await s.getScreenDescription();
    _seen = ScreenIndex.fromNodes(s.lastNodes);
    return {'ok': _seen.elements.isNotEmpty, 'app': await s.getCurrentPackage() ?? '', 'text': text};
  }

  @override
  Future<Map<String, Object?>> tap({int? index, String? text, double? x, double? y}) async {
    if (index != null) {
      final el = _seen.byIndex(index);
      if (el == null) return _no('No element [$index] on the last screen: call phone_screen first');
      final v = TargetGuard.check(el, ScreenIndex.fromNodes(await s.dumpScreen()));
      if (!v.go) return _no('Did not tap: ${v.reason}');
      final t = v.element ?? el;
      return await s.clickAt(t.cx, t.cy) ? _ok('Tapped ${t.describe()}${v.check == TargetCheck.healed ? ' (${v.reason})' : ''}') : _no('Tap failed');
    }
    if (text != null && text.isNotEmpty) {
      if (await s.clickByText(text)) return _ok('Tapped "$text"');
      final near = ScreenIndex.fromNodes(await s.dumpScreen()).find(text);
      if (near != null && await s.clickAt(near.cx, near.cy)) return _ok('Tapped the closest match ${near.describe()}');
      return _no('Nothing labelled "$text" on screen');
    }
    if (x != null && y != null) return await s.clickAt(x, y) ? _ok('Tapped ($x,$y)') : _no('Tap failed');
    return _no('Give index, text or x,y');
  }

  @override
  Future<Map<String, Object?>> type(String text, {int? index}) async {
    if (index != null) {
      final r = await tap(index: index);
      if (r['ok'] != true) return r;
      await Future.delayed(const Duration(milliseconds: 600));
    }
    return await s.typeText(text) ? _ok('Typed "$text"') : _no('Could not type: no text field is focused');
  }

  @override
  Future<Map<String, Object?>> swipe({String? direction, double? x1, double? y1, double? x2, double? y2}) async {
    if (x1 != null && y1 != null && x2 != null && y2 != null) {
      return await s.swipe(x1, y1, x2, y2) ? _ok('Swiped') : _no('Swipe failed');
    }
    final d = (direction ?? 'down').toLowerCase();
    return await s.scroll(d) ? _ok('Scrolled $d') : _no('Could not scroll $d');
  }

  @override
  Future<Map<String, Object?>> key(String key) async {
    final ok = switch (key.toLowerCase()) {
      'back' => await s.pressBack(),
      'home' => await s.pressHome(),
      'enter' => await s.pressEnter(),
      _ => false,
    };
    return ok ? _ok('Pressed $key') : _no(key == 'recents' ? 'Recents is not available on the HES route' : 'Could not press $key');
  }

  @override
  Future<Map<String, Object?>> openApp(String name) async {
    final r = await AppLauncherService().openApp(name);
    return r.startsWith('Opened') ? _ok(r) : _no(r);
  }

  @override
  Future<Map<String, Object?>> screenshot() async {
    final b64 = await s.takeScreenshot();
    return b64 == null || b64.isEmpty ? _no('Screenshots need Android 11+ and HES Phone Control on') : {'ok': true, 'png': b64};
  }

  @override
  Future<Map<String, Object?>> task(String goal) async {
    final r = await runTask(goal);
    return {'ok': !RegExp(r'could not|stopped|cancelled|turn on', caseSensitive: false).hasMatch(r), 'result': r};
  }
}
