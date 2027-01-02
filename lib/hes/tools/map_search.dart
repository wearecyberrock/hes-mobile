import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../engine/places.dart';
import 'serp.dart';

/// A shop, office, school… on the map.
class Spot {
  final String name, kind, address, extra;
  final double lat, lng;
  const Spot(this.name, this.kind, this.lat, this.lng, {this.address = '', this.extra = ''});
  Map<String, dynamic> toJson() => {'n': name, 'k': kind, 'y': lat, 'x': lng, if (address.isNotEmpty) 'a': address, if (extra.isNotEmpty) 'e': extra};
  factory Spot.fromJson(Map j) => Spot('${j['n']}', '${j['k'] ?? ''}', (j['y'] as num).toDouble(), (j['x'] as num).toDouble(), address: '${j['a'] ?? ''}', extra: '${j['e'] ?? ''}');
  double from(double a, double b) => Places.metres(lat, lng, a, b);
  String line(double? a, double? b) => [name, if (kind.isNotEmpty) kind, if (a != null && b != null) Places.far(from(a, b)), if (address.isNotEmpty) address, if (extra.isNotEmpty) extra].join(' · ');
}

/// Finding places. The offline list first (one download of everything with a name around the player), then Google Maps
/// when the player set a SerpApi key, then OpenStreetMap, which is free. Only the search words and a rounded position
/// go out, and only when the player asks.
class MapSearch {
  static http.Client client = http.Client();
  static const _ua = {'User-Agent': 'HES-app/1.0'};
  static const mirrors = ['https://overpass-api.de/api/interpreter', 'https://overpass.private.coffee/api/interpreter', 'https://overpass.kumi.systems/api/interpreter'];
  static Directory? debugDir;

  static List<Spot>? _saved;
  static Future<File> _file() async => File('${(debugDir ?? await getApplicationSupportDirectory()).path}/hes_map.json');

  static Future<List<Spot>> saved() async {
    if (_saved != null) return _saved!;
    try {
      final f = await _file();
      final j = await f.exists() ? jsonDecode(await f.readAsString()) as List : const [];
      return _saved = [for (final x in j) if (x is Map) Spot.fromJson(x)];
    } catch (_) {
      return _saved = [];
    }
  }

  static void forget() => _saved = null;

  static double _r(double v) => (v * 1000).round() / 1000; // about 100 m

  static String kindOf(Map tags) {
    for (final k in ['shop', 'amenity', 'office', 'tourism', 'leisure', 'healthcare', 'craft', 'historic', 'place', 'highway']) {
      final v = '${tags[k] ?? ''}';
      if (v.isNotEmpty) return v == 'yes' ? k : v.replaceAll('_', ' ');
    }
    return '';
  }

  static List<Spot> parseOverpass(String body) {
    final j = jsonDecode(body);
    final out = <Spot>[], seen = <String>{};
    for (final e in (j is Map && j['elements'] is List ? j['elements'] as List : const [])) {
      if (e is! Map || e['tags'] is! Map) continue;
      final t = e['tags'] as Map, c = e['center'] is Map ? e['center'] as Map : e;
      if ('${t['name'] ?? ''}'.isEmpty || c['lat'] is! num || c['lon'] is! num) continue;
      final s = Spot('${t['name']}', kindOf(t), (c['lat'] as num).toDouble(), (c['lon'] as num).toDouble(),
          address: [t['addr:housenumber'], t['addr:street']].where((x) => x != null).join(' '), extra: [if (t['opening_hours'] != null) 'open ${t['opening_hours']}', if (t['phone'] != null) '${t['phone']}'].join(' · '));
      if (seen.add('${s.name}|${s.lat.toStringAsFixed(3)}|${s.lng.toStringAsFixed(3)}')) out.add(s);
    }
    return out;
  }

  static Future<List<Spot>> _overpass(String q, Duration wait) async {
    Object? last;
    for (final m in mirrors) {
      try {
        final r = await client.post(Uri.parse(m), headers: _ua, body: {'data': q}).timeout(wait);
        if (r.statusCode == 200 && r.body.trimLeft().startsWith('{')) return parseOverpass(utf8.decode(r.bodyBytes));
        last = 'answered ${r.statusCode}';
      } catch (err) {
        last = err;
      }
    }
    throw Exception('The map did not answer ($last).');
  }

  static String _named(int metres, double lat, double lng) => [for (final k in ['shop', 'amenity', 'office', 'tourism', 'leisure', 'healthcare', 'craft']) 'nwr["name"]["$k"](around:$metres,$lat,$lng);'].join();

  /// Everything with a name within [km], kept on the phone so it works with no internet. Returns how many.
  static Future<int> download(double lat, double lng, {int km = 15}) async {
    final l = await _overpass('[out:json][timeout:90];(${_named(km.clamp(1, 40) * 1000, _r(lat), _r(lng))});out center 20000;', const Duration(seconds: 100));
    if (l.isEmpty) return 0;
    // Another town's download stays: only this area is replaced.
    final keep = [for (final s in await saved()) if (s.from(lat, lng) > km * 1000) s];
    final all = [...keep, ...l], f = await _file(), tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final s in all) s.toJson()]));
    await tmp.rename(f.path);
    _saved = all;
    return l.length;
  }

  /// What is right here, nearest first.
  static Future<List<Spot>> around(double lat, double lng, {int metres = 80}) async {
    List<Spot> cut(List<Spot> l) => (l.where((s) => s.from(lat, lng) <= metres).toList()..sort((a, b) => a.from(lat, lng).compareTo(b.from(lat, lng)))).take(8).toList();
    final off = cut(await saved());
    if (off.isNotEmpty) return off;
    try {
      final l = cut(await _overpass('[out:json][timeout:15];(${_named(metres, lat, lng)});out center 40;', const Duration(seconds: 15)));
      if (l.isNotEmpty) return l;
    } catch (_) {}
    final r = await client.get(Uri.https('nominatim.openstreetmap.org', '/reverse', {'lat': '$lat', 'lon': '$lng', 'format': 'jsonv2', 'zoom': '18'}), headers: _ua).timeout(const Duration(seconds: 15));
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map || j['lat'] == null) return const [];
    return [_nominatim(j)];
  }

  static Spot _nominatim(Map j) {
    final full = '${j['display_name'] ?? ''}', name = '${j['name'] ?? ''}'.isEmpty ? full.split(',').first : '${j['name']}';
    return Spot(name, '${j['type'] ?? ''}'.replaceAll('_', ' '), double.parse('${j['lat']}'), double.parse('${j['lon']}'), address: full.split(', ').skip(1).take(4).join(', '));
  }

  static final _stop = {'a', 'an', 'the', 'in', 'near', 'nearest', 'closest', 'me', 'find', 'place', 'to', 'around', 'here', 'where', 'is', 'for', 'of', 'at'};

  /// Offline: every word must be in the name, kind or address.
  static List<Spot> match(List<Spot> l, String q, double? lat, double? lng) {
    final w = q.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((x) => x.isNotEmpty && !_stop.contains(x)).map((x) => x.length > 4 && x.endsWith('s') ? x.substring(0, x.length - 1) : x).toList();
    if (w.isEmpty) return const [];
    final out = l.where((s) {
      final t = '${s.name} ${s.kind} ${s.address}'.toLowerCase();
      return w.every(t.contains);
    }).toList();
    if (lat != null && lng != null) out.sort((a, b) => a.from(lat, lng).compareTo(b.from(lat, lng)));
    return out.take(8).toList();
  }

  /// Farther than this is not "near me", and no day trip either.
  static const nearby = 100000;

  static final _nearWords = RegExp(r'\s*\b(?:near(?:by| me| here)?|around (?:me|here)|close to me|closest|nearest)\b', caseSensitive: false);

  static Future<List<Spot>> find(String q, {double? lat, double? lng}) async {
    var far = const <Spot>[];
    final off = match(await saved(), q, lat, lng);
    if (off.isNotEmpty && lat != null && off.first.from(lat, lng!) < 5000) return off;
    if (await Serp.instance.ready) {
      try {
        final hits = await Serp.instance.search(lat == null ? q : q.replaceAll(_nearWords, '').trim(), engine: 'maps', near: lat == null ? null : '${_r(lat)},${_r(lng!)}', limit: 8);
        final l = [
          for (final h in hits)
            if (h.extra['lat'] is num && h.extra['lng'] is num)
              Spot(h.title, '${h.extra['type'] ?? ''}', (h.extra['lat'] as num).toDouble(), (h.extra['lng'] as num).toDouble(),
                  address: h.snippet, extra: [if (h.extra['rating'] != null) '★ ${h.extra['rating']}', if (h.extra['hours'] != null) '${h.extra['hours']}', if (h.extra['phone'] != null) '${h.extra['phone']}'].join(' · ')),
        ];
        // The ones that are really near. When all are far ("the Eiffel Tower"), the free map gets a try first.
        final near = lat == null ? l : [for (final s in l) if (s.from(lat, lng!) <= nearby) s];
        if (near.isNotEmpty) return near;
        far = l;
      } catch (_) {
        // out of searches or offline: the free map below
      }
    }
    try {
      final r = await client.get(
          Uri.https('nominatim.openstreetmap.org', '/search', {
            'q': q, 'format': 'jsonv2', 'limit': '8', //
            if (lat != null && lng != null) 'viewbox': '${_r(lng) - 1.5},${_r(lat) + 1.5},${_r(lng) + 1.5},${_r(lat) - 1.5}',
          }),
          headers: _ua).timeout(const Duration(seconds: 15));
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final l = [for (final x in (j is List ? j : const [])) if (x is Map) _nominatim(x)];
      if (lat != null && lng != null) l.sort((a, b) => a.from(lat, lng).compareTo(b.from(lat, lng)));
      if (l.isNotEmpty && (far.isEmpty || l.first.from(lat ?? 0, lng ?? 0) <= nearby)) return l;
    } catch (_) {
      if (off.isEmpty && far.isEmpty) rethrow;
    }
    return off.isNotEmpty ? off : far;
  }

  /// Opens the phone's map app with the way there.
  static Uri go(double lat, double lng, {bool walk = false}) => Uri.parse('google.navigation:q=$lat,$lng${walk ? '&mode=w' : ''}');
}
