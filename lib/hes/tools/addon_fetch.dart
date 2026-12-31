import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../engine/addon_perms.dart';

/// HES fetches for add-ons: map tiles and pictures. The add-on never touches the network (its content policy is
/// `connect-src 'none'`); HES downloads, checks and hands back `data:` URLs.
class AddonFetch {
  AddonFetch._();

  static const userAgent = 'HES-mobile/7 (Agentsar Life OS; +https://github.com/wearecyberrock/hes-mobile)';
  static const maxImageBytes = 2 * 1024 * 1024;
  static const imageTypes = {'image/png', 'image/jpeg', 'image/jpg', 'image/gif', 'image/webp', 'image/avif', 'image/bmp'};

  static http.Client client = http.Client();

  static String dataUrl(String mime, List<int> bytes) => 'data:$mime;base64,${base64Encode(bytes)}';

  /// Reads at most [max] bytes of a response, or throws.
  static Future<Uint8List> _read(http.StreamedResponse r, int max) async {
    final len = r.contentLength;
    if (len != null && len > max) throw Exception('too big (${(len / 1024).ceil()} KB; the limit is ${max ~/ 1024} KB)');
    final b = BytesBuilder(copy: false);
    await for (final chunk in r.stream) {
      b.add(chunk);
      if (b.length > max) throw Exception('too big (over ${max ~/ 1024} KB)');
    }
    return b.takeBytes();
  }

  /// A picture from the web, as a data: URL. Only https, never the phone or the home network (also after a
  /// redirect), only image types, at most [maxImageBytes].
  static Future<({String dataUrl, int bytes, String type})> image(String url, {int maxBytes = maxImageBytes, bool Function(Uri)? allowHost}) async {
    var u = Uri.parse(url.trim());
    for (var hop = 0; hop < 4; hop++) {
      final bad = AddonPerms.imageUrlProblem(u.toString());
      if (bad != null) throw Exception(bad);
      if (allowHost != null && !allowHost(u)) throw Exception('that host is not allowed for this add-on');
      final req = http.Request('GET', u)
        ..followRedirects = false
        ..headers['User-Agent'] = userAgent
        ..headers['Accept'] = 'image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8';
      final r = await client.send(req).timeout(const Duration(seconds: 20));
      if (r.isRedirect || (r.statusCode >= 300 && r.statusCode < 400)) {
        final loc = r.headers['location'];
        await r.stream.drain<void>();
        if (loc == null) throw Exception('a redirect with no address');
        u = u.resolve(loc);
        continue;
      }
      if (r.statusCode != 200) {
        await r.stream.drain<void>();
        throw Exception('HTTP ${r.statusCode}');
      }
      final type = (r.headers['content-type'] ?? '').split(';').first.trim().toLowerCase();
      if (!imageTypes.contains(type)) {
        await r.stream.drain<void>();
        throw Exception(type.isEmpty ? 'that is not a picture' : 'that is not a picture ($type)');
      }
      final bytes = await _read(r, maxBytes);
      return (dataUrl: dataUrl(type == 'image/jpg' ? 'image/jpeg' : type, bytes), bytes: bytes.length, type: type);
    }
    throw Exception('too many redirects');
  }
}

/// OpenStreetMap tiles, fetched by HES under the OSM tile policy: a real User-Agent, at most two downloads at a time,
/// every tile cached on the phone for at least a week (served from the cache first), and no bulk prefetching (only
/// tiles an add-on actually draws). The cache is capped at [maxTiles] files; the oldest go first.
class TileCache {
  static const maxTiles = 4000;
  static const fresh = Duration(days: 7);
  static const tileHost = 'tile.openstreetmap.org';

  final Directory dir;
  final http.Client Function() client;
  final DateTime Function() now;
  int _active = 0;
  final List<Completer<void>> _waiting = [];
  int _writes = 0;

  TileCache(this.dir, {http.Client Function()? client, DateTime Function()? now})
      : client = client ?? (() => AddonFetch.client),
        now = now ?? DateTime.now;

  static Uri url(int z, int x, int y) => Uri.https(tileHost, '/$z/$x/$y.png');

  File _file(int z, int x, int y) => File('${dir.path}/$z/$x/$y.png');

  Future<void> _slot() async {
    if (_active < 2) {
      _active++;
      return;
    }
    final c = Completer<void>();
    _waiting.add(c);
    await c.future;
  }

  void _free() {
    if (_waiting.isNotEmpty) {
      _waiting.removeAt(0).complete();
    } else {
      _active--;
    }
  }

  /// The tile's PNG bytes, and whether it came from the cache.
  Future<({Uint8List bytes, bool cached})> tile(int z, int x, int y) async {
    final bad = AddonPerms.tileProblem(z, x, y);
    if (bad != null) throw Exception(bad);
    final f = _file(z, x, y);
    Uint8List? stale;
    if (await f.exists()) {
      final age = now().difference(await f.lastModified());
      final b = await f.readAsBytes();
      if (age < fresh) return (bytes: b, cached: true);
      stale = b;
    }
    await _slot();
    try {
      final req = http.Request('GET', url(z, x, y))..headers['User-Agent'] = AddonFetch.userAgent;
      final r = await client().send(req).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) {
        await r.stream.drain<void>();
        if (stale != null) return (bytes: stale, cached: true);
        throw Exception('the map server answered HTTP ${r.statusCode}');
      }
      final bytes = await AddonFetch._read(r, 512 * 1024);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes, flush: false);
      if (++_writes % 50 == 0) unawaited(trim());
      return (bytes: bytes, cached: false);
    } catch (err) {
      if (stale != null) return (bytes: stale, cached: true);
      rethrow;
    } finally {
      _free();
    }
  }

  /// Deletes the oldest tiles past [maxTiles].
  Future<int> trim({int keep = maxTiles}) async {
    if (!await dir.exists()) return 0;
    final files = <(File, DateTime)>[];
    await for (final e in dir.list(recursive: true)) {
      if (e is File && e.path.endsWith('.png')) files.add((e, await e.lastModified()));
    }
    if (files.length <= keep) return 0;
    files.sort((a, b) => a.$2.compareTo(b.$2));
    var n = 0;
    for (final f in files.take(files.length - keep)) {
      try {
        await f.$1.delete();
        n++;
      } catch (_) {}
    }
    return n;
  }

  Future<({int tiles, int bytes})> size() async {
    if (!await dir.exists()) return (tiles: 0, bytes: 0);
    var n = 0, b = 0;
    await for (final e in dir.list(recursive: true)) {
      if (e is File && e.path.endsWith('.png')) {
        n++;
        b += await e.length();
      }
    }
    return (tiles: n, bytes: b);
  }
}

/// The phone side of the capabilities, so the dispatcher can be tested with fakes.
class AddonIo {
  final Future<Map<String, dynamic>?> Function() location;
  final Future<({Uint8List bytes, bool cached})> Function(int z, int x, int y) tile;
  final Future<({String dataUrl, int bytes, String type})> Function(String url, {bool Function(Uri)? allowHost}) image;
  final Future<List<Map<String, dynamic>>> Function(String query) youtube;
  final Future<bool> Function(Uri url) open;
  final Future<({String dataUrl, int bytes})?> Function() camera;
  final Future<({String name, String type, int bytes, String dataUrl, String? text})?> Function(String accept) pickFile;
  final Future<Map<String, dynamic>> Function(String action, Map<String, dynamic> m)? peer;

  /// Asks the owner to approve [perm] for the add-on named [name]. True = allow, false = deny, null = not now.
  final Future<bool?> Function(String name, String perm) consent;

  /// Popups for an add-on: [cap] is alert | alert_cancel | alert_bump | alerts (HesController does the work).
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> addon, String cap, Map<String, dynamic> m)? popup;

  /// HES's own powers for an add-on: [cap] is one of [AddonCapabilities.powers] (HesAddonGlue does the work).
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> addon, String cap, Map<String, dynamic> m)? power;

  const AddonIo({
    required this.location,
    required this.tile,
    required this.image,
    required this.youtube,
    required this.open,
    required this.camera,
    required this.pickFile,
    required this.consent,
    this.peer,
    this.popup,
    this.power,
  });
}

/// Runs one capability request from an add-on's bridge: checks the permission (asking the owner the first time), the
/// limits, does the work through [AddonIo] and logs it. Always answers with a map: the data, or `{error}`.
class AddonCapabilities {
  final AddonGate gate;
  final AddonIo io;
  final void Function() changed;
  final Map<String, Future<bool?>> _asking = {};

  AddonCapabilities(this.gate, this.io, {required this.changed});

  /// The bridge message `cap` names, to the permission it needs.
  static const capPerm = {
    'location': 'location',
    'tile': 'map_tiles',
    'map_tiles': 'map_tiles',
    'image': 'web_images',
    'web_images': 'web_images',
    'youtube': 'youtube',
    'youtube_open': 'youtube',
    'camera': 'camera',
    'file': 'files',
    'files': 'files',
    'peer_host': 'multiplayer',
    'peer_scan': 'multiplayer',
    'peer_join': 'multiplayer',
    'peer_send': 'multiplayer',
    'peer_leave': 'multiplayer',
    'alert': 'alerts',
    'alert_cancel': 'alerts',
    'alert_bump': 'alerts',
    'alerts': 'alerts',
    ...powers,
  };

  /// The bridge messages that reach HES itself.
  static const powers = {
    'calendar': 'calendar',
    'do': 'actions',
    'later': 'actions',
    'read': 'my_data',
    'drive_save': 'drive',
    'drive_read': 'drive',
    'home': 'home',
    'background': 'background',
  };

  /// Makes sure the owner decided on [perm]; asks once when they have not. Returns null when it may go on.
  Future<String?> _approved(Map<String, dynamic> addon, String perm) async {
    final st = AddonPerms.status(addon, perm);
    if (st == 'granted') return null;
    if (st == 'undeclared') return '${AddonPerms.labels[perm]} is not one of this add-on\'s permissions';
    if (st == 'denied') return '${AddonPerms.labels[perm]} is turned off for this add-on (its settings can turn it on)';
    // Many tiles ask at once: one question to the owner, and every waiting request gets the answer.
    final key = '${addon['id'] ?? addon['name']}|$perm';
    final first = !_asking.containsKey(key);
    final ask = _asking.putIfAbsent(key, () => io.consent('${addon['name'] ?? 'This add-on'}', perm));
    try {
      final ok = await ask;
      if (ok == null) return '${AddonPerms.labels[perm]} was not approved yet';
      if (first) {
        AddonPerms.decide(addon, perm, allow: ok, at: gate.now());
        changed();
      }
      return ok ? null : '${AddonPerms.labels[perm]} was refused by the owner';
    } finally {
      if (first) _asking.remove(key);
    }
  }

  /// [silent]: the add-on runs while closed, so nothing may be asked: what was not approved before is refused.
  Future<Map<String, dynamic>> handle(Map<String, dynamic> addon, Map<String, dynamic> m, {bool silent = false}) async {
    final cap = '${m['cap'] ?? ''}';
    final perm = capPerm[cap];
    if (perm == null) return {'error': 'unknown capability "$cap"'};
    final what = switch (cap) {
      'tile' || 'map_tiles' => '${m['z']}/${m['x']}/${m['y']}',
      'image' || 'web_images' || 'youtube_open' => '${m['url'] ?? ''}',
      'youtube' => '${m['q'] ?? ''}',
      'file' || 'files' => '${m['accept'] ?? 'any'}',
      'alert' => '${(m['spec'] is Map ? (m['spec'] as Map)['title'] : null) ?? ''}',
      'alert_cancel' || 'alert_bump' => '${m['alert'] ?? ''}',
      'do' || 'later' => '${(m['action'] is Map ? (m['action'] as Map)['type'] : null) ?? cap}',
      'read' => '${m['what'] ?? ''}',
      'home' => '${m['text'] ?? ''}',
      _ => cap,
    };
    // Cheap checks first, so a bad request never bothers the owner.
    String? bad;
    if (perm == 'map_tiles') bad = AddonPerms.tileProblem(m['z'], m['x'], m['y']);
    if (perm == 'web_images') bad = AddonPerms.imageUrlProblem(what);
    if (cap == 'youtube_open' && AddonPerms.youtubeLink(what) == null) bad = 'only YouTube links open in YouTube';
    if (cap == 'youtube' && what.trim().isEmpty) bad = 'search for what?';
    // A YouTube thumbnail counts as YouTube, not as a web image.
    var p = perm;
    if (perm == 'web_images' && bad == null && AddonPerms.status(addon, 'web_images') != 'granted') {
      final host = Uri.parse(what).host.toLowerCase();
      if (AddonPerms.youtubeImageHosts.contains(host) && AddonPerms.status(addon, 'youtube') == 'granted') p = 'youtube';
    }
    if (bad != null) {
      gate.log(addon, p, what, ok: false, result: bad);
      return {'error': bad};
    }
    final refused = (silent && AddonPerms.status(addon, p) == 'ask' ? '${AddonPerms.labels[p]} was not approved yet: open the add-on once' : await _approved(addon, p)) ?? gate.take(addon, p);
    if (refused != null) {
      gate.log(addon, p, what, ok: false, result: refused);
      changed();
      return {'error': refused};
    }
    try {
      final out = powers.containsKey(cap)
          ? await (io.power ?? (throw Exception('that is not available here')))(addon, cap, {...m, if (silent) 'silent': true})
          : perm == 'alerts'
              ? await _popup(addon, cap, m)
              : await _run(cap, m, what, p);
      final bytes = (out['bytes'] as num?)?.toInt() ?? 0;
      gate.log(addon, p, what, ok: true, result: '${out['cached'] == true ? 'from the cache' : 'ok'}', bytes: bytes);
      changed();
      return out;
    } catch (err) {
      final msg = '$err'.replaceFirst('Exception: ', '');
      gate.log(addon, p, what, ok: false, result: msg);
      changed();
      return {'error': msg};
    }
  }

  Future<Map<String, dynamic>> _popup(Map<String, dynamic> addon, String cap, Map<String, dynamic> m) async {
    final p = io.popup;
    if (p == null) throw Exception('popups are not available here');
    return p(addon, cap, m);
  }

  Future<Map<String, dynamic>> _run(String cap, Map<String, dynamic> m, String what, String perm) async {
    switch (cap) {
      case 'location':
        final l = await io.location();
        if (l == null || l['lat'] == null) throw Exception('no location fix (is Location on, and allowed for HES?)');
        return {
          'lat': l['lat'],
          'lng': l['lng'] ?? l['lon'],
          if (l['accuracyM'] != null) 'accuracyM': l['accuracyM'],
          if (l['ageMin'] != null) 'ageMin': l['ageMin'],
          if (l['altitudeM'] != null) 'altitudeM': l['altitudeM'],
          if (l['speedKmh'] != null) 'speedKmh': l['speedKmh'],
          if (l['bearing'] != null) 'bearing': l['bearing'],
        };
      case 'tile' || 'map_tiles':
        final t = await io.tile((m['z'] as num).toInt(), (m['x'] as num).toInt(), (m['y'] as num).toInt());
        return {'url': AddonFetch.dataUrl('image/png', t.bytes), 'attribution': AddonPerms.osmAttribution, 'cached': t.cached, 'bytes': t.bytes.length};
      case 'image' || 'web_images':
        final r = await io.image(what, allowHost: perm == 'youtube' ? (u) => AddonPerms.youtubeImageHosts.contains(u.host.toLowerCase()) : null);
        return {'url': r.dataUrl, 'type': r.type, 'bytes': r.bytes};
      case 'youtube':
        final hits = await io.youtube(what.trim());
        return {'results': hits};
      case 'youtube_open':
        final ok = await io.open(AddonPerms.youtubeLink(what)!);
        return {'opened': ok};
      case 'camera':
        final c = await io.camera();
        if (c == null) return {'cancelled': true};
        return {'url': c.dataUrl, 'bytes': c.bytes};
      case 'peer_host' || 'peer_scan' || 'peer_join' || 'peer_send' || 'peer_leave':
        final fn = io.peer;
        if (fn == null) return {'ok': false, 'error': 'Local multiplayer bridge is unavailable here.'};
        return fn(cap, m);
      default: // files
        final f = await io.pickFile('${m['accept'] ?? ''}');
        if (f == null) return {'cancelled': true};
        return {'name': f.name, 'type': f.type, 'bytes': f.bytes, 'url': f.dataUrl, if (f.text != null) 'text': f.text};
    }
  }
}
