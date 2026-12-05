import 'dart:math';

import 'engine.dart';
import 'models.dart';

/// Auto-evolution: trackers the AI designs for the player ("I need to track my sugar"). An addon is data, not code:
/// fields, a goal, views made from the app's templates, words that route chat logs to it, a playbook for the brain,
/// and optionally a small HTML screen the AI writes, run sealed off from the network (see `AddonView`).
/// Stored as plain maps in `HesState.addons` (older addons were checklists: `items`, still supported).
class Addons {
  static const kinds = {'number', 'count', 'duration', 'rating', 'check', 'choice', 'text'};
  static const viewKinds = {'today', 'bars', 'list', 'streak', 'checklist', 'html'};
  static const domains = {'gym', 'nutrition', 'study', 'sleep', 'looksmax', 'money', 'social', 'mind', 'health', 'custom'};
  static const accents = {'blue', 'gold', 'red', 'green', 'purple'};
  static const maxAddons = 30;
  static const maxEntries = 3000;
  static const maxHtmlBytes = 48 * 1024;

  final HesEngine e;
  Addons(this.e);
  HesState get s => e.s;

  static String _cut(Object? v, int n) {
    final t = '${v ?? ''}'.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= n ? t : t.substring(0, n);
  }

  static String _key(Object? v) => '${v ?? ''}'.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

  static String slug(String name) => _key(name).replaceAll('_', '-');

  Map<String, dynamic>? find(String nameOrId) {
    final k = slug(nameOrId);
    if (k.isEmpty) return null;
    return s.addons.where((a) => a['id'] == nameOrId || slug('${a['name']}') == k).firstOrNull ??
        s.addons.where((a) => slug('${a['name']}').contains(k) || k.contains(slug('${a['name']}'))).firstOrNull;
  }

  /// Checks a field list from the AI. Unknown kinds become numbers; keys are made safe and unique.
  static List<Map<String, dynamic>> fields(Object? raw) {
    final out = <Map<String, dynamic>>[];
    for (final f in ((raw is List ? raw : const []).whereType<Map>()).take(8)) {
      var key = _key(f['key'] ?? f['label']);
      if (key.isEmpty) continue;
      if (key.length > 24) key = key.substring(0, 24);
      if (out.any((o) => o['key'] == key)) continue;
      final kind = kinds.contains('${f['kind']}') ? '${f['kind']}' : 'number';
      final m = <String, dynamic>{'key': key, 'label': _cut(f['label'] ?? key.replaceAll('_', ' '), 30), 'kind': kind};
      final unit = _cut(f['unit'], 12);
      if (unit.isNotEmpty) m['unit'] = unit;
      if (kind == 'choice') {
        final opts = ((f['options'] as List?) ?? const []).map((o) => _cut(o, 30)).where((o) => o.isNotEmpty).toSet().take(12).toList();
        if (opts.isEmpty) continue;
        m['options'] = opts;
      }
      if (kind == 'rating') m['max'] = ((f['max'] as num?)?.toInt() ?? 10).clamp(3, 10);
      out.add(m);
    }
    return out;
  }

  /// The AI's design, checked. [old] is the addon being evolved (its id, entries and history are kept).
  static Map<String, dynamic> spec(Map<String, dynamic> a, {Map<String, dynamic>? old, required int now}) {
    var name = _cut(a['name'] ?? old?['name'] ?? 'Tracker', 40);
    if (old != null && slug(name) == slug('${old['name']}')) name = '${old['name']}'; // "water" evolves "Water", keeps its name
    var fs = a.containsKey('fields') ? fields(a['fields']) : List<Map<String, dynamic>>.from(((old?['fields'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()));
    final items = a.containsKey('items')
        ? ((a['items'] as List?) ?? const []).map((i) => i is Map ? {'label': _cut(i['label'], 60), 'done': i['done'] == true} : {'label': _cut(i, 60), 'done': false}).where((i) => '${i['label']}'.isNotEmpty).take(20).toList()
        : List<Map<String, dynamic>>.from(((old?['items'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()));
    if (fs.isEmpty && items.isEmpty) fs = fields([{'key': 'amount', 'label': name, 'kind': 'count'}]);
    final out = <String, dynamic>{
      'id': old?['id'] ?? 'addon-$now',
      'name': name,
      'domain': domains.contains('${a['domain']}') ? '${a['domain']}' : (old?['domain'] ?? 'custom'),
      'description': _cut(a['description'] ?? old?['description'], 200),
      'accent': accents.contains('${a['accent']}') ? '${a['accent']}' : (old?['accent'] ?? 'purple'),
      'fields': fs,
      'items': items,
      'entries': old?['entries'] ?? <Map<String, dynamic>>[],
      'createdAt': old?['createdAt'] ?? now,
      'updatedAt': now,
      'version': ((old?['version'] as num?)?.toInt() ?? 0) + 1,
    };
    final g = (a.containsKey('goal') ? a['goal'] : old?['goal']);
    if (g is Map) {
      final field = _key(g['field']);
      final v = (g['value'] as num?)?.toDouble();
      final numeric = fs.where((f) => f['key'] == field && const {'number', 'count', 'duration', 'rating', 'check'}.contains(f['kind'])).isNotEmpty;
      if (numeric && v != null && v >= 0) {
        out['goal'] = {'field': field, 'op': g['op'] == 'min' ? 'min' : 'max', 'value': v, 'per': g['per'] == 'week' ? 'week' : 'day'};
      }
    }
    final views = ((a.containsKey('views') ? a['views'] : old?['views']) as List? ?? const [])
        .map((v) => v is Map ? {...v.cast<String, dynamic>()} : {'kind': '$v'})
        .where((v) => viewKinds.contains(v['kind']))
        .take(6)
        .map((v) => {'kind': v['kind'], if (v['field'] != null) 'field': _key(v['field']), if (v['days'] is num) 'days': (v['days'] as num).toInt().clamp(3, 31), if (v['title'] != null) 'title': _cut(v['title'], 40)})
        .toList();
    out['views'] = views.isNotEmpty ? views : [if (fs.isNotEmpty) {'kind': 'today'}, if (fs.isNotEmpty) {'kind': 'bars', 'days': 7}, if (items.isNotEmpty) {'kind': 'checklist'}, if (fs.isNotEmpty) {'kind': 'list'}];
    final words = ((a.containsKey('log_words') ? a['log_words'] : old?['log_words']) as List? ?? const []).map((w) => _cut(w, 24).toLowerCase()).where((w) => w.length >= 3).toSet().take(12).toList();
    out['log_words'] = words;
    final skill = '${(a.containsKey('skill') ? a['skill'] : old?['skill']) ?? ''}'.trim();
    if (skill.isNotEmpty) out['skill'] = skill.length > 1500 ? skill.substring(0, 1500) : skill;
    var html = '${(a.containsKey('html') ? a['html'] : old?['html']) ?? ''}'.trim();
    if (html.length > maxHtmlBytes) html = '${old?['html'] ?? ''}'; // too big: keep the screen it had
    if (html.isNotEmpty) {
      out['html'] = html;
      if (!views.any((v) => v['kind'] == 'html')) (out['views'] as List).insert(0, {'kind': 'html'});
    }
    return out;
  }

  /// Creates an addon, or evolves the one with the same name. Returns it and whether it was new.
  ({Map<String, dynamic> addon, bool created}) forge(Map<String, dynamic> args) {
    final now = e.clock.now().millisecondsSinceEpoch;
    final old = find('${args['name'] ?? args['addon'] ?? ''}');
    if (old == null && s.addons.length >= maxAddons) throw StateError('You have $maxAddons addons. Remove one first.');
    final a = spec(args, old: old, now: now);
    if (old != null) {
      s.addons[s.addons.indexOf(old)] = a;
      e.event('system', 'Addon evolved: ${a['name']} (v${a['version']})');
    } else {
      s.addons.insert(0, a);
      e.event('system', 'Addon installed: ${a['name']}');
    }
    return (addon: a, created: old == null);
  }

  /// Logs one entry. Values are checked against the fields; unknown keys are dropped. Returns a line for the chat.
  String log(Map<String, dynamic> addon, Map<String, dynamic> values, {String note = '', DateTime? at}) {
    final fs = ((addon['fields'] as List?) ?? const []).whereType<Map>().toList();
    final clean = <String, dynamic>{};
    for (final f in fs) {
      final k = '${f['key']}';
      final v = values[k] ?? values[f['label']];
      if (v == null) continue;
      switch ('${f['kind']}') {
        case 'number' || 'duration':
          final n = v is num ? v.toDouble() : double.tryParse('$v'.replaceAll(RegExp(r'[^0-9.\-]'), ''));
          if (n != null && n.isFinite && n.abs() <= 1e7) clean[k] = (n * 100).round() / 100;
        case 'count':
          final n = v is num ? v.round() : int.tryParse('$v'.replaceAll(RegExp(r'[^0-9\-]'), ''));
          if (n != null && n.abs() <= 1e6) clean[k] = n;
        case 'rating':
          final n = v is num ? v.round() : int.tryParse('$v');
          if (n != null) clean[k] = n.clamp(0, (f['max'] as num?)?.toInt() ?? 10);
        case 'check':
          clean[k] = v == true || '$v' == 'true' || '$v' == '1' || '$v'.toLowerCase() == 'yes';
        case 'choice':
          final opts = ((f['options'] as List?) ?? const []).map((o) => '$o').toList();
          final hit = opts.where((o) => o.toLowerCase() == '$v'.toLowerCase().trim()).firstOrNull;
          if (hit != null) clean[k] = hit;
        default:
          final t = _cut(v, 200);
          if (t.isNotEmpty) clean[k] = t;
      }
    }
    if (clean.isEmpty) throw ArgumentError('Nothing to log: ${addon['name']} records ${fs.map((f) => f['key']).join(', ')}.');
    final when = at ?? e.clock.now();
    final entries = (addon['entries'] as List?) ?? (addon['entries'] = <Map<String, dynamic>>[]);
    entries.add({'at': when.millisecondsSinceEpoch, 'v': clean, if (note.trim().isNotEmpty) 'note': _cut(note, 120)});
    if (entries.length > maxEntries) entries.removeRange(0, entries.length - maxEntries);
    e.event('log', '${addon['name']}: ${describe(addon, clean)}', meta: {'addon': addon['id']});
    final g = goalStatus(addon);
    return g == null ? 'Logged to ${addon['name']}.' : 'Logged to ${addon['name']}. ${g.line}';
  }

  static String describe(Map<String, dynamic> addon, Map<String, dynamic> v) {
    final fs = ((addon['fields'] as List?) ?? const []).whereType<Map>();
    return [
      for (final f in fs)
        if (v.containsKey(f['key'])) '${f['label']} ${fmt(v[f['key']])}${f['unit'] == null ? '' : ' ${f['unit']}'}',
    ].join(', ');
  }

  static String fmt(Object? v) => v is double ? (v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1)) : v is bool ? (v ? 'yes' : 'no') : '$v';

  /// Sum of a field over one HES day (04:00 → 04:00). Checks count as 1.
  double dayTotal(Map<String, dynamic> addon, String field, String dayKey) {
    var t = 0.0;
    for (final en in ((addon['entries'] as List?) ?? const []).whereType<Map>()) {
      if (HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch((en['at'] as num).toInt())) != dayKey) continue;
      final v = (en['v'] as Map?)?[field];
      t += v is num ? v.toDouble() : (v == true ? 1 : 0);
    }
    return t;
  }

  /// The last [days] HES days, oldest first.
  List<({String day, double value})> series(Map<String, dynamic> addon, String field, {int days = 7}) {
    final today = HesClock.dayStart(e.today);
    return [
      for (var i = days - 1; i >= 0; i--)
        () {
          final k = HesClock.dayKey(today.subtract(Duration(days: i)).add(const Duration(hours: 1)));
          return (day: k, value: dayTotal(addon, field, k));
        }(),
    ];
  }

  ({double value, double target, bool ok, String line})? goalStatus(Map<String, dynamic> addon) {
    final g = addon['goal'];
    if (g is! Map) return null;
    final field = '${g['field']}';
    final target = (g['value'] as num).toDouble();
    final week = g['per'] == 'week';
    final v = week ? series(addon, field, days: 7).fold(0.0, (t, d) => t + d.value) : dayTotal(addon, field, e.today);
    final ok = g['op'] == 'min' ? v >= target : v <= target;
    final f = ((addon['fields'] as List?) ?? const []).whereType<Map>().where((x) => x['key'] == field).firstOrNull;
    final unit = f?['unit'] == null ? '' : ' ${f!['unit']}';
    final per = week ? 'this week' : 'today';
    final line = g['op'] == 'min'
        ? (ok ? 'Goal reached $per: ${fmt(v)}/${fmt(target)}$unit.' : '${fmt(max(0, target - v))}$unit to go $per (${fmt(v)}/${fmt(target)}).')
        : (ok ? '${fmt(v)}/${fmt(target)}$unit $per, ${fmt(target - v)}$unit left.' : 'Over the limit $per: ${fmt(v)}/${fmt(target)}$unit.');
    return (value: v, target: target, ok: ok, line: line);
  }

  /// Days in a row (ending yesterday, plus today if already met) that met the daily goal.
  int streak(Map<String, dynamic> addon) {
    final g = addon['goal'];
    if (g is! Map || g['per'] == 'week') return 0;
    final hasAny = ((addon['entries'] as List?) ?? const []).isNotEmpty;
    if (!hasAny) return 0;
    final field = '${g['field']}';
    final target = (g['value'] as num).toDouble();
    bool met(double v) => g['op'] == 'min' ? v >= target : v <= target;
    final s = series(addon, field, days: 60);
    final created = HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch((addon['createdAt'] as num?)?.toInt() ?? 0));
    if (g['op'] == 'max' && !met(s.last.value)) return 0; // already over today: the run is broken
    var n = met(s.last.value) && (g['op'] == 'min' || s.last.value > 0) ? 1 : 0;
    for (final d in s.reversed.skip(1)) {
      if (d.day.compareTo(created) < 0 || !met(d.value)) break;
      if (g['op'] == 'max' && d.value == 0 && !_loggedOn(addon, d.day)) break; // a limit is only "kept" on days you logged
      n++;
    }
    return n;
  }

  bool _loggedOn(Map<String, dynamic> addon, String day) => ((addon['entries'] as List?) ?? const [])
      .whereType<Map>()
      .any((en) => HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch((en['at'] as num).toInt())) == day);

  /// One line per addon for the brain: what it records and where it stands today.
  String brief() {
    if (s.addons.isEmpty) return '';
    final b = StringBuffer('\nINSTALLED ADDONS (log with {"type":"track","addon":"<name>","values":{...}}; change one with "addon" and the same name):\n');
    for (final a in s.addons.take(15)) {
      final fs = ((a['fields'] as List?) ?? const []).whereType<Map>().map((f) => '${f['key']}:${f['kind']}${f['unit'] == null ? '' : '(${f['unit']})'}${f['options'] == null ? '' : '[${(f['options'] as List).join('|')}]'}').join(', ');
      final g = goalStatus(a);
      b.writeln('- ${a['name']} [${a['domain']}]: ${fs.isEmpty ? 'checklist' : fs}${g == null ? '' : ' · ${g.line}'}');
    }
    return b.toString();
  }

  /// What a custom screen may read: the spec without its code, and recent entries.
  Map<String, dynamic> bridgeData(Map<String, dynamic> addon) {
    final g = goalStatus(addon);
    final fs = ((addon['fields'] as List?) ?? const []).whereType<Map>();
    return {
      'addon': {for (final k in addon.keys) if (k != 'html' && k != 'entries' && k != 'skill') k: addon[k]},
      'entries': ((addon['entries'] as List?) ?? const []).reversed.take(300).toList().reversed.toList(),
      'today': {for (final f in fs) '${f['key']}': dayTotal(addon, '${f['key']}', e.today)},
      'week': {for (final f in fs) '${f['key']}': [for (final d in series(addon, '${f['key']}')) d.value]},
      if (g != null) 'goal': {'value': g.value, 'target': g.target, 'ok': g.ok, 'line': g.line},
      'streak': streak(addon),
      'player': s.profile.name,
    };
  }
}
