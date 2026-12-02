import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../settings.dart';

enum ConnectionStateKind {
  unconfigured,
  connecting,
  connected,
  authError,
  offline,
  serverError,
}

class ConnectionSnapshot {
  final ConnectionStateKind kind;
  final String? username;
  final String? displayName;
  final String? message;
  final DateTime? updatedAt;

  const ConnectionSnapshot({
    required this.kind,
    this.username,
    this.displayName,
    this.message,
    this.updatedAt,
  });

  bool get isConnected => kind == ConnectionStateKind.connected;
  bool get isAuthError => kind == ConnectionStateKind.authError;
}

class HermesAuthException implements Exception {
  final String message;
  final int? statusCode;
  const HermesAuthException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

class HermesConfigException implements Exception {
  final String message;
  const HermesConfigException(this.message);
  @override
  String toString() => message;
}

/// Validates and normalizes an Assimilis V2 server base URL.
/// Enforces HTTPS by default; allows HTTP only for loopback hosts or when [allowHttp] is true.
String normalizeServerUrl(String raw, {bool allowHttp = false}) {
  final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
  if (trimmed.isEmpty) {
    throw const HermesConfigException('Enter your Assimilis V2 server URL.');
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw const HermesConfigException('Invalid server URL. Example: https://elevedenbot.tech');
  }
  if (uri.userInfo.isNotEmpty) {
    throw const HermesConfigException('Do not include credentials in the server URL.');
  }
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final isLoopback = host == '127.0.0.1' || host == 'localhost' || host == '::1';
  if (scheme != 'https' && !(scheme == 'http' && (isLoopback || allowHttp))) {
    throw const HermesConfigException(
      'HTTPS is required by default. Use https:// or enable "Allow HTTP (LAN / dev)".',
    );
  }
  return trimmed;
}

/// Link to Assimilis V2 (`controlplane/api.py` + `controlplane/hes_api.py`).
///
/// Authenticates via `POST <prefix>/login` with `{username, password}` and maintains
/// the opaque session cookie (`__Host-assimilis_account`, `__Host-assimilis_creator`,
/// or `assimilis_session`). Automatically resolves `/assimilis-api/v1` (nginx production)
/// and falls back to `/v1` (direct local control-plane port).
class HermesLink {
  HermesLink._({
    http.Client? client,
    Future<String?> Function(String key)? readBlob,
    Future<void> Function(String key, String value)? writeBlob,
    Future<String?> Function(String key)? readSecret,
    Future<void> Function(String key, String value)? writeSecret,
    Future<void> Function(String key)? deleteSecret,
  })  : _c = client ?? http.Client(),
        _readBlob = readBlob,
        _writeBlob = writeBlob,
        _readSecret = readSecret,
        _writeSecret = writeSecret,
        _deleteSecret = deleteSecret;

  static final HermesLink instance = HermesLink._();

  @visibleForTesting
  factory HermesLink.forTest({
    required http.Client client,
    Map<String, String>? blobs,
    Map<String, String>? secrets,
  }) {
    final b = blobs ?? <String, String>{};
    final s = secrets ?? <String, String>{};
    return HermesLink._(
      client: client,
      readBlob: (k) async => b[k],
      writeBlob: (k, v) async => b[k] = v,
      readSecret: (k) async => s[k],
      writeSecret: (k, v) async => s[k] = v,
      deleteSecret: (k) async => s.remove(k),
    );
  }

  static const _secure = FlutterSecureStorage();
  static const _pwKey = 'asm_hermes_pw';

  final http.Client _c;
  final Future<String?> Function(String key)? _readBlob;
  final Future<void> Function(String key, String value)? _writeBlob;
  final Future<String?> Function(String key)? _readSecret;
  final Future<void> Function(String key, String value)? _writeSecret;
  final Future<void> Function(String key)? _deleteSecret;

  final _cookies = <String, String>{};
  String? _detectedPrefix;

  final ValueNotifier<ConnectionSnapshot> status = ValueNotifier(
    const ConnectionSnapshot(kind: ConnectionStateKind.unconfigured),
  );

  Future<String?> _getBlob(String key) async {
    if (_readBlob != null) return _readBlob(key);
    return (await AssimilisSettings.get()).blob(key);
  }

  Future<void> _setBlob(String key, String value) async {
    if (_writeBlob != null) {
      await _writeBlob(key, value);
      return;
    }
    await (await AssimilisSettings.get()).setBlob(key, value);
  }

  Future<String> _getPassword() async {
    if (_readSecret != null) return (await _readSecret(_pwKey)) ?? '';
    return (await _secure.read(key: _pwKey)) ?? '';
  }

  Future<void> _setPassword(String value) async {
    if (_writeSecret != null) {
      await _writeSecret(_pwKey, value);
      return;
    }
    await _secure.write(key: _pwKey, value: value);
  }

  Future<void> _clearPassword() async {
    if (_deleteSecret != null) {
      await _deleteSecret(_pwKey);
      return;
    }
    await _secure.delete(key: _pwKey);
  }

  Future<String> get url async => ((await _getBlob('hermes_url')) ?? '').replaceAll(RegExp(r'/+$'), '');
  Future<String> get username async => ((await _getBlob('hermes_user')) ?? '').trim();
  Future<bool> get allowHttp async => (await _getBlob('hermes_allow_http')) == 'true';
  Future<bool> get configured async => (await url).isNotEmpty && (await username).isNotEmpty;
  Future<String> get passwordForBackground async => _getPassword();

  Future<void> configure(
    String baseUrl,
    String user,
    String password, {
    bool allowHttp = false,
  }) async {
    final normalized = normalizeServerUrl(baseUrl, allowHttp: allowHttp);
    final trimmedUser = user.trim();
    if (trimmedUser.isEmpty) {
      throw const HermesConfigException('Enter your Assimilis V2 username.');
    }
    await _setBlob('hermes_url', normalized);
    await _setBlob('hermes_user', trimmedUser);
    await _setBlob('hermes_allow_http', allowHttp ? 'true' : 'false');
    await _setBlob('hermes_api_prefix', '');
    if (password.isNotEmpty) {
      await _setPassword(password);
    }
    _cookies.clear();
    _detectedPrefix = null;
    status.value = const ConnectionSnapshot(kind: ConnectionStateKind.connecting, message: 'Connecting...');
  }

  Future<void> disconnect() async {
    try {
      if (await configured && _cookies.isNotEmpty) {
        await postAuthenticated('logout', const {}, timeout: const Duration(seconds: 5));
      }
    } catch (_) {}
    await _setBlob('hermes_url', '');
    await _setBlob('hermes_user', '');
    await _setBlob('hermes_api_prefix', '');
    await _clearPassword();
    _cookies.clear();
    _detectedPrefix = null;
    status.value = const ConnectionSnapshot(kind: ConnectionStateKind.unconfigured);
  }

  String _originOf(String baseUrl) {
    final u = Uri.parse(baseUrl);
    final defaultPort = (u.scheme == 'https' && u.port == 443) || (u.scheme == 'http' && u.port == 80) || !u.hasPort;
    return defaultPort ? '${u.scheme}://${u.host}' : '${u.scheme}://${u.host}:${u.port}';
  }

  Map<String, String> _headers(String baseUrl, {bool json = true}) {
    final origin = _originOf(baseUrl);
    return {
      if (json) 'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Origin': origin,
      'Referer': '$origin/',
      if (_cookies.isNotEmpty) 'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
    };
  }

  void _takeCookies(http.BaseResponse r) {
    final raw = r.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    for (final part in raw.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'))) {
      final kv = part.split(';').first.trim();
      final i = kv.indexOf('=');
      if (i > 0) {
        final name = kv.substring(0, i).trim();
        final value = kv.substring(i + 1).trim();
        if (value.isEmpty) {
          _cookies.remove(name);
        } else {
          _cookies[name] = value;
        }
      }
    }
  }

  /// Resolves a relative API path like `hes/profile`, `/hes/profile`, or `/v1/hes/profile`
  /// into `<base><prefix>/<resource>`.
  Uri _buildUri(String baseUrl, String prefix, String path) {
    var clean = path.trim();
    if (clean.startsWith('/assimilis-api/v1/')) {
      clean = clean.substring('/assimilis-api/v1/'.length);
    } else if (clean.startsWith('/v1/')) {
      clean = clean.substring('/v1/'.length);
    } else if (clean.startsWith('/')) {
      clean = clean.substring(1);
    }
    return Uri.parse('$baseUrl$prefix/$clean');
  }

  Future<String> _resolvePrefix() async {
    if (_detectedPrefix != null && _detectedPrefix!.isNotEmpty) return _detectedPrefix!;
    final saved = await _getBlob('hermes_api_prefix');
    if (saved != null && saved.isNotEmpty) {
      _detectedPrefix = saved;
      return saved;
    }
    return '/assimilis-api/v1';
  }

  void _setStatus(ConnectionStateKind kind, {String? username, String? displayName, String? message}) {
    status.value = ConnectionSnapshot(
      kind: kind,
      username: username ?? status.value.username,
      displayName: displayName ?? status.value.displayName,
      message: message,
      updatedAt: DateTime.now(),
    );
  }

  Future<void> _login() async {
    final base = await url;
    final allow = await allowHttp;
    if (base.isEmpty) {
      _setStatus(ConnectionStateKind.unconfigured, message: 'Server not configured.');
      throw const HermesConfigException('Configure your Assimilis V2 server first.');
    }
    normalizeServerUrl(base, allowHttp: allow);
    final user = await username;
    final pw = await _getPassword();
    if (user.isEmpty || pw.isEmpty) {
      _setStatus(ConnectionStateKind.authError, message: 'Username or password missing.');
      throw const HermesAuthException('Enter both username and password in VPS Link.');
    }

    final candidates = <String>[
      await _resolvePrefix(),
      if (await _resolvePrefix() == '/assimilis-api/v1') '/v1' else '/assimilis-api/v1',
    ];

    http.Response? lastResp;
    for (final prefix in candidates) {
      try {
        final uri = _buildUri(base, prefix, 'login');
        final r = await _c
            .post(
              uri,
              headers: _headers(base),
              body: jsonEncode({'username': user, 'password': pw}),
            )
            .timeout(const Duration(seconds: 15));
        lastResp = r;
        if (r.statusCode == 404) {
          continue; // Try alternate prefix (/v1 vs /assimilis-api/v1)
        }
        _takeCookies(r);
        if (r.statusCode == 401) {
          _setStatus(ConnectionStateKind.authError, message: 'Invalid username or password.');
          throw const HermesAuthException('Invalid username or password.', statusCode: 401);
        }
        if (r.statusCode == 429) {
          _setStatus(ConnectionStateKind.serverError, message: 'Too many sign-in attempts. Wait a few minutes.');
          throw const HermesAuthException('Too many sign-in attempts. Try again later.', statusCode: 429);
        }
        if (r.statusCode >= 400) {
          _setStatus(ConnectionStateKind.serverError, message: 'Server returned HTTP ${r.statusCode}.');
          throw HermesAuthException('Sign-in failed (HTTP ${r.statusCode}).', statusCode: r.statusCode);
        }
        _detectedPrefix = prefix;
        await _setBlob('hermes_api_prefix', prefix);
        _setStatus(ConnectionStateKind.connected, username: user, message: 'Connected');
        return;
      } on HermesAuthException {
        rethrow;
      } on TimeoutException {
        _setStatus(ConnectionStateKind.offline, message: 'Server timed out.');
        rethrow;
      } on SocketException {
        _setStatus(ConnectionStateKind.offline, message: 'Cannot reach server.');
        rethrow;
      } on http.ClientException catch (e) {
        _setStatus(ConnectionStateKind.offline, message: 'Network error: ${e.message}');
        rethrow;
      }
    }

    final code = lastResp?.statusCode;
    _setStatus(ConnectionStateKind.serverError, message: 'Assimilis V2 login route not found (HTTP ${code ?? 404}).');
    throw HermesAuthException('Assimilis V2 login route not found (HTTP ${code ?? 404}).', statusCode: code);
  }

  Future<http.Response> _sendWithRetry(
    Future<http.Response> Function(String base, String prefix) send,
  ) async {
    final base = await url;
    if (base.isEmpty) {
      _setStatus(ConnectionStateKind.unconfigured);
      throw const HermesConfigException('Configure your Assimilis V2 server first.');
    }
    normalizeServerUrl(base, allowHttp: await allowHttp);
    if (_cookies.isEmpty) await _login();
    final prefix = await _resolvePrefix();
    try {
      var r = await send(base, prefix);
      if (r.statusCode == 401 || r.statusCode == 403) {
        _cookies.clear();
        await _login();
        final newPrefix = await _resolvePrefix();
        r = await send(base, newPrefix);
      }
      _takeCookies(r);
      if (r.statusCode == 401) {
        _setStatus(ConnectionStateKind.authError, message: 'Session expired. Check credentials.');
      } else if (r.statusCode >= 500) {
        _setStatus(ConnectionStateKind.serverError, message: 'Server error (HTTP ${r.statusCode}).');
      } else if (r.statusCode < 400 || r.statusCode == 409) {
        _setStatus(ConnectionStateKind.connected, message: 'Connected');
      }
      return r;
    } on HermesAuthException {
      rethrow;
    } on TimeoutException {
      _setStatus(ConnectionStateKind.offline, message: 'Request timed out.');
      rethrow;
    } on SocketException {
      _setStatus(ConnectionStateKind.offline, message: 'Offline — using local data.');
      rethrow;
    } on http.ClientException catch (e) {
      _setStatus(ConnectionStateKind.offline, message: 'Offline: ${e.message}');
      rethrow;
    }
  }

  Future<http.Response> getAuthenticated(String path, {Duration timeout = const Duration(seconds: 15)}) {
    return _sendWithRetry((base, prefix) {
      return _c.get(_buildUri(base, prefix, path), headers: _headers(base, json: false)).timeout(timeout);
    });
  }

  Future<http.Response> postAuthenticated(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 30),
  }) {
    return _sendWithRetry((base, prefix) {
      return _c
          .post(_buildUri(base, prefix, path), headers: _headers(base), body: jsonEncode(body))
          .timeout(timeout);
    });
  }

  Future<http.Response> deleteAuthenticated(String path, {Duration timeout = const Duration(seconds: 15)}) {
    return _sendWithRetry((base, prefix) {
      return _c.delete(_buildUri(base, prefix, path), headers: _headers(base, json: false)).timeout(timeout);
    });
  }

  /// Signs in and verifies account identity via `GET me`.
  Future<String> testConnection() async {
    _cookies.clear();
    await _login();
    final r = await getAuthenticated('me', timeout: const Duration(seconds: 10));
    if (r.statusCode >= 400) {
      throw HermesAuthException('Authenticated, but /me returned HTTP ${r.statusCode}.', statusCode: r.statusCode);
    }
    final data = jsonDecode(r.body);
    final user = (data is Map ? data['user'] : null) as Map?;
    final uname = '${user?['username'] ?? await username}';
    final display = '${user?['display_name'] ?? uname}';
    _setStatus(ConnectionStateKind.connected, username: uname, displayName: display, message: 'Connected as $display');
    return 'Connected to Assimilis V2 as $display ($uname).';
  }
}
