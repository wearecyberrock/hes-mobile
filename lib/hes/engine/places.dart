import 'dart:math';

/// A place the player knows, or one HES noticed by itself ([named] false until they say what it is).
class Place {
  String id, name;
  double lat, lng;
  int r; // metres
  bool named;
  int visits, minutes, last;
  Place({required this.id, required this.name, required this.lat, required this.lng, this.r = 100, this.named = true, this.visits = 0, this.minutes = 0, this.last = 0});
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'lat': lat, 'lng': lng, 'r': r, if (!named) 'named': false, 'visits': visits, 'minutes': minutes, 'last': last};
  factory Place.fromJson(Map j) => Place(
      id: '${j['id']}', name: '${j['name'] ?? 'Place'}', lat: (j['lat'] as num?)?.toDouble() ?? 0, lng: (j['lng'] as num?)?.toDouble() ?? 0, r: (j['r'] as num?)?.toInt() ?? 100, //
      named: j['named'] != false, visits: (j['visits'] as num?)?.toInt() ?? 0, minutes: (j['minutes'] as num?)?.toInt() ?? 0, last: (j['last'] as num?)?.toInt() ?? 0);
}

class Visit {
  final String place;
  final int from, to;
  const Visit(this.place, this.from, this.to);
  int get min => ((to - from) / 60000).round();
}

class Trip {
  final String a, b;
  final int from, to, metres;
  final int? steps;
  const Trip(this.a, this.b, this.from, this.to, this.metres, this.steps);
  int get min => max(1, ((to - from) / 60000).round());
  bool get walked => metres / max(1, min) < 110; // under 6.6 km/h
}

/// PLACES: learned on the phone from positions Android hands over when the phone moves (HesPlaces.kt), and kept on the
/// phone only. `ext['places']` the places, `ext['placeVisits']`, `ext['placeTrips']`, `ext['placeTail']` the points of
/// the stop that is still going on.
class Places {
  final Map<String, dynamic> ext;
  Places(this.ext);

  static const near = 120.0; // two points this close are the same stop
  static const stay = 8 * 60000; // shorter than this is passing by
  static const lonely = 40 * 60000; // an unknown spot with a single point

  static double metres(double a, double b, double c, double d) {
    const p = pi / 180;
    final x = sin((c - a) * p / 2), y = sin((d - b) * p / 2);
    return 2 * 6371000 * asin(sqrt(x * x + cos(a * p) * cos(c * p) * y * y));
  }

  static String far(num m) => m < 950 ? '${(m / 10).round() * 10} m' : '${(m / 1000).toStringAsFixed(m < 9500 ? 1 : 0)} km';
  static String span(num min) => min < 60 ? '${min.round()} min' : '${min ~/ 60} h${(min % 60).round() == 0 ? '' : ' ${(min % 60).round()} min'}';

  List<Map> _list(String k) => [for (final x in (ext[k] is List ? ext[k] as List : const [])) if (x is Map) x];

  bool get on => ext['placesOn'] == true;
  set on(bool v) => ext['placesOn'] = v;

  List<Place> get all => [for (final x in _list('places')) Place.fromJson(x)];
  void _save(List<Place> l) => ext['places'] = [for (final p in l) p.toJson()];
  List<Visit> get visits => [for (final x in _list('placeVisits')) Visit('${x['p']}', (x['f'] as num).toInt(), (x['t'] as num).toInt())];
  List<Trip> get trips => [for (final x in _list('placeTrips')) Trip('${x['a']}', '${x['b']}', (x['f'] as num).toInt(), (x['t'] as num).toInt(), (x['m'] as num).toInt(), (x['s'] as num?)?.toInt())];

  Place? byId(String id) => all.where((p) => p.id == id).firstOrNull;

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r"^(my|the|at|to)\s+|['’]s\b|[^a-z0-9 ]"), '').trim();

  Place? find(String q) {
    final t = _norm(q);
    if (t.isEmpty) return null;
    final l = all.where((p) => p.named).toList();
    return all.where((p) => p.id == q).firstOrNull ?? l.where((p) => _norm(p.name) == t).firstOrNull ?? l.where((p) => _norm(p.name).split(' ').contains(t) || (t.length > 3 && _norm(p.name).contains(t))).firstOrNull;
  }

  Place? at(double lat, double lng, {double acc = 0}) {
    final l = [for (final p in all) (p, metres(p.lat, p.lng, lat, lng))].where((x) => x.$2 <= x.$1.r + min(acc, 80)).toList()..sort((a, b) => a.$2.compareTo(b.$2));
    return l.firstOrNull?.$1;
  }

  /// Saves or renames. An unnamed place HES noticed at that spot becomes this one, with its history.
  Place put(String name, double lat, double lng, {required int now}) {
    final l = all, n = name.trim().length > 60 ? name.trim().substring(0, 60) : name.trim();
    var p = l.where((x) => x.named && _norm(x.name) == _norm(n)).firstOrNull;
    final here = l.where((x) => !x.named && metres(x.lat, x.lng, lat, lng) < near).firstOrNull;
    if (p != null) {
      p
        ..lat = lat
        ..lng = lng;
    } else if (here != null) {
      p = here
        ..name = n
        ..named = true;
    } else {
      p = Place(id: 'pl$now', name: n, lat: lat, lng: lng);
      l.add(p);
    }
    _save(l);
    return p;
  }

  bool rename(String id, String name) {
    final l = all, p = l.where((x) => x.id == id).firstOrNull;
    if (p == null || name.trim().isEmpty) return false;
    p
      ..name = name.trim()
      ..named = true;
    _save(l);
    return true;
  }

  /// Forgets a place with its visits, trips and rooms.
  Place? remove(String id) {
    final p = byId(id);
    if (p == null) return null;
    _save(all.where((x) => x.id != id).toList());
    ext['placeVisits'] = _list('placeVisits').where((x) => x['p'] != id).toList();
    ext['placeTrips'] = _list('placeTrips').where((x) => x['a'] != id && x['b'] != id).toList();
    if (ext['rooms'] is Map) (ext['rooms'] as Map).remove(id);
    return p;
  }

  void wipe() {
    for (final k in ['placeVisits', 'placeTrips', 'placeTail']) {
      ext.remove(k);
    }
    _save([for (final p in all.where((p) => p.named)) Place(id: p.id, name: p.name, lat: p.lat, lng: p.lng, r: p.r)]);
  }

  // ── Learning ──

  /// New points [{t, lat, lng, acc, s?}]. Finds the stops, joins them to places, and the ways between them.
  /// Android sends nothing while the phone lies still, so a stop lasts until the first point away from it.
  void learn(List<Map> raw, {required int now}) {
    final pts = [..._list('placeTail'), ...raw].where((x) => x['lat'] is num && x['lng'] is num && x['t'] is num && (x['t'] as num) <= now + 60000).toList()
      ..sort((a, b) => (a['t'] as num).compareTo(b['t'] as num));
    if (pts.isEmpty) return;
    double la(Map x) => (x['lat'] as num).toDouble();
    double ln(Map x) => (x['lng'] as num).toDouble();
    int t(Map x) => (x['t'] as num).toInt();
    double d(Map a, Map b) => metres(la(a), ln(a), la(b), ln(b));
    var i = 0, tail = 0;
    while (i < pts.length) {
      var j = i;
      while (j + 1 < pts.length && d(pts[i], pts[j + 1]) <= near) {
        j++;
      }
      if (j + 1 >= pts.length) {
        tail = i; // still there, as far as is known
        break;
      }
      // They left somewhere between the last point here and the first one away: at 6 m a second, but not before j.
      final out = max(t(pts[j]), t(pts[j + 1]) - (d(pts[j], pts[j + 1]) / 6 * 1000).round());
      // Android may hand over only a few points an hour, so one point on the road followed by silence is no proof of a
      // stop. A place HES knows needs less than a new one.
      final enough = j > i || at(la(pts[i]), ln(pts[i])) != null ? stay : lonely;
      if (out - t(pts[i]) >= enough) {
        final n = j - i + 1, lat = pts.sublist(i, j + 1).fold<double>(0, (a, x) => a + la(x)) / n, lng = pts.sublist(i, j + 1).fold<double>(0, (a, x) => a + ln(x)) / n;
        _stop(lat, lng, t(pts[i]), out, pts, i, j);
        i = j + 1;
      } else {
        i++;
      }
      tail = i;
    }
    ext['placeTail'] = pts.sublist(tail).length > 200 ? pts.sublist(pts.length - 200) : pts.sublist(tail);
  }

  void _stop(double lat, double lng, int from, int to, List<Map> pts, int i, int j) {
    final l = all;
    var p = at(lat, lng, acc: 40);
    p = p == null ? null : l.firstWhere((x) => x.id == p!.id);
    if (p == null) {
      p = Place(id: 'pl$from', name: 'Somewhere new', lat: lat, lng: lng, named: false);
      l.add(p);
    }
    p
      ..visits += 1
      ..minutes += ((to - from) / 60000).round()
      ..last = to;
    _save(l);
    final v = _list('placeVisits'), before = v.lastOrNull;
    if (before != null && before['p'] == p.id && from - (before['t'] as num) < 20 * 60000) {
      v.last = {...before, 't': to}; // stepped out for a moment
    } else {
      if (before != null && before['p'] != p.id && from - (before['t'] as num) < 4 * 3600000) {
        final a = byId('${before['p']}');
        if (a != null) {
          num? sa = ext['placeLastSteps'] is num ? ext['placeLastSteps'] as num : null;
          final sb = pts[i]['s'];
          final steps = sa != null && sb is num && sb >= sa ? (sb - sa).toInt() : null; // the counter starts again after a restart
          final tr = _list('placeTrips')..add({'a': a.id, 'b': p.id, 'f': before['t'], 't': from, 'm': metres(a.lat, a.lng, p.lat, p.lng).round(), 's': ?steps});
          ext['placeTrips'] = tr.length > 800 ? tr.sublist(tr.length - 800) : tr;
        }
      }
      v.add({'p': p.id, 'f': from, 't': to});
    }
    if (pts[j]['s'] is num) ext['placeLastSteps'] = pts[j]['s'];
    ext['placeVisits'] = v.length > 1500 ? v.sublist(v.length - 1500) : v;
    // Places seen once for a short while a month ago are only clutter.
    final old = [for (final x in all) if (!x.named && x.visits < 2 && x.minutes < 25 && to - x.last > 30 * 86400000) x.id];
    old.forEach(remove);
  }

  /// A place without a name that matters enough to ask about, and what it looks like it is.
  ({Place place, String guess})? get ask {
    final asked = {for (final x in (ext['placeAsked'] is List ? ext['placeAsked'] as List : const [])) '$x'};
    final p = (all.where((p) => !p.named && !asked.contains(p.id) && (p.visits >= 3 || p.minutes >= 240)).toList()..sort((a, b) => b.minutes.compareTo(a.minutes))).firstOrNull;
    return p == null ? null : (place: p, guess: guess(p.id));
  }

  void asked(String id) => ext['placeAsked'] = [...(ext['placeAsked'] is List ? ext['placeAsked'] as List : const []), id];

  /// "home" for where the nights are, "school or work" for weekday daytimes, else "".
  String guess(String id) {
    var night = 0, day = 0, n = 0;
    for (final v in visits.where((v) => v.place == id)) {
      n++;
      for (var x = v.from; x < v.to; x += 3600000) {
        final h = DateTime.fromMillisecondsSinceEpoch(x);
        if (h.hour < 5) night++;
        if (h.weekday < 6 && h.hour >= 9 && h.hour < 15) day++;
      }
    }
    if (night >= 6 && find('home') == null) return 'Home';
    return n >= 3 && day >= 9 ? 'school or work' : '';
  }

  // ── Knowing ──

  /// How long the way from [a] to [b] usually takes, from their own trips. Trips near [hour] count when there are enough.
  ({int min, int slow, int? steps, int times, bool walked, int metres})? usual(String a, String b, {int? hour}) {
    var l = trips.where((t) => t.a == a && t.b == b && t.min < 240).toList();
    if (l.isEmpty) return null;
    if (hour != null) {
      final same = l.where((t) => (DateTime.fromMillisecondsSinceEpoch(t.from).hour - hour).abs() <= 1).toList();
      if (same.length >= 3) l = same;
    }
    final m = [for (final t in l) t.min]..sort(), s = [for (final t in l) ?t.steps]..sort();
    return (min: m[m.length ~/ 2], slow: m[min(m.length - 1, (m.length * 0.85).floor())], steps: s.isEmpty ? null : s[s.length ~/ 2], times: l.length, walked: l.where((t) => t.walked).length * 2 > l.length, metres: l.last.metres);
  }

  /// When to leave [a] to be at [b] at [at]: the slow day's time and 5 minutes to spare.
  DateTime? leaveBy(String a, String b, DateTime at) {
    final u = usual(a, b, hour: at.hour);
    return u == null ? null : at.subtract(Duration(minutes: u.slow + 5));
  }

  String way(Place a, Place b, {int? hour}) {
    final u = usual(a.id, b.id, hour: hour);
    if (u == null) {
      final m = metres(a.lat, a.lng, b.lat, b.lng);
      return '${b.name} is ${far(m)} from ${a.name} in a straight line. I have not seen you make that trip yet, so I cannot say how long it takes you.';
    }
    return '${a.name} to ${b.name}: usually ${span(u.min)}${u.slow > u.min + 3 ? ', on a slow day ${span(u.slow)}' : ''}${u.steps != null && u.walked ? ', about ${u.steps} steps' : ''} (${u.times} trip${u.times == 1 ? '' : 's'}${u.walked ? ', on foot' : ''}).';
  }

  /// Where they were on [d], in order.
  List<Visit> dayOf(DateTime d) {
    final a = DateTime(d.year, d.month, d.day).millisecondsSinceEpoch, b = DateTime(d.year, d.month, d.day + 1).millisecondsSinceEpoch;
    return visits.where((v) => v.to > a && v.from < b).toList();
  }

  String brief(({double lat, double lng, double acc})? here) {
    final l = all.where((p) => p.named).toList()..sort((a, b) => b.last.compareTo(a.last));
    if (l.isEmpty) return '';
    final p = here == null ? null : at(here.lat, here.lng, acc: here.acc);
    return 'PLACES they saved: ${l.take(12).map((x) => x.name).join(', ')}${p == null ? '' : '. They are at ${p.named ? p.name : 'a place without a name'} now'}';
  }
}

/// ROOMS: a home HES was taught by walking through it. Each room keeps Wi-Fi fingerprints; each walk keeps its steps.
/// `ext['rooms'] = {placeId: {rooms: {name: {prints: [{id: dBm}]}}, walks: [{a, b, steps, sec, turns, n}]}}`
class Rooms {
  final Map<String, dynamic> ext;
  final String place;
  Rooms(this.ext, this.place);

  Map<String, dynamic> get _all => ext['rooms'] is Map ? (ext['rooms'] as Map).cast<String, dynamic>() : {};
  Map<String, dynamic> get _here => _all[place] is Map ? (_all[place] as Map).cast<String, dynamic>() : {};
  void _put(String k, Object v) => ext['rooms'] = {..._all, place: {..._here, k: v}};
  Map<String, dynamic> get _rooms => _here['rooms'] is Map ? (_here['rooms'] as Map).cast<String, dynamic>() : {};
  List<Map> get walks => [for (final x in (_here['walks'] is List ? _here['walks'] as List : const [])) if (x is Map) x];
  List<String> get names => _rooms.keys.toList();

  static String tidy(String s) {
    final t = s.trim().toLowerCase().replaceFirst(RegExp(r'^(the|my(?!\s+(bed)?room$))\s+'), '');
    return t.isEmpty ? '' : (t.length > 40 ? t.substring(0, 40) : t);
  }

  List<Map<String, int>> prints(String room) {
    final r = _rooms[room];
    return [for (final x in (r is Map && r['prints'] is List ? r['prints'] as List : const [])) if (x is Map) {for (final e in x.entries) if (e.value is num) '${e.key}': (e.value as num).toInt()}];
  }

  void teach(String room, Map<String, int> wifi) {
    final n = tidy(room);
    if (n.isEmpty) return;
    final p = [...prints(n), if (wifi.length >= 2) wifi];
    _put('rooms', {..._rooms, n: {'prints': p.length > 8 ? p.sublist(p.length - 8) : p}});
  }

  void remove(String room) {
    final n = tidy(room);
    _put('rooms', {..._rooms}..remove(n));
    _put('walks', walks.where((w) => w['a'] != n && w['b'] != n).toList());
  }

  /// How different two fingerprints are, in dB. Networks heard only once count as very weak in the other.
  static double gap(Map<String, int> a, Map<String, int> b) {
    final ids = {...a.keys, ...b.keys};
    if (ids.isEmpty || a.keys.toSet().intersection(b.keys.toSet()).isEmpty) return 99;
    return ids.fold<double>(0, (s, i) => s + ((a[i] ?? -95) - (b[i] ?? -95)).abs()) / ids.length;
  }

  /// The room that fits, how sure, or null when it is not clear. It never pretends: two rooms alike = no answer.
  ({String room, bool sure})? where(Map<String, int> wifi) {
    if (wifi.length < 2) return null;
    final l = [
      for (final r in names)
        if (prints(r).isNotEmpty) (r, prints(r).map((p) => gap(p, wifi)).reduce(min)),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    if (l.isEmpty || l.first.$2 > 14) return null;
    if (l.length == 1) return (room: l.first.$1, sure: false);
    final lead = l[1].$2 - l.first.$2;
    return lead < 1 ? null : (room: l.first.$1, sure: lead >= 3);
  }

  /// Big turns on a walk: "left", "right", "back", from one heading a step.
  static List<({int after, String turn})> turns(List<int> headings) {
    final out = <({int after, String turn})>[];
    if (headings.length < 6) return out;
    int avg(int i) {
      var x = 0.0, y = 0.0;
      for (final h in headings.sublist(max(0, i - 2), min(headings.length, i + 1))) {
        x += cos(h * pi / 180);
        y += sin(h * pi / 180);
      }
      return (atan2(y, x) * 180 / pi).round();
    }

    var from = avg(2);
    for (var i = 5; i < headings.length; i++) {
      final d = ((avg(i) - from + 540) % 360) - 180;
      if (d.abs() < 55) continue;
      // wait until the turn is over, then name it
      final end = min(headings.length - 1, i + 2), full = ((avg(end) - from + 540) % 360) - 180;
      out.add((after: i - 1, turn: full.abs() > 140 ? 'turn around' : (full > 0 ? 'right' : 'left')));
      from = avg(end);
      i = end;
    }
    return out;
  }

  /// Keeps a walk. The same walk again makes the number better (an average).
  void walk(String a, String b, int steps, int sec, List<int> headings) {
    final x = tidy(a), y = tidy(b);
    if (x.isEmpty || y.isEmpty || x == y || steps < 1) return;
    for (final r in [x, y]) {
      if (!_rooms.containsKey(r)) _put('rooms', {..._rooms, r: {'prints': []}});
    }
    final l = walks, i = l.indexWhere((w) => w['a'] == x && w['b'] == y), n = i < 0 ? 0 : (l[i]['n'] as num).toInt();
    double mix(String k, num v) => n == 0 ? v.toDouble() : ((l[i][k] as num) * n + v) / (n + 1);
    final w = {'a': x, 'b': y, 'steps': mix('steps', steps), 'sec': mix('sec', sec), 'n': min(n + 1, 10), 'turns': [for (final t in turns(headings)) '${t.after}:${t.turn}']};
    i < 0 ? l.add(w) : l[i] = w;
    _put('walks', l);
  }

  /// The shortest way through the walks HES knows (each one works both ways).
  ({int steps, int sec, List<String> via})? path(String a, String b) {
    final from = tidy(a), to = tidy(b);
    final best = <String, (double, double, List<String>)>{from: (0, 0, [from])}, done = <String>{};
    while (true) {
      final open = best.keys.where((k) => !done.contains(k)).toList()..sort((x, y) => best[x]!.$1.compareTo(best[y]!.$1));
      if (open.isEmpty) return null;
      final at = open.first;
      final (steps, sec, via) = best[at]!;
      if (at == to) return at == from ? null : (steps: steps.round(), sec: sec.round(), via: via);
      done.add(at);
      for (final w in walks) {
        final next = w['a'] == at ? '${w['b']}' : (w['b'] == at ? '${w['a']}' : null);
        if (next == null || done.contains(next)) continue;
        final s = steps + (w['steps'] as num);
        if (best[next] == null || s < best[next]!.$1) best[next] = (s, sec + (w['sec'] as num), [...via, next]);
      }
    }
  }

  String way(String a, String b) {
    final p = path(a, b);
    if (p == null) return 'I have not walked from ${tidy(a)} to ${tidy(b)} with you yet. Say "walk with me from the ${tidy(a)} to the ${tidy(b)}".';
    final w = walks.where((w) => w['a'] == tidy(a) && w['b'] == tidy(b)).firstOrNull;
    final t = [for (final x in (w?['turns'] is List ? w!['turns'] as List : const [])) '$x'.split(':')].where((x) => x.length == 2).map((x) => x[1] == 'turn around' ? 'turn around after ${x[0]} steps' : '${x[1]} after ${x[0]} steps').join(', then ');
    return '${tidy(a)} to ${tidy(b)}: about ${p.steps} steps, ${p.sec < 90 ? '${p.sec} seconds' : '${(p.sec / 60).round()} minutes'}${t.isEmpty ? '' : ' ($t)'}${p.via.length > 2 ? ', through ${p.via.sublist(1, p.via.length - 1).join(', ')}' : ''}.';
  }
}
