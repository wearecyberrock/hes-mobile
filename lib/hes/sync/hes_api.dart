import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../assimilis/links/hermes_link.dart';
import '../native/hes_native.dart';
import '../signals/phone_signals.dart';
import '../wahgwan/laptop_link.dart';

/// The pairing bundle Assimilis shows once under HES → Connect → Pair a device.
class HesPairing {
  final String serverUrl, fallbackUrl, deviceId, token, hmacSecret;
  const HesPairing({required this.serverUrl, this.fallbackUrl = '', required this.deviceId, required this.token, required this.hmacSecret});

  /// Reads the JSON the dashboard copies: {server_url, fallback_url, device_id, token, hmac_secret}.
  static HesPairing parse(String text) {
    final t = text.trim();
    final start = t.indexOf('{');
    final end = t.lastIndexOf('}');
    if (start < 0 || end <= start) throw const FormatException('Paste the whole pairing JSON from Assimilis (HES → Connect).');
    final Object? decoded;
    try {
      decoded = jsonDecode(t.substring(start, end + 1));
    } catch (_) {
      throw const FormatException('That is not valid pairing JSON. Copy it again with "Copy Pairing JSON".');
    }
    if (decoded is! Map) throw const FormatException('That is not a pairing bundle.');
    final raw = decoded;
    String s(String k) => '${raw[k] ?? ''}'.trim();
    final p = HesPairing(serverUrl: _url(s('server_url')), fallbackUrl: _url(s('fallback_url')), deviceId: s('device_id'), token: s('token'), hmacSecret: s('hmac_secret'));
    if (!p.token.startsWith('hes_') || p.token.length < 20) throw const FormatException('The bundle has no device token (hes_…).');
    if (p.deviceId.isEmpty || p.hmacSecret.isEmpty) throw const FormatException('The bundle is missing the device id or secret.');
    if (p.serverUrl.isEmpty && p.fallbackUrl.isEmpty) throw const FormatException('The bundle has no server address.');
    return p;
  }

  static String _url(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return '';
    if (!u.contains('://')) u = 'http://$u';
    return u.replaceAll(RegExp(r'/+$'), '');
  }

  List<String> get urls => {serverUrl, fallbackUrl}.where((u) => u.isNotEmpty && !HermesLink.isGone(u)).toList();

  Map<String, String> toJson() => {'server_url': serverUrl, 'fallback_url': fallbackUrl, 'device_id': deviceId, 'token': token, 'hmac_secret': hmacSecret};
}

/// A popup Assimilis sent to this phone, checked against the device's HMAC secret.
class HesPopup {
  final String id, title, text, mode, questTitle;
  final int lockSeconds, expiresAt;
  final bool forceExit;
  const HesPopup(this.id, this.title, this.text, this.mode, this.questTitle, this.lockSeconds, this.expiresAt, this.forceExit);
}

/// HES ↔ the Assimilis HES API (`/assimilis-api/v1/hes/…`, Bearer `hes_` device token): the phone's daily signals
/// go up as telemetry, and Assimilis's own reflex popups come down. Works on Desktop Assimilis over LAN/Tailscale
/// and on the VPS alike. Separate from the chat link: a revoked device token never touches the chat login.
class HesApi {
  HesApi._();
  static final HesApi instance = HesApi._();

  static const _secure = FlutterSecureStorage();
  static const _kPairing = 'hes_api_pairing';
  static const batch = 250; // the server's MAX_BATCH_ITEMS

  @visibleForTesting
  /// An address nobody answers is given up after 8 seconds, not the whole wait for a model's answer.
  http.Client client = IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 8));
  @visibleForTesting
  HesPairing? debugPairing;

  HesPairing? _cached;

  Future<HesPairing?> get pairing async {
    if (debugPairing != null) return debugPairing;
    if (_cached != null) return _cached;
    try {
      final raw = await _secure.read(key: _kPairing);
      if (raw == null || raw.isEmpty) return null;
      final p = HesPairing.parse(raw);
      if (p.urls.isEmpty) {
        await unpair(); // it only knew a server that no longer exists
        return null;
      }
      return _cached = p;
    } catch (_) {
      return null; // no secure storage (tests) or a damaged entry: unpaired
    }
  }

  Future<bool> get paired async => (await pairing) != null;

  /// True when some HES lends its models to this phone: a paired one, or the laptop linked in the Wahgwan tab.
  Future<bool> get lends async => await paired || await LaptopLink.instance.paired;

  /// Saves the bundle after checking it works. Returns a line for the user.
  Future<String> pair(String bundle) async {
    final p = HesPairing.parse(bundle);
    final r = await _call(p, 'GET', 'devices');
    final devices = (r['devices'] as List?)?.whereType<Map>().toList() ?? const [];
    final me = devices.where((d) => d['id'] == p.deviceId).firstOrNull;
    if (debugPairing == null) await _secure.write(key: _kPairing, value: jsonEncode(p.toJson()));
    _cached = p;
    if (debugPairing == null) await HesNative.popupWatch(watchJson(p));
    return 'Paired with Assimilis as ${me?['name'] ?? p.deviceId}.';
  }

  Future<void> unpair() async {
    _cached = null;
    await _secure.delete(key: _kPairing);
    await HesNative.popupWatch(null);
  }

  /// One request, trying the LAN address first and then the fallback. Throws a readable message.
  Future<Map<String, dynamic>> _call(HesPairing p, String method, String path, [Map<String, dynamic>? body]) =>
      _request(p, method, '/assimilis-api/v1/hes/$path', body);

  Future<Map<String, dynamic>> _request(HesPairing p, String method, String fullPath, Map<String, dynamic>? body,
      {Duration timeout = const Duration(seconds: 20)}) async {
    Object? last;
    for (final base in p.urls) {
      final uri = Uri.parse('$base$fullPath');
      try {
        final headers = {'Authorization': 'Bearer ${p.token}', if (body != null) 'Content-Type': 'application/json'};
        final r = await (method == 'GET' ? client.get(uri, headers: headers) : client.post(uri, headers: headers, body: jsonEncode(body ?? const {})))
            .timeout(timeout);
        if (r.statusCode == 401) throw const HesApiError('Assimilis no longer knows this phone (device removed). Pair it again.', fatal: true);
        if (r.statusCode == 413) throw const HesApiError('Assimilis refused the upload as too large.');
        Map<String, dynamic> j;
        try {
          j = (jsonDecode(utf8.decode(r.bodyBytes)) as Map).cast<String, dynamic>();
        } catch (_) {
          throw HesApiError('Assimilis answered HTTP ${r.statusCode} without JSON at $base (is the HES API on?).');
        }
        final err = j['error'] is Map ? (j['error'] as Map)['message'] : j['error'];
        if (r.statusCode >= 400) throw HesApiError('Assimilis: ${err ?? j['message'] ?? 'HTTP ${r.statusCode}'}');
        return j;
      } on HesApiError catch (e) {
        if (e.fatal) rethrow;
        last = e;
        if (!e.message.contains('without JSON')) rethrow; // the server answered: no point trying the other address
      } catch (e) {
        last = HesApiError('Could not reach $base ($e).');
      }
    }
    throw last ?? const HesApiError('No Assimilis address in the pairing.');
  }

  /// Sends the items in batches the server accepts. Returns how many were accepted.
  Future<({int accepted, int scrubbed})> pushTelemetry(List<Map<String, dynamic>> items) async {
    final p = await pairing;
    if (p == null) throw const HesApiError('Not paired with the Assimilis HES API.');
    var accepted = 0, scrubbed = 0;
    for (var i = 0; i < items.length; i += batch) {
      final part = items.sublist(i, (i + batch).clamp(0, items.length));
      final r = await _call(p, 'POST', 'telemetry', {'items': part, 'device_id': p.deviceId, 'platform': 'android'});
      final t = (r['telemetry'] as Map?) ?? const {};
      accepted += (t['accepted'] as num?)?.toInt() ?? 0;
      scrubbed += (t['scrubbed'] as num?)?.toInt() ?? 0;
    }
    return (accepted: accepted, scrubbed: scrubbed);
  }

  /// Pending popups for this phone whose signature checks out. Unsigned or altered ones are dropped.
  Future<List<HesPopup>> pendingPopups() async {
    final p = await pairing;
    if (p == null) return const [];
    final r = await _call(p, 'GET', 'popups?status=pending&device_id=${Uri.encodeQueryComponent(p.deviceId)}&limit=10');
    final out = <HesPopup>[];
    for (final raw in ((r['popups'] as List?) ?? const []).whereType<Map>()) {
      final m = raw.cast<String, dynamic>();
      if (!verify(m, p.hmacSecret)) {
        debugPrint('[HES api] dropped popup ${m['id']}: bad signature');
        continue;
      }
      if (m['target_platform'] != null && !{'all', 'android'}.contains('${m['target_platform']}')) continue;
      out.add(HesPopup('${m['id']}', '${m['title'] ?? 'HES'}', '${m['fallback_text'] ?? ''}', '${m['mode'] ?? 'soft'}', '${m['quest_title'] ?? ''}',
          (m['lock_seconds'] as num?)?.toInt() ?? 0, (m['expires_at'] as num?)?.toInt() ?? 0, m['force_exit_app'] == true));
    }
    return out;
  }

  /// Tells Assimilis what happened to a popup: dismiss, snooze, accept_quest, complete.
  Future<void> popupAction(String id, String action) async {
    final p = await pairing;
    if (p == null) return;
    await _call(p, 'POST', 'popups/${Uri.encodeComponent(id)}/action', {'action': action});
  }

  // ── The Assimilis Link: shared models (server: api/assimilis_link.py) ──

  /// Where the Link's OpenAI-compatible API lives on every Assimilis (Desktop and VPS) and on a lending phone.
  static const linkPath = '/assimilis-api/v1/link/v1';

  /// The models your paired Assimilis lends to this phone ("assimilis" is its default model).
  Future<List<String>> linkModels() async {
    final p = await pairing;
    if (p == null && !await LaptopLink.instance.paired) throw const HesApiError('Not paired with Assimilis.');
    final r = await _laptopFirst((l) => l.ask('GET', '$linkPath/models'), p == null ? null : () => _request(p, 'GET', '$linkPath/models', null));
    return [for (final m in ((r['data'] as List?) ?? const []).whereType<Map>()) '${m['id']}'];
  }

  /// The laptop linked in Wahgwan answers first; an older pairing only when the laptop is off or not linked.
  static Future<Map<String, dynamic>> _laptopFirst(Future<Map<String, dynamic>> Function(LaptopLink) laptop, Future<Map<String, dynamic>> Function()? old) async {
    if (old == null) return laptop(LaptopLink.instance);
    if (!await LaptopLink.instance.paired) return old();
    try {
      return await laptop(LaptopLink.instance);
    } on LaptopError catch (e) {
      if (!e.away) rethrow;
      return old();
    }
  }

  /// One turn on your paired Assimilis's own models: [messages] are OpenAI chat messages (system, history, user).
  /// The phone's history and HES brief go with it, so the answer is the same as asking it on that machine.
  Future<String> linkChat(List<Map<String, dynamic>> messages, {String model = 'assimilis', Duration timeout = const Duration(seconds: 120)}) async {
    final p = await pairing;
    if (p == null && !await LaptopLink.instance.paired) throw const HesApiError('Not paired with Assimilis.');
    final turn = {'model': model, 'messages': messages, 'temperature': 0.4};
    final r = await _laptopFirst((l) => l.ask('POST', '$linkPath/chat/completions', turn, timeout),
        p == null ? null : () => _request(p, 'POST', '$linkPath/chat/completions', turn, timeout: timeout));
    final choices = (r['choices'] as List?) ?? const [];
    final first = choices.isEmpty ? null : choices.first;
    final message = first is Map ? first['message'] : null;
    final text = message is Map ? '${message['content'] ?? ''}' : '';
    if (text.trim().isEmpty) throw const HesApiError('Assimilis gave an empty answer.');
    return text;
  }

  /// The code that lets an Assimilis borrow this phone's on-phone Core: the same shape as a pairing code.
  static String lendCode({required String url, required String token, required String deviceId}) =>
      const JsonEncoder.withIndent('  ').convert({'server_url': url, 'fallback_url': '', 'device_id': deviceId, 'token': token, 'hmac_secret': ''});

  // ── Pure parts (tested) ──

  /// What the background popup check (Android, `HesPopupWatch.kt`) needs: the addresses in the order to try them,
  /// the device token and the popup secret. Nothing else of the pairing goes to the native side.
  static String watchJson(HesPairing p) =>
      jsonEncode({'urls': p.urls, 'token': p.token, 'device_id': p.deviceId, 'hmac_secret': p.hmacSecret});

  /// The string Assimilis signs (organelle/hes/popups.py `canonical_popup_string`).
  static String canonical(Map<String, dynamic> p) {
    int n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? 0}') ?? 0;
    return [
      '${p['id'] ?? ''}',
      '${p['mode'] ?? 'soft'}',
      p['force_exit_app'] == true ? '1' : '0',
      '${n(p['lock_seconds'])}',
      '${n(p['expires_at'])}',
      '${p['html'] ?? ''}',
      '${p['fallback_text'] ?? ''}',
    ].join('|');
  }

  static bool verify(Map<String, dynamic> popup, String secret) {
    final sig = '${popup['hmac_sig'] ?? ''}';
    if (sig.isEmpty || secret.isEmpty) return false;
    final want = Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(canonical(popup))).toString();
    if (want.length != sig.length) return false;
    var diff = 0;
    for (var i = 0; i < want.length; i++) {
      diff |= want.codeUnitAt(i) ^ sig.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Password managers and authenticator apps: never reported, not even their names.
  static const _private = ['bitwarden', 'onepassword', '1password', 'keepass', 'lastpass', 'dashlane', 'authenticator', 'authy', 'proton.pass', 'enpass', 'nordpass', 'roboform'];
  static bool private(String pkg) => _private.any(pkg.toLowerCase().contains);

  /// Telemetry since the last push. The server adds every batch into its daily totals and logs each sleep, so:
  /// app time and unlocks go once per finished day (after [after]; the running day never), and a night's sleep goes
  /// once, as soon as it is over (after [sleepAfter]). Returns the items and the two new cursors.
  static ({List<Map<String, dynamic>> items, String through, String sleepThrough}) itemsFor(
    List<DaySignals> days, {
    String after = '',
    String sleepAfter = '',
    DateTime? now,
    Map<String, String> labels = const {},
    List<({DateTime at, String host})> blocked = const [],
  }) {
    final t = now ?? DateTime.now();
    final out = <Map<String, dynamic>>[];
    var through = after, sleepThrough = sleepAfter;
    for (final d in days) {
      final p = d.date.split('-').map(int.tryParse).toList();
      if (p.length != 3 || p.contains(null) || !d.complete) continue;
      if (d.date.compareTo(sleepAfter) > 0 && d.sleepMin != null && d.sleepEnd != null && t.difference(d.sleepEnd!).inMinutes >= 30) {
        out.add({'kind': 'health', 'at': d.sleepEnd!.millisecondsSinceEpoch / 1000, 'sleep_hours': (d.sleepMin! / 60 * 100).round() / 100});
        if (d.date.compareTo(sleepThrough) > 0) sleepThrough = d.date;
      }
      final dayEnd = DateTime(p[0]!, p[1]!, p[2]! + 1, 4);
      if (d.date.compareTo(after) <= 0 || t.isBefore(dayEnd)) continue; // already sent, or still running
      final noon = DateTime(p[0]!, p[1]!, p[2]!, 12).millisecondsSinceEpoch / 1000;
      final apps = d.apps.entries.where((e) => e.value > 0 && !private(e.key)).toList()..sort((a, b) => b.value.compareTo(a.value));
      for (final e in apps.take(25)) {
        out.add({'kind': 'app_usage', 'at': noon, 'package': e.key, 'app': labels[e.key] ?? e.key, 'minutes': e.value.clamp(0, 1440)});
      }
      for (var i = 0; i < d.unlocks.clamp(0, 200); i++) {
        out.add({'kind': 'screen_event', 'at': noon, 'action': 'unlock'});
      }
      for (final b in blocked.where((b) => _dayKey(b.at) == d.date).take(20)) {
        out.add({'kind': 'browser_url', 'at': b.at.millisecondsSinceEpoch / 1000, 'domain': b.host, 'title': 'Blocked by HES Website Shield', 'minutes': 0});
      }
      if (d.date.compareTo(through) > 0) through = d.date;
    }
    return (items: out, through: through, sleepThrough: sleepThrough);
  }

  static String _dayKey(DateTime t) {
    final s = t.subtract(const Duration(hours: 4));
    return '${s.year}-${s.month.toString().padLeft(2, '0')}-${s.day.toString().padLeft(2, '0')}';
  }
}

class HesApiError implements Exception {
  final String message;
  final bool fatal;
  const HesApiError(this.message, {this.fatal = false});
  @override
  String toString() => message;
}
