import '../../hes/tools/laptop_jobs.dart';
import '../../hes/wahgwan/laptop_link.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../settings.dart';

/// Link to your own Assimilis / Hermes (laptop or VPS) over LAN or Tailscale.
/// It answers with any model Hermes has, including your ChatGPT / Claude / Antigravity subscriptions
/// (they stay on that machine, so nothing breaks their terms here), and speaks with the core's own voice.
class HermesLink {
  HermesLink._();
  static final HermesLink instance = HermesLink._();
  static const _secure = FlutterSecureStorage();

  final _c = http.Client();
  final _cookies = <String, String>{};
  String? _sessionId;

  /// The founder's old online server was shut down (2026-12-24): a phone that still has its address must not wait for it.
  static bool isGone(String address) {
    final host = Uri.tryParse(address)?.host.toLowerCase() ?? '';
    return host == 'elevedenbot.tech' || host.endsWith('.elevedenbot.tech');
  }

  Future<String> get url async {
    final u = ((await AssimilisSettings.get()).blob('hermes_url') ?? '').replaceAll(RegExp(r'/+$'), '');
    return isGone(u) ? '' : u;
  }
  Future<bool> get configured async => (await url).isNotEmpty;
  Future<String> get model async => (await AssimilisSettings.get()).blob('hermes_model') ?? '';

  /// `100.64.0.2:8787` → `http://100.64.0.2:8787`; trailing slashes and spaces dropped.
  static String normalizeUrl(String raw) {
    var u = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (u.isNotEmpty && !RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(u)) u = 'http://$u';
    return u;
  }

  Future<void> configure(String baseUrl, String password, {String? model}) async {
    final s = await AssimilisSettings.get();
    await s.setBlob('hermes_url', normalizeUrl(baseUrl));
    if (model != null) await s.setBlob('hermes_model', model);
    if (password.isNotEmpty) await _secure.write(key: 'asm_hermes_pw', value: password);
    _cookies.clear();
    _open = false;
    _sessionId = null;
  }

  // No Origin or Referer: Assimilis treats a request that carries them as a browser and then demands its page's CSRF
  // token. A phone app is not a browser; with the session cookie alone every endpoint answers.
  Map<String, String> _headers({bool json = true}) => {
        if (json) 'Content-Type': 'application/json',
        if (_cookies.isNotEmpty) 'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
      };

  void _take(http.BaseResponse r) {
    final raw = r.headers['set-cookie'];
    if (raw == null) return;
    for (final part in raw.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'))) {
      final kv = part.split(';').first.trim();
      final i = kv.indexOf('=');
      if (i > 0) _cookies[kv.substring(0, i)] = kv.substring(i + 1);
    }
  }

  /// True once we know the server has no password (a private LAN install).
  bool _open = false;
  bool get _signedIn => _open || _cookies.isNotEmpty;

  static String _error(http.Response r) {
    try {
      final e = jsonDecode(r.body);
      if (e is Map && e['error'] != null) return '${e['error']}';
    } catch (_) {}
    return r.body.length > 160 ? r.body.substring(0, 160) : r.body;
  }

  Future<void> _login() async {
    final base = await url;
    if (base.isEmpty) throw Exception('Add your Assimilis address in Brain settings.');
    _cookies.clear();
    final st = await _c.get(Uri.parse('$base/api/auth/status')).timeout(const Duration(seconds: 15));
    if (st.statusCode < 400) {
      try {
        if (jsonDecode(st.body)['auth_enabled'] == false) {
          _open = true;
          return;
        }
      } catch (_) {}
    }
    _open = false;
    final pw = await _secure.read(key: 'asm_hermes_pw') ?? '';
    if (pw.isEmpty) throw Exception('Assimilis needs its password. Add it in Brain settings.');
    final r = await _c.post(Uri.parse('$base/api/auth/login'), headers: _headers(), body: jsonEncode({'password': pw}))
        .timeout(const Duration(seconds: 20));
    _take(r);
    if (r.statusCode == 401) throw Exception('Assimilis rejected the password.');
    if (r.statusCode == 429) throw Exception('Assimilis paused sign-in after too many tries. Wait a minute.');
    if (r.statusCode >= 400) throw Exception('Assimilis sign-in failed (${r.statusCode}): ${_error(r)}');
    if (_cookies.isEmpty) throw Exception('Assimilis accepted the password but sent no session cookie.');
  }

  /// One request with the session cookie; signs in again once if the cookie expired.
  Future<http.Response> _send(String method, String path, {Map<String, dynamic>? body, Duration timeout = const Duration(seconds: 60)}) async {
    final base = await url;
    if (base.isEmpty) throw Exception('Add your Assimilis address in Brain settings.');
    if (!_signedIn) await _login();
    Future<http.Response> go() {
      final u = Uri.parse('$base$path');
      return (method == 'GET' ? _c.get(u, headers: _headers(json: false)) : _c.post(u, headers: _headers(), body: jsonEncode(body ?? {})))
          .timeout(timeout);
    }

    var r = await go();
    if (r.statusCode == 401) {
      await _login();
      r = await go();
    }
    _take(r);
    return r;
  }

  Future<http.Response> _post(String path, Map<String, dynamic> body) => _send('POST', path, body: body);

  /// Phone-to-laptop job: a card on Assimilis's Delegation Board (it returns at once; the laptop works on it).
  Future<Map<String, dynamic>> boardAdd(String title, String agent) async {
    if (!await configured && await LaptopLink.instance.paired) {
      final j = await LaptopLink.instance.ask('POST', '/api/agents/delegation/board', {'op': 'add', 'title': title, 'agent': agent});
      return ((j['task'] as Map?) ?? const {}).cast<String, dynamic>();
    }
    final r = await _post('/api/agents/delegation/board', {'op': 'add', 'title': title, 'agent': agent});
    Map<String, dynamic> j = {};
    try {
      j = (jsonDecode(r.body) as Map).cast<String, dynamic>();
    } catch (_) {}
    if (r.statusCode >= 400 || j['ok'] != true) throw Exception('${j['error'] ?? 'Assimilis answered HTTP ${r.statusCode}'}');
    return ((j['task'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Every card on the Delegation Board, all columns.
  Future<List<Map<String, dynamic>>> boardTasks() async {
    if (!await configured && await LaptopLink.instance.paired) {
      return LaptopJobs.cardsFrom(jsonEncode(await LaptopLink.instance.ask('GET', '/api/agents/delegation/board')));
    }
    final r = await _send('GET', '/api/agents/delegation/board', timeout: const Duration(seconds: 20));
    if (r.statusCode >= 400) throw Exception('Assimilis answered HTTP ${r.statusCode}');
    return LaptopJobs.cardsFrom(r.body);
  }

  /// Quick check for the Links screen.
  Future<String> test() async {
    final base = await url;
    if (base.isEmpty) return 'Add your Assimilis address first.';
    final http.Response r;
    try {
      r = await _c.get(Uri.parse('$base/api/auth/status')).timeout(const Duration(seconds: 10));
    } catch (e) {
      return 'Could not reach ${Uri.parse(base).host}: is Assimilis running and on the same network or Tailscale?';
    }
    if (r.statusCode >= 400) return 'Reached ${Uri.parse(base).host} but it answered ${r.statusCode}.';
    await _login();
    final m = await models();
    return 'Connected to Assimilis. ${m.length} text models available.';
  }

  /// The text models Assimilis can chat with, as the id its chat takes (from /api/models/all).
  Future<List<String>> models() async {
    final r = await _send('GET', '/api/models/all', timeout: const Duration(seconds: 20));
    if (r.statusCode >= 400) return [];
    return parseModels(jsonDecode(r.body));
  }

  /// Pure, for tests. Assimilis lists `{models: [{key, type, runs: {hermes, assimilis, ...}}]}`; the chat takes
  /// `runs.hermes` (or `runs.assimilis` / the key). Image, video and voice models are left out.
  @visibleForTesting
  static List<String> parseModels(dynamic d) {
    final out = <String>[];
    final list = d is Map ? d['models'] : d;
    if (list is List) {
      for (final m in list) {
        if (m is! Map) continue;
        if (m['type'] != null && m['type'] != 'text' && m['type'] != 'code') continue;
        final runs = m['runs'] is Map ? m['runs'] as Map : const {};
        final id = runs['hermes'] ?? runs['assimilis'] ?? m['key'] ?? m['id'];
        if (id is String && id.isNotEmpty) out.add(id);
      }
    }
    return out.toSet().toList();
  }

  void newConversation() => _sessionId = null;

  // Assimilis runs one reply per session at a time (a second start answers 409), so turns go out one by one.
  Future<void> _turns = Future.value();
  Future<T> _oneAtATime<T>(Future<T> Function() f) {
    final next = _turns.then((_) => f());
    _turns = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<String> _newSession() async {
    final r = await _post('/api/session/new', {'title': 'HES Mobile'});
    if (r.statusCode >= 400) throw Exception('Assimilis did not start a session (${r.statusCode}): ${_error(r)}');
    final d = jsonDecode(r.body);
    final id = d['session']?['session_id'] ?? d['session_id'] ?? d['id'];
    if (id is! String || id.isEmpty) throw Exception('Assimilis did not start a session.');
    return id;
  }

  /// Send a turn to Assimilis and collect the streamed reply. [fresh] uses a new session (one-off jobs such as the
  /// Game Master's review), so they do not fill up the chat's history.
  /// [images] (jpeg/png bytes by file name) go up into the session's workspace and ride along as attachments, which
  /// Assimilis hands to the model as native image input.
  Future<String> chat(String message, {void Function(String)? onDelta, bool fresh = false, Map<String, Uint8List> images = const {}}) =>
      _oneAtATime(() => _chat(message, onDelta: onDelta, fresh: fresh, images: images));

  Future<List<Map<String, dynamic>>> _attach(String sid, Map<String, Uint8List> images) async {
    final base = await url;
    final out = <Map<String, dynamic>>[];
    for (final e in images.entries) {
      Future<http.Response> send() async {
        final req = http.MultipartRequest('POST', Uri.parse('$base/api/workspace/upload'))
          ..headers.addAll(_headers(json: false))
          ..fields['session_id'] = sid
          ..fields['path'] = 'HES/photos'
          ..files.add(http.MultipartFile.fromBytes('file', e.value, filename: e.key));
        return http.Response.fromStream(await _c.send(req).timeout(const Duration(seconds: 90)));
      }

      var r = await send();
      if (r.statusCode == 401) {
        await _login();
        r = await send();
      }
      if (r.statusCode >= 400) throw Exception('Assimilis would not take the photo (${r.statusCode}): ${_error(r)}');
      final d = jsonDecode(r.body) as Map;
      out.add({
        'name': d['filename'] ?? e.key,
        'path': d['path'] ?? '',
        'mime': d['mime'] ?? 'image/jpeg',
        if (d['size'] is int) 'size': d['size'],
        'is_image': d['is_image'] ?? true,
      });
    }
    return out;
  }

  Future<String> _chat(String message, {void Function(String)? onDelta, bool fresh = false, Map<String, Uint8List> images = const {}}) async {
    final base = await url;
    final m = await model;
    var sid = fresh ? await _newSession() : (_sessionId ??= await _newSession());
    if (!_signedIn) await _login();
    var attachments = images.isEmpty ? const <Map<String, dynamic>>[] : await _attach(sid, images);
    http.Response? start;
    for (var attempt = 0; attempt < 4; attempt++) {
      start = await _post('/api/chat/start', {
        'session_id': sid,
        'message': message,
        if (m.isNotEmpty) 'model': m,
        if (attachments.isNotEmpty) 'attachments': attachments,
      });
      if (start.statusCode == 404) {
        // The session was deleted on the server: open a new one.
        sid = await _newSession();
        if (!fresh) _sessionId = sid;
        if (images.isNotEmpty) attachments = await _attach(sid, images);
        continue;
      }
      if (start.statusCode == 409) {
        // A reply from another device (or the web UI) is still running in this session.
        if (attempt < 2) {
          await Future<void>.delayed(Duration(seconds: 3 * (attempt + 1)));
          continue;
        }
        sid = await _newSession();
        if (!fresh) _sessionId = sid;
        if (images.isNotEmpty) attachments = await _attach(sid, images);
        continue;
      }
      break;
    }
    if (start!.statusCode >= 400) throw Exception('Assimilis: ${_error(start)}');
    final streamId = jsonDecode(start.body)['stream_id'];
    if (streamId is! String || streamId.isEmpty) throw Exception('Assimilis did not open a reply stream.');

    Future<http.StreamedResponse> open() => _c
        .send(http.Request('GET', Uri.parse('$base/api/chat/stream?stream_id=$streamId'))..headers.addAll(_headers(json: false)))
        .timeout(const Duration(seconds: 30));
    var res = await open();
    if (res.statusCode == 401) {
      await res.stream.drain<void>();
      await _login();
      res = await open();
    }
    if (res.statusCode >= 400) {
      throw Exception('Assimilis stream failed (${res.statusCode}): ${await res.stream.bytesToString()}');
    }
    final r = await readStream(res.stream.transform(utf8.decoder).transform(const LineSplitter()), onDelta: onDelta)
        .timeout(const Duration(minutes: 5));
    return r;
  }

  /// Pure, for tests: reads Assimilis's chat stream (server-sent events). Text comes from `token` events; the
  /// `done` event carries the saved session, whose last assistant message is the complete reply and wins.
  @visibleForTesting
  static Future<String> readStream(Stream<String> lines, {void Function(String)? onDelta}) async {
    final out = StringBuffer();
    String? finalText;
    var event = 'message';
    final data = <String>[];
    var ended = false;
    void dispatch() {
      if (data.isEmpty) {
        event = 'message';
        return;
      }
      final raw = data.join('\n');
      data.clear();
      final ev = event;
      event = 'message';
      dynamic d;
      try {
        d = jsonDecode(raw);
      } catch (_) {
        d = null;
      }
      switch (ev) {
        case 'token':
          final t = d is Map ? '${d['text'] ?? ''}' : '';
          if (t.isNotEmpty) {
            out.write(t);
            onDelta?.call(t);
          }
        case 'apperror':
          throw Exception('Assimilis: ${d is Map ? d['message'] ?? d['details'] ?? raw : raw}');
        case 'cancel':
          throw Exception('Assimilis cancelled the reply.');
        case 'done':
          final sess = d is Map ? d['session'] : null;
          final msgs = sess is Map ? sess['messages'] : null;
          if (msgs is List) {
            for (final x in msgs.reversed) {
              if (x is Map && x['role'] == 'assistant' && x['content'] is String) {
                finalText = x['content'] as String;
                break;
              }
              if (x is Map && x['role'] == 'user') break;
            }
          }
          ended = true;
        case 'stream_end':
          ended = true;
      }
    }

    await for (final line in lines) {
      if (line.isEmpty) {
        dispatch();
        if (ended) break;
      } else if (line.startsWith('event:')) {
        event = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        data.add(line.substring(5).startsWith(' ') ? line.substring(6) : line.substring(5));
      }
    }
    if (!ended) dispatch();
    final text = (finalText ?? out.toString()).trim();
    if (text.isEmpty) throw Exception(ended ? 'Assimilis sent an empty reply.' : 'The Assimilis stream closed before the reply finished.');
    return text;
  }

  /// Drops files into the Assimilis workspace under [dir] (e.g. `HES/2026-12-05_210012`), so every agent there can
  /// read them. Uses one long-lived "HES Sync" session for the workspace. Files named in [skip] were delivered
  /// before and are not sent again (Assimilis never overwrites: a second copy would land as `name-1.ext`).
  /// [onStored] hears each file as soon as the server confirms it, with the path it was saved under.
  /// Each answer is checked: the server must report the same size we sent. Returns how many files were stored.
  Future<int> uploadToWorkspace(String dir, Map<String, Uint8List> files,
      {Set<String> skip = const {}, Future<void> Function(String name, String storedAs)? onStored}) async {
    final base = await url;
    if (base.isEmpty) throw Exception('Pair your Assimilis first.');
    final s = await AssimilisSettings.get();
    Future<String> syncSession({bool renew = false}) async {
      var sid = renew ? null : s.blob('hes_sync_session');
      if (sid == null || sid.isEmpty) {
        sid = await _newSession();
        await s.setBlob('hes_sync_session', sid);
      }
      return sid;
    }

    var sid = await syncSession();
    var stored = 0;
    for (final e in files.entries) {
      if (skip.contains(e.key)) continue;
      final slash = e.key.lastIndexOf('/');
      final sub = slash < 0 ? dir : '$dir/${e.key.substring(0, slash)}';
      final name = slash < 0 ? e.key : e.key.substring(slash + 1);
      Future<http.Response> send() async {
        final req = http.MultipartRequest('POST', Uri.parse('$base/api/workspace/upload'))
          ..headers.addAll(_headers(json: false))
          ..fields['session_id'] = sid
          ..fields['path'] = sub
          ..files.add(http.MultipartFile.fromBytes('file', e.value, filename: name));
        return http.Response.fromStream(await _c.send(req).timeout(const Duration(seconds: 90)));
      }

      if (!_signedIn) await _login();
      var res = await send();
      if (res.statusCode == 401) {
        await _login();
        res = await send();
      }
      if (res.statusCode == 404 && _error(res).toLowerCase().contains('session')) {
        // The sync session was deleted on the server: open a new one and carry on.
        sid = await syncSession(renew: true);
        res = await send();
      }
      if (res.statusCode == 413) throw Exception('$name is too big for Assimilis (${e.value.length ~/ 1024} KB).');
      if (res.statusCode >= 400) throw Exception('Assimilis upload of $name failed (${res.statusCode}): ${_error(res)}');
      _take(res);
      final d = jsonDecode(res.body);
      final size = d is Map ? d['size'] : null;
      if (size is int && size != e.value.length) {
        throw Exception('Assimilis stored $name with ${size}B, we sent ${e.value.length}B.');
      }
      stored++;
      await onStored?.call(e.key, d is Map ? '${d['path'] ?? ''}' : '');
    }
    return stored;
  }

  /// The core's own voice: Fish Audio if the server has a key, otherwise its Edge voice.
  Future<Uint8List?> speak(String text, {String persona = 'jarvis'}) async {
    final r = await _post('/api/world/voice', {'op': 'speak', 'text': text, 'engine': 'auto', 'persona': persona, 'prefer_fish': true});
    if (r.statusCode >= 400) return null;
    final d = jsonDecode(r.body);
    final b64 = d['audio_b64'] as String?;
    return b64 == null || b64.isEmpty ? null : base64Decode(b64);
  }
}
