import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../settings.dart';

/// "Sign in with ChatGPT": the same OAuth flow the Codex CLI (and Hermes) use, so your ChatGPT
/// subscription can answer in Assimilis. The owner chose this knowing it is outside OpenAI's
/// intended use for third-party apps; tokens stay in the Android keystore.
class ChatGptAuth {
  ChatGptAuth._();
  static final ChatGptAuth instance = ChatGptAuth._();

  static const clientId = 'app_EMoamEEZ73f0CkXaXp7hrann'; // public Codex CLI client id
  @visibleForTesting
  static String issuerUrl = 'https://auth.openai.com';
  static String get _issuer => issuerUrl;
  static const _port = 1455;
  static const _redirect = 'http://localhost:$_port/auth/callback';
  @visibleForTesting
  static String responsesUrl = 'https://chatgpt.com/backend-api/codex/responses';
  @visibleForTesting
  static Future<bool> Function(Uri) launch = (u) => launchUrl(u, mode: LaunchMode.externalApplication);
  @visibleForTesting
  static Duration pollFloor = const Duration(seconds: 3);
  // The slugs the ChatGPT (Codex) backend accepts with a subscription, as Hermes lists them; others answer 400.
  static const models = ['gpt-6-sol', 'gpt-6-luna', 'gpt-5.6-sol', 'gpt-5.6-terra', 'gpt-5.6-luna', 'gpt-5.5', 'gpt-5.4-mini', 'gpt-5.4'];
  static const _ua = 'HESMobile/1.0';
  static const _originator = 'hes_mobile';

  static const _store = FlutterSecureStorage();
  static const _k = 'asm_chatgpt_tokens';

  Map<String, dynamic>? _tokens;

  Future<Map<String, dynamic>?> _load() async {
    if (_tokens != null) return _tokens;
    final raw = await _store.read(key: _k);
    _tokens = raw == null ? null : Map<String, dynamic>.from(jsonDecode(raw));
    return _tokens;
  }

  Future<void> _save(Map<String, dynamic> t) async {
    _tokens = t;
    await _store.write(key: _k, value: jsonEncode(t));
  }

  Future<bool> get signedIn async => (await _load())?['refresh_token'] != null;

  Future<String?> get email async {
    final t = await _load();
    final c = _claims(t?['id_token']);
    return c['email'] as String?;
  }

  Future<void> signOut() async {
    _tokens = null;
    await _store.delete(key: _k);
  }

  static String _b64url(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  static Map<String, dynamic> _claims(String? jwt) {
    if (jwt == null) return {};
    final parts = jwt.split('.');
    if (parts.length < 2) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))));
    } catch (_) {
      return {};
    }
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Future<String> _keep(Map<String, dynamic> t) async {
    if ((t['access_token'] ?? '') == '' || (t['refresh_token'] ?? '') == '') {
      throw Exception('ChatGPT did not return a usable sign-in. Try again.');
    }
    t['expires_at'] = _expiry(t);
    await _save(t);
    final e = await email;
    return 'Signed in to ChatGPT${e == null ? '' : ' as $e'}.';
  }

  /// Token lifetime: `expires_in` if given, else the JWT's own `exp`, else one hour.
  static int _expiry(Map<String, dynamic> t) {
    final n = t['expires_in'];
    if (n is num) return _now() + n.toInt();
    final exp = _claims(t['access_token'] as String?)['exp'];
    return exp is num ? exp.toInt() : _now() + 3600;
  }

  /// Sign in with ChatGPT. Shows a code ([onCode] gets it and the page to enter it on) and waits while you approve
  /// it in the browser: nothing has to call back into the phone, so Android pausing HES while the browser is open
  /// does not break it. If the account has no device sign-in, falls back to the browser redirect flow.
  Future<String> signIn({void Function(String code, Uri page)? onCode, bool Function()? cancelled}) async {
    final dev = await http.post(Uri.parse('$_issuer/api/accounts/deviceauth/usercode'),
        headers: {'Content-Type': 'application/json', 'User-Agent': _ua}, body: jsonEncode({'client_id': clientId})).timeout(const Duration(seconds: 20));
    if (dev.statusCode == 429) throw Exception('OpenAI is rate-limiting sign-ins. Wait a minute and try again.');
    if (dev.statusCode != 200) return _signInRedirect();
    final d = Map<String, dynamic>.from(jsonDecode(dev.body));
    final userCode = '${d['user_code'] ?? d['usercode'] ?? ''}';
    final authId = '${d['device_auth_id'] ?? ''}';
    if (userCode.isEmpty || authId.isEmpty) return _signInRedirect();
    final interval = Duration(seconds: int.tryParse('${d['interval'] ?? 5}') ?? 5);
    final page = Uri.parse('$_issuer/codex/device');
    onCode?.call(userCode, page);
    await launch(page);

    final until = DateTime.now().add(const Duration(minutes: 15));
    Map<String, dynamic>? granted;
    var blips = 0;
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(interval < pollFloor ? pollFloor : interval);
      if (cancelled?.call() ?? false) throw Exception('Sign-in cancelled.');
      final http.Response r;
      try {
        r = await http.post(Uri.parse('$_issuer/api/accounts/deviceauth/token'),
            headers: {'Content-Type': 'application/json', 'User-Agent': _ua},
            body: jsonEncode({'device_auth_id': authId, 'user_code': userCode})).timeout(const Duration(seconds: 15));
      } catch (_) {
        if (++blips >= 6) throw Exception('Lost the connection while waiting for ChatGPT.');
        continue;
      }
      blips = 0;
      if (r.statusCode == 200) {
        granted = Map<String, dynamic>.from(jsonDecode(r.body));
        break;
      }
      if (r.statusCode != 403 && r.statusCode != 404) throw Exception('ChatGPT sign-in answered ${r.statusCode}.');
    }
    if (granted == null) throw Exception('Sign-in timed out after 15 minutes.');
    final res = await http.post(Uri.parse('$_issuer/oauth/token'), headers: {'Content-Type': 'application/x-www-form-urlencoded', 'User-Agent': _ua}, body: {
      'grant_type': 'authorization_code',
      'code': '${granted['authorization_code'] ?? ''}',
      'redirect_uri': '$_issuer/deviceauth/callback',
      'client_id': clientId,
      'code_verifier': '${granted['code_verifier'] ?? ''}',
    }).timeout(const Duration(seconds: 30));
    if (res.statusCode == 429) throw Exception('OpenAI is rate-limiting sign-ins. Wait a minute and try again.');
    if (res.statusCode >= 400) throw Exception('Token exchange failed (${res.statusCode}).');
    return _keep(Map<String, dynamic>.from(jsonDecode(res.body)));
  }

  /// Fallback: the browser redirects to a small server on this phone (http://localhost:1455).
  Future<String> _signInRedirect() async {
    final rnd = Random.secure();
    final verifier = _b64url(List.generate(64, (_) => rnd.nextInt(256)));
    final challenge = _b64url(sha256.convert(ascii.encode(verifier)).bytes);
    final state = _b64url(List.generate(24, (_) => rnd.nextInt(256)));

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port, shared: true);
    final code = Completer<String>();
    final sub = server.listen((req) async {
      if (req.uri.path != '/auth/callback') {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      final q = req.uri.queryParameters;
      final ok = q['state'] == state && q['code'] != null;
      req.response.headers.contentType = ContentType.html;
      req.response.write('<html><body style="background:#121216;color:#EDEDF2;font-family:sans-serif;text-align:center;padding-top:30vh">'
          '<h2 style="color:#A855F7">${ok ? 'Signed in to ChatGPT' : 'Sign-in failed'}</h2>'
          '<p>You can go back to HES.</p></body></html>');
      await req.response.close();
      if (!code.isCompleted) ok ? code.complete(q['code']) : code.completeError(Exception(q['error_description'] ?? 'Sign-in was cancelled.'));
    });

    final url = Uri.parse('$_issuer/oauth/authorize').replace(queryParameters: {
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': _redirect,
      'scope': 'openid profile email offline_access',
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'id_token_add_organizations': 'true',
      'codex_cli_simplified_flow': 'true',
      'state': state,
      'originator': 'codex_cli_rs',
    });
    try {
      await launch(url);
      final c = await code.future.timeout(const Duration(minutes: 5));
      final res = await http.post(Uri.parse('$_issuer/oauth/token'), headers: {'Content-Type': 'application/x-www-form-urlencoded', 'User-Agent': _ua}, body: {
        'grant_type': 'authorization_code',
        'code': c,
        'redirect_uri': _redirect,
        'client_id': clientId,
        'code_verifier': verifier,
      });
      if (res.statusCode >= 400) throw Exception('Token exchange failed (${res.statusCode}).');
      return await _keep(Map<String, dynamic>.from(jsonDecode(res.body)));
    } finally {
      await sub.cancel();
      await server.close(force: true);
    }
  }

  Future<String>? _refreshing;

  /// A valid access token, refreshed two minutes before it expires (or now, with [force]). Concurrent callers share
  /// one refresh: OpenAI rotates the refresh token, so a second parallel refresh would use a dead one.
  Future<String> _accessToken({bool force = false}) async {
    final t = await _load();
    if (t == null) throw Exception('Not signed in to ChatGPT.');
    final exp = (t['expires_at'] ?? 0) as num;
    if (!force && _now() < exp - 120 && (t['access_token'] ?? '') != '') return t['access_token'] as String;
    return _refreshing ??= _refresh(t).whenComplete(() => _refreshing = null);
  }

  Future<String> _refresh(Map<String, dynamic> t) async {
    final res = await http.post(Uri.parse('$_issuer/oauth/token'), headers: {
      'Content-Type': 'application/x-www-form-urlencoded',
      'Accept': 'application/json',
      'User-Agent': _ua,
    }, body: {
      'grant_type': 'refresh_token',
      'refresh_token': '${t['refresh_token']}',
      'client_id': clientId,
    }).timeout(const Duration(seconds: 20));
    if (res.statusCode == 429) throw Exception('OpenAI is rate-limiting ChatGPT right now; try again shortly.');
    if (res.statusCode == 400 || res.statusCode == 401) throw Exception('ChatGPT session expired; sign in again.');
    if (res.statusCode >= 400) throw Exception('ChatGPT token refresh failed (${res.statusCode}).');
    final n = Map<String, dynamic>.from(jsonDecode(res.body));
    if ((n['access_token'] ?? '') == '') throw Exception('ChatGPT token refresh returned no token.');
    final merged = {...t, ...n};
    if ((n['refresh_token'] ?? '') == '') merged['refresh_token'] = t['refresh_token'];
    merged['expires_at'] = _expiry(n);
    await _save(merged);
    return merged['access_token'] as String;
  }

  /// Account headers the ChatGPT backend needs, from the token's claims (as Codex and Hermes send them).
  static Map<String, String> accountHeaders(Map<String, dynamic>? t) {
    Map auth = _claims(t?['access_token'] as String?)['https://api.openai.com/auth'] as Map? ?? const {};
    if (auth['chatgpt_account_id'] == null) auth = _claims(t?['id_token'] as String?)['https://api.openai.com/auth'] as Map? ?? const {};
    final id = auth['chatgpt_account_id'];
    final residency = auth['chatgpt_data_residency'] ?? auth['chatgpt_compute_residency'];
    return {
      if (id is String && id.isNotEmpty) 'ChatGPT-Account-ID': id,
      if (residency is String && residency.trim().isNotEmpty) 'x-openai-internal-codex-residency': residency.trim(),
    };
  }

  /// The model picked in settings, or the first one.
  static Future<String> pickedModel() async {
    final m = (await AssimilisSettings.get()).blob('chatgpt_model');
    return m != null && models.contains(m) ? m : models.first;
  }

  /// One reply from the ChatGPT subscription (Responses API, streamed and collected).
  /// [image] (jpeg bytes) is attached to the last user message.
  Future<String> chat(List<Map<String, String>> messages, {String system = '', String? model, void Function(String)? onDelta, Uint8List? image}) async {
    model ??= await pickedModel();
    final sid = _b64url(List.generate(16, (_) => Random.secure().nextInt(256)));
    Future<http.StreamedResponse> send(String token) async {
      final req = http.Request('POST', Uri.parse(responsesUrl))
        ..headers.addAll({
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          'Accept': 'text/event-stream',
          'OpenAI-Beta': 'responses=experimental',
          'originator': _originator,
          'User-Agent': _ua,
          'session_id': sid,
          ...accountHeaders(await _load()),
        })
        ..body = jsonEncode({
          'model': model,
          'instructions': system,
          'input': [
            for (final (i, m) in messages.indexed)
              {
                'type': 'message',
                'role': m['role'] == 'assistant' ? 'assistant' : 'user',
                'content': [
                  {'type': m['role'] == 'assistant' ? 'output_text' : 'input_text', 'text': m['content'] ?? ''},
                  if (image != null && i == messages.length - 1 && m['role'] != 'assistant')
                    {'type': 'input_image', 'image_url': 'data:image/jpeg;base64,${base64Encode(image)}'},
                ],
              }
          ],
          'stream': true,
          'store': false,
        });
      return _http.send(req).timeout(const Duration(seconds: 120));
    }

    var res = await send(await _accessToken());
    if (res.statusCode == 401) {
      await res.stream.drain<void>();
      res = await send(await _accessToken(force: true));
    }
    if (res.statusCode >= 400) {
      final body = await res.stream.bytesToString();
      if (res.statusCode == 429) throw Exception('ChatGPT usage limit reached for now.');
      throw Exception('ChatGPT returned ${res.statusCode}: ${body.length > 200 ? body.substring(0, 200) : body}');
    }
    return readStream(res.stream.transform(utf8.decoder).transform(const LineSplitter()), onDelta: onDelta).timeout(const Duration(minutes: 4));
  }

  final _http = http.Client();

  /// Pure, for tests: collects the text of a Responses stream. `response.completed` ends it; a stream that closes
  /// with no text at all is an error, so the brain falls back to the next tier.
  @visibleForTesting
  static Future<String> readStream(Stream<String> lines, {void Function(String)? onDelta}) async {
    final out = StringBuffer();
    String? done;
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty || data == '[DONE]') continue;
      final Map ev;
      try {
        ev = jsonDecode(data) as Map;
      } on FormatException {
        continue; // keep-alive
      }
      switch (ev['type']) {
        case 'response.output_text.delta':
          final t = '${ev['delta'] ?? ''}';
          out.write(t);
          onDelta?.call(t);
        case 'response.output_text.done':
          done ??= ev['text'] as String?;
        case 'response.failed' || 'error' || 'response.incomplete':
          final err = ev['response'] is Map ? (ev['response'] as Map)['error'] : ev['error'];
          throw Exception('ChatGPT: ${err is Map ? err['message'] : ev['message'] ?? ev['type']}');
        case 'response.completed':
          final text = out.isEmpty ? (done ?? '') : out.toString();
          if (text.trim().isEmpty) throw Exception('ChatGPT sent an empty reply.');
          return text.trim();
      }
    }
    final text = out.isEmpty ? (done ?? '') : out.toString();
    if (text.trim().isEmpty) throw Exception('The ChatGPT stream closed before the reply.');
    return text.trim();
  }
}
