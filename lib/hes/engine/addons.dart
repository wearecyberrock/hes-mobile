import 'dart:convert';
import 'dart:math';

import '../signals/phone_signals.dart';
import 'addon_builder.dart';
import 'addon_perms.dart';
import 'engine.dart';
import 'models.dart';

/// Auto-evolution: tools the AI designs for the player ("I need to track my sugar"). An addon is data, not native code:
/// fields (some filled by the phone itself: sleep, screen time, an app's minutes), a goal, views made from the app's
/// templates, automations (daily checks that raise a notice or a quest), words that route chat logs to it, a playbook
/// for the brain, and optionally an HTML screen the AI writes (anything: planners, timers, flashcards), run sealed off
/// from the network with a small bridge (log, its own storage, quests, notices, asking the AI). See `AddonView`.
/// Stored as plain maps in `HesState.addons` (older addons were checklists: `items`, still supported).
class Addons {
  static const kinds = {'number', 'count', 'duration', 'rating', 'check', 'choice', 'text'};
  static const viewKinds = {'today', 'bars', 'list', 'streak', 'checklist', 'html'};
  static const domains = {'gym', 'nutrition', 'study', 'sleep', 'looksmax', 'money', 'social', 'mind', 'health', 'games', 'tools', 'custom'};
  static const accents = {'blue', 'gold', 'red', 'green', 'purple'};
  static const maxAddons = 60;
  static const maxEntries = 3000;
  static const maxHtmlBytes = 512 * 1024; // rich 3D games, sims, tutors & multiplayer apps
  static const maxStoreBytes = 1024 * 1024;
  static const maxRules = 5;
  static const maxSuggestions = 6;
  static const numericKinds = {'number', 'count', 'duration', 'rating', 'check'};

  /// What the phone can fill in by itself, per HES day (see [DaySignals]).
  static const autoSources = {'sleep_hours', 'sleep_minutes', 'bed_hour', 'wake_hour', 'night_minutes', 'screen_minutes', 'pickups', 'unlocks', 'steps'};
  static final _autoRe = RegExp(r'^(app|category):[A-Za-z0-9 ._+&-]{1,60}$');

  /// Per addon per day, what its custom screen may do on its own.
  static const screenLimits = {'quest': 3, 'notify': 5, 'ask': 60, 'tell': 60};
  static const ruleQuestsPerDay = 3;

  static String? autoSource(Object? v) {
    final t = '${v ?? ''}'.trim();
    if (autoSources.contains(t.toLowerCase())) return t.toLowerCase();
    return _autoRe.hasMatch(t) ? t : null;
  }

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
      final auto = autoSource(f['auto']);
      var kind = kinds.contains('${f['kind']}') ? '${f['kind']}' : 'number';
      if (auto != null && !const {'number', 'count', 'duration'}.contains(kind)) kind = 'number';
      final m = <String, dynamic>{'key': key, 'label': _cut(f['label'] ?? key.replaceAll('_', ' '), 30), 'kind': kind, if (auto != null) 'auto': auto};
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
    // A built app (a game, a tutor, a tool) may have no fields at all: its screen is the whole thing.
    final kind = '${a['kind'] ?? old?['kind'] ?? ''}';
    final isApp = kind == 'app' || kind == 'browser'; // a browser is a native screen HES drives, no fields either
    if (fs.isEmpty && items.isEmpty && !isApp) fs = fields([{'key': 'amount', 'label': name, 'kind': 'count'}]);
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
      if (isApp) 'kind': kind,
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
    final rs = rules(a.containsKey('rules') ? a['rules'] : old?['rules'], fs, hasGoal: out['goal'] != null);
    for (final r in rs) {
      final was = ((old?['rules'] as List?) ?? const []).whereType<Map>().where((o) => o['title'] == r['title']).firstOrNull;
      if (was?['last'] != null) r['last'] = was!['last']; // an evolved rule that already fired today stays quiet
    }
    if (rs.isNotEmpty) out['rules'] = rs;
    final brief = _cut(a['brief'] ?? old?['brief'], 2000);
    if (brief.isNotEmpty) out['brief'] = brief; // what the player asked the builder for
    if (old?['store'] != null) out['store'] = old!['store'];
    if (old?['history'] != null) out['history'] = old!['history'];
    if (old?['stats'] != null) out['stats'] = old!['stats'];
    final sc = a.containsKey('screen') ? a['screen'] : old?['screen'];
    if (sc is Map) {
      out['screen'] = {
        'fullscreen': sc['fullscreen'] == true,
        'orientation': const {'landscape', 'portrait'}.contains('${sc['orientation']}') ? '${sc['orientation']}' : 'any',
      };
    }
    var html = '${(a.containsKey('html') ? a['html'] : old?['html']) ?? ''}'.trim();
    if (html.length > maxHtmlBytes) html = '${old?['html'] ?? ''}'; // too big: keep the screen it had
    if (html.isNotEmpty) {
      out['html'] = html;
      if (!views.any((v) => v['kind'] == 'html')) (out['views'] as List).insert(0, {'kind': 'html'});
    }
    // Capabilities beyond the sandbox: what the design asks for plus what its code calls. The owner's decisions stay.
    final perms = AddonPerms.declared(a.containsKey('perms') ? a['perms'] : old?['perms'], html: html);
    if (perms.isNotEmpty) out['perms'] = perms;
    if (old?['grants'] is Map) out['grants'] = old!['grants'];
    if (old?['permUse'] != null) out['permUse'] = old!['permUse'];
    // Who wrote this version's code (shown in Versions): new code names its writer; a design-only change keeps it.
    final by = a.containsKey('builtBy') ? a['builtBy'] : (a.containsKey('html') ? null : old?['builtBy']);
    if (by != null && '$by'.trim().isNotEmpty) out['builtBy'] = _cut(by, 40);
    return out;
  }

  /// Creates an addon, or evolves the one with the same name. Returns it and whether it was new.
  /// [exact]: only an addon with this very name is evolved ("Chess" never evolves "Chess Clock").
  ({Map<String, dynamic> addon, bool created}) forge(Map<String, dynamic> args, {bool exact = false}) {
    final now = e.clock.now().millisecondsSinceEpoch;
    final wanted = '${args['name'] ?? args['addon'] ?? ''}';
    var old = find(wanted);
    if (exact && old != null && slug('${old['name']}') != slug(wanted)) old = null;
    if (old == null && s.addons.length >= maxAddons) throw StateError('You have $maxAddons addons. Remove one first.');
    final a = spec(args, old: old, now: now);
    if (old != null) {
      final was = '${old['html'] ?? ''}';
      if (was.isNotEmpty && was != '${a['html'] ?? ''}') a['history'] = AddonBuilder.pushHistory(old, was, at: now, note: '${args['why'] ?? args['change'] ?? ''}');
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

  // ── Automations ──

  static String? _hhmm(Object? v) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch('${v ?? ''}'.trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
    return h < 24 && mi < 60 ? '${h.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}' : null;
  }

  /// Checks the AI's automations: when (daily at HH:MM, weekly, after a log), an optional condition, and one
  /// bounded effect (a notice, or a quest).
  static List<Map<String, dynamic>> rules(Object? raw, List<Map<String, dynamic>> fs, {bool hasGoal = false}) {
    final out = <Map<String, dynamic>>[];
    for (final r in ((raw is List ? raw : const []).whereType<Map>())) {
      if (out.length >= maxRules) break;
      final when = const {'daily', 'weekly', 'log'}.contains('${r['when']}') ? '${r['when']}' : 'daily';
      final title = _cut(r['title'], 60);
      final act = '${r['do']}' == 'quest' ? 'quest' : 'notice';
      if (title.isEmpty) continue;
      final m = <String, dynamic>{'when': when, 'do': act, 'title': title};
      if (when != 'log') m['at'] = _hhmm(r['at']) ?? '21:00';
      if (when == 'weekly') m['weekday'] = ((r['weekday'] as num?)?.toInt() ?? 7).clamp(1, 7);
      final body = _cut(r['body'], 200);
      if (body.isNotEmpty) m['body'] = body;
      if (act == 'quest') m['hours'] = ((r['hours'] as num?)?.toInt() ?? 12).clamp(1, 48);
      if (act == 'notice') m['level'] = const {'info', 'gold', 'urgent'}.contains('${r['level']}') ? '${r['level']}' : 'info';
      final c = r['if'];
      if (c is Map) {
        if (c['goal'] == 'met' || c['goal'] == 'missed') {
          if (!hasGoal) continue;
          m['if'] = {'goal': c['goal']};
        } else {
          final field = _key(c['field']);
          final op = '${c['op']}';
          final v = (c['value'] as num?)?.toDouble();
          if (!fs.any((f) => f['key'] == field && numericKinds.contains(f['kind'])) || !const {'>', '>=', '<', '<=', '=='}.contains(op) || v == null) continue;
          m['if'] = {'field': field, 'op': op, 'value': v, 'over': c['over'] == 'week' ? 'week' : 'today'};
        }
      }
      out.add(m);
    }
    return out;
  }

  ({bool ok, double value, double target})? _cond(Map<String, dynamic> addon, Object? c) {
    if (c is! Map) return (ok: true, value: 0, target: 0);
    if (c['goal'] != null) {
      final g = goalStatus(addon);
      if (g == null) return null;
      return (ok: c['goal'] == 'met' ? g.ok : !g.ok, value: g.value, target: g.target);
    }
    final field = '${c['field']}';
    final target = (c['value'] as num).toDouble();
    final v = c['over'] == 'week' ? series(addon, field).fold(0.0, (t, d) => t + d.value) : dayTotal(addon, field, e.today);
    final ok = switch ('${c['op']}') { '>' => v > target, '>=' => v >= target, '<' => v < target, '<=' => v <= target, _ => v == target };
    return (ok: ok, value: v, target: target);
  }

  int _todayCount(String what) => s.events.where((ev) => ev.kind == 'addon' && ev.meta?['do'] == what && HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch(ev.at)) == e.today).length;

  /// Runs the automations due for [trigger] ('daily' covers daily and weekly ones; 'log' runs after a log).
  /// Each fires at most once per HES day. Returns the notices to show.
  List<SystemNotice> runRules(String trigger, {Map<String, dynamic>? only}) {
    final now = e.clock.now();
    final today = e.today;
    final out = <SystemNotice>[];
    for (final a in only != null ? [only] : List.of(s.addons)) {
      for (final r in ((a['rules'] as List?) ?? const []).whereType<Map>()) {
        final when = '${r['when']}';
        if (r['last'] == today) continue;
        if (trigger == 'log' ? when != 'log' : when == 'log') continue;
        if (when != 'log') {
          final p = '${r['at'] ?? '21:00'}'.split(':').map(int.parse).toList();
          var at = DateTime(now.year, now.month, now.day, p[0], p[1]);
          if (HesClock.dayKey(at) != today) at = at.add(const Duration(days: 1)); // 00:00–03:59 belongs to the end of this HES day
          if (now.isBefore(at)) continue;
          if (when == 'weekly' && HesClock.dayStart(today).weekday != r['weekday']) continue;
        }
        final c = _cond(a, r['if']);
        if (c == null || !c.ok) continue;
        r['last'] = today;
        String fill(String t) => t.replaceAll('{value}', fmt(c.value)).replaceAll('{target}', fmt(c.target)).replaceAll('{name}', '${a['name']}');
        final title = fill('${r['title']}');
        final body = fill('${r['body'] ?? ''}');
        if (r['do'] == 'quest') {
          if (_todayCount('quest') >= ruleQuestsPerDay) continue;
          e.addQuest(title: title, source: 'addon', note: body.isEmpty ? null : body, expiresIn: Duration(hours: (r['hours'] as num?)?.toInt() ?? 12));
          e.event('addon', 'Automation (${a['name']}): quest "$title"', meta: {'addon': a['id'], 'do': 'quest'});
          out.add(SystemNotice('ADDON // ${'${a['name']}'.toUpperCase()}', 'NEW QUEST', '$title${body.isEmpty ? '' : '. $body'}', NoticeLevel.gold));
        } else {
          e.event('addon', 'Automation (${a['name']}): $title', meta: {'addon': a['id'], 'do': 'notice'});
          out.add(SystemNotice('ADDON // ${'${a['name']}'.toUpperCase()}', title.toUpperCase(), body, switch ('${r['level']}') { 'gold' => NoticeLevel.gold, 'urgent' => NoticeLevel.urgent, _ => NoticeLevel.info }));
        }
      }
    }
    return out;
  }

  // ── Phone data in, per day ──

  static double? _autoValue(String src, DaySignals d, Map<String, String> labels, [Map<String, num>? extra]) {
    double? dec(DateTime? t) => t == null ? null : ((t.hour + t.minute / 60) * 100).round() / 100;
    switch (src) {
      case 'sleep_hours':
        return d.sleepMin == null ? null : (d.sleepMin! / 60 * 100).round() / 100;
      case 'sleep_minutes':
        return d.sleepMin?.toDouble();
      case 'bed_hour':
        return dec(d.sleepStart);
      case 'wake_hour':
        return dec(d.sleepEnd);
      case 'night_minutes':
        return d.nightMin.toDouble();
      case 'screen_minutes':
        return d.screenMin.toDouble();
      case 'pickups':
        return d.pickups.toDouble();
      case 'unlocks':
        return d.unlocks.toDouble();
      case 'steps':
        return extra?['steps']?.toDouble();
    }
    final i = src.indexOf(':');
    final kind = src.substring(0, i), want = src.substring(i + 1).toLowerCase();
    if (kind == 'category') return (d.categories[want] ?? 0).toDouble();
    var t = 0;
    d.apps.forEach((pkg, min) {
      if (pkg.toLowerCase() == want || (labels[pkg] ?? '').toLowerCase() == want) t += min;
    });
    return t.toDouble();
  }

  /// Writes what the phone measured into every addon with `auto` fields: one entry per HES day, updated while the
  /// day runs, back-filled for the week before the addon existed. Returns how many entries changed.
  /// [extra] adds what the senses measured per date (`{"2026-12-12": {"steps": 8400}}`).
  int autofill(List<DaySignals> days, {Map<String, String> labels = const {}, Map<String, Map<String, num>> extra = const {}}) {
    var changed = 0;
    for (final a in s.addons) {
      final autos = ((a['fields'] as List?) ?? const []).whereType<Map>().where((f) => f['auto'] != null).toList();
      if (autos.isEmpty) continue;
      final created = DateTime.fromMillisecondsSinceEpoch((a['createdAt'] as num?)?.toInt() ?? 0);
      final from = HesClock.dayKey(created.subtract(const Duration(days: 7)));
      final entries = (a['entries'] as List?) ?? (a['entries'] = <Map<String, dynamic>>[]);
      for (final d in days) {
        if (d.date.compareTo(from) < 0 || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d.date)) continue;
        final vals = <String, dynamic>{};
        for (final f in autos) {
          final v = _autoValue('${f['auto']}', d, labels, extra[d.date]);
          if (v == null) continue;
          vals['${f['key']}'] = f['kind'] == 'count' ? v.round() : v;
        }
        if (vals.isEmpty) continue;
        final at = HesClock.dayStart(d.date).add(const Duration(hours: 8));
        final old = entries.whereType<Map>().where((en) => en['auto'] == true && HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch((en['at'] as num).toInt())) == d.date).firstOrNull;
        if (old != null) {
          if (jsonEncode(old['v']) == jsonEncode(vals)) continue;
          old['v'] = vals;
        } else {
          final i = entries.whereType<Map>().where((en) => (en['at'] as num).toInt() <= at.millisecondsSinceEpoch).length;
          entries.insert(i, <String, dynamic>{'at': at.millisecondsSinceEpoch, 'v': vals, 'auto': true});
        }
        changed++;
      }
    }
    return changed;
  }

  // ── What a custom screen may do ──

  /// Keeps the screen's own data (a to-do list, a deck of cards, settings...). At most 32 KB of JSON.
  void save(Map<String, dynamic> addon, Object? data) {
    final size = utf8.encode(jsonEncode(data)).length;
    if (size > maxStoreBytes) throw ArgumentError('${addon['name']} can keep ${maxStoreBytes ~/ 1024} KB; this is ${(size / 1024).ceil()} KB.');
    addon['store'] = data;
    addon['storeAt'] = e.clock.now().millisecondsSinceEpoch;
  }

  /// Counts one use of a screen power ('quest', 'notify', 'ask') against its daily limit. False when used up.
  bool spend(Map<String, dynamic> addon, String what) {
    final use = (addon['use'] is Map && (addon['use'] as Map)['day'] == e.today) ? (addon['use'] as Map).cast<String, dynamic>() : <String, dynamic>{'day': e.today};
    final n = (use[what] as num?)?.toInt() ?? 0;
    if (n >= (screenLimits[what] ?? 0)) return false;
    use[what] = n + 1;
    addon['use'] = use;
    return true;
  }

  /// A quest a custom screen asked for ("Study 25 min" from a planner screen).
  String screenQuest(Map<String, dynamic> addon, String title, {int hours = 12}) {
    final t = _cut(title, 60);
    if (t.isEmpty) throw ArgumentError('A quest needs a title.');
    if (!spend(addon, 'quest')) throw ArgumentError('${addon['name']} already added ${screenLimits['quest']} quests today.');
    e.addQuest(title: t, source: 'addon', expiresIn: Duration(hours: hours.clamp(1, 48)));
    e.event('addon', '${addon['name']}: quest "$t"', meta: {'addon': addon['id'], 'do': 'quest'});
    return 'Quest added: $t';
  }

  SystemNotice screenNotice(Map<String, dynamic> addon, String title, String body) {
    final t = _cut(title, 60);
    if (t.isEmpty) throw ArgumentError('A notice needs a title.');
    if (!spend(addon, 'notify')) throw ArgumentError('${addon['name']} already sent ${screenLimits['notify']} notices today.');
    e.event('addon', '${addon['name']}: notice "$t"', meta: {'addon': addon['id'], 'do': 'notice'});
    return SystemNotice('ADDON // ${'${addon['name']}'.toUpperCase()}', t.toUpperCase(), _cut(body, 200));
  }

  // ── Suggestions: the System designs, the player decides ──

  List<Map<String, dynamic>> get pending => s.addonSuggestions.where((x) => x['declined'] != true).toList();

  /// Files a design as a suggestion (checked like any addon). Null when the player already turned it down
  /// in the last 30 days, or when it is already installed with nothing new.
  Map<String, dynamic>? suggest(Map<String, dynamic> design, {String why = '', String from = 'system'}) {
    final now = e.clock.now().millisecondsSinceEpoch;
    final name = _cut(design['name'], 40);
    if (name.isEmpty) return null;
    final k = slug(name);
    final prior = s.addonSuggestions.where((x) => slug('${(x['design'] as Map?)?['name']}') == k).firstOrNull;
    if (prior?['declined'] == true && now - ((prior!['at'] as num?)?.toInt() ?? 0) < const Duration(days: 30).inMilliseconds) return null;
    final old = find(name);
    final spec_ = spec(design, old: old, now: now);
    final clean = {for (final key in spec_.keys) if (!const {'id', 'entries', 'createdAt', 'updatedAt', 'version', 'store', 'use', 'history', 'stats', 'grants', 'permUse', 'inbox'}.contains(key)) key: spec_[key]};
    if (old != null && !design.keys.any((key) => key != 'name' && key != 'why')) return null;
    final x = <String, dynamic>{'id': 'sug-$now-${s.addonSuggestions.length}', 'design': clean, 'why': _cut(why, 200), 'from': from, 'at': now, if (old != null) 'evolves': old['id']};
    if (prior != null) s.addonSuggestions.remove(prior);
    s.addonSuggestions.insert(0, x);
    final live = pending;
    if (live.length > maxSuggestions) s.addonSuggestions.remove(live.last);
    if (s.addonSuggestions.length > 30) s.addonSuggestions.removeRange(30, s.addonSuggestions.length);
    return x;
  }

  ({Map<String, dynamic> addon, bool created}) install(String suggestionId) {
    final x = s.addonSuggestions.firstWhere((x) => x['id'] == suggestionId, orElse: () => throw StateError('That suggestion is gone.'));
    final f = forge((x['design'] as Map).cast<String, dynamic>());
    s.addonSuggestions.remove(x);
    return f;
  }

  void decline(String suggestionId) {
    final x = s.addonSuggestions.where((x) => x['id'] == suggestionId).firstOrNull;
    if (x == null) return;
    x['declined'] = true;
    x['at'] = e.clock.now().millisecondsSinceEpoch;
  }

  /// Built-in suggestions from the phone's own numbers, for when no AI is reachable.
  List<({Map<String, dynamic> design, String why})> fromData(List<DaySignals> days, {Map<String, String> labels = const {}}) {
    final full = days.where((d) => d.complete).toList();
    if (full.length < 3) return const [];
    final have = {
      for (final a in s.addons)
        for (final f in ((a['fields'] as List?) ?? const []).whereType<Map>())
          if (f['auto'] != null) '${f['auto']}',
    };
    final out = <({Map<String, dynamic> design, String why})>[];
    final nights = full.where((d) => d.sleepMin != null).toList();
    if (nights.length >= 3 && !have.contains('sleep_hours')) {
      final avg = nights.map((d) => d.sleepMin!).reduce((a, b) => a + b) / nights.length;
      if (avg < 7 * 60) {
        out.add((
          design: {
            'name': 'Sleep Log', 'domain': 'sleep', 'accent': 'blue', 'description': 'Phone-down sleep, filled in every morning by the phone',
            'fields': [{'key': 'hours', 'label': 'Sleep', 'kind': 'number', 'unit': 'h', 'auto': 'sleep_hours'}, {'key': 'bed', 'label': 'Phone down', 'kind': 'number', 'unit': 'h', 'auto': 'bed_hour'}, {'key': 'rested', 'label': 'Rested', 'kind': 'rating', 'max': 5}],
            'goal': {'field': 'hours', 'op': 'min', 'value': 7, 'per': 'day'},
            'views': [{'kind': 'today'}, {'kind': 'bars', 'field': 'hours', 'days': 7}, {'kind': 'list'}],
            'rules': [{'when': 'daily', 'at': '22:30', 'do': 'notice', 'title': 'Wind down', 'body': 'Phone down in 30 minutes: last night was {value} h.', 'if': {'goal': 'missed'}}],
            'log_words': ['slept', 'tired', 'rested'],
          },
          why: 'You averaged ${SignalDigest.hm(avg.round())} of phone-down sleep over ${nights.length} nights.',
        ));
      }
    }
    final avgScreen = full.map((d) => d.screenMin).reduce((a, b) => a + b) / full.length;
    if (avgScreen >= 240 && !have.contains('screen_minutes')) {
      final cap = max(60, ((avgScreen * 0.8) / 15).round() * 15);
      out.add((
        design: {
          'name': 'Screen Time', 'domain': 'mind', 'accent': 'red', 'description': 'Minutes on the phone each day, counted by the phone',
          'fields': [{'key': 'minutes', 'label': 'Screen', 'kind': 'count', 'unit': 'min', 'auto': 'screen_minutes'}, {'key': 'pickups', 'label': 'Pickups', 'kind': 'count', 'auto': 'pickups'}],
          'goal': {'field': 'minutes', 'op': 'max', 'value': cap, 'per': 'day'},
          'views': [{'kind': 'today'}, {'kind': 'bars', 'field': 'minutes', 'days': 7}],
          'rules': [{'when': 'daily', 'at': '20:00', 'do': 'notice', 'level': 'urgent', 'title': 'Screen limit passed', 'body': '{value} of {target} min today.', 'if': {'goal': 'missed'}}],
        },
        why: 'Your screen time averages ${SignalDigest.hm(avgScreen.round())} a day; this caps it 20% lower.',
      ));
    }
    final totals = <String, int>{};
    for (final d in full) {
      d.apps.forEach((pkg, m) => totals[pkg] = (totals[pkg] ?? 0) + m);
    }
    final top = (totals.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).where((x) => x.value / full.length >= 60).firstOrNull;
    if (top != null && !have.contains('app:${top.key}')) {
      final label = labels[top.key] ?? top.key.split('.').last;
      final avg = (top.value / full.length).round();
      out.add((
        design: {
          'name': '$label Minutes', 'domain': 'mind', 'accent': 'purple', 'description': 'Time in $label each day, from the phone',
          'fields': [{'key': 'minutes', 'label': label, 'kind': 'count', 'unit': 'min', 'auto': 'app:${top.key}'}],
          'goal': {'field': 'minutes', 'op': 'max', 'value': max(15, ((avg * 0.6) / 5).round() * 5), 'per': 'day'},
          'views': [{'kind': 'today'}, {'kind': 'bars', 'field': 'minutes', 'days': 7}],
        },
        why: '$label takes about ${SignalDigest.hm(avg)} of your day.',
      ));
    }
    final ok = out.where((x) {
      final k = slug('${x.design['name']}');
      return find('${x.design['name']}') == null && !s.addonSuggestions.any((y) => slug('${(y['design'] as Map?)?['name']}') == k);
    }).toList();
    return ok;
  }

  /// One line per addon for the brain: what it records and where it stands today.
  String brief() {
    if (s.addons.isEmpty && s.addonSuggestions.isEmpty) return '';
    final b = StringBuffer('\nINSTALLED ADDONS (log with {"type":"track","addon":"<name>","values":{...}}; change one with "addon" and the same name):\n');
    for (final a in s.addons.take(15)) {
      final fs = ((a['fields'] as List?) ?? const []).whereType<Map>().map((f) => '${f['key']}:${f['kind']}${f['unit'] == null ? '' : '(${f['unit']})'}${f['options'] == null ? '' : '[${(f['options'] as List).join('|')}]'}${f['auto'] == null ? '' : ' auto=${f['auto']}'}').join(', ');
      final g = goalStatus(a);
      final rs = ((a['rules'] as List?) ?? const []).length;
      b.writeln('- ${a['name']} [${a['domain']}] v${a['version'] ?? 1}: ${fs.isEmpty ? (('${a['html'] ?? ''}').isEmpty ? 'checklist' : 'app') : fs}${g == null ? '' : ' · ${g.line}'}${rs == 0 ? '' : ' · $rs automation${rs == 1 ? '' : 's'}'}${'${a['html'] ?? ''}'.isEmpty ? '' : ' · custom screen'}${health(a)}');
    }
    final sug = pending.map((x) => (x['design'] as Map)['name']).join(', ');
    final no = s.addonSuggestions.where((x) => x['declined'] == true).map((x) => (x['design'] as Map)['name']).join(', ');
    if (sug.isNotEmpty) b.writeln('Suggested, waiting for the player: $sug');
    if (no.isNotEmpty) b.writeln('Player declined (do not suggest again): $no');
    return b.toString();
  }

  static const _numeric = {'number', 'count', 'duration', 'rating', 'check'};

  static String _when(Object? at) {
    final t = DateTime.fromMillisecondsSinceEpoch((at as num?)?.toInt() ?? 0);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  static String _entryLine(Map<String, dynamic> addon, Map en) {
    final v = (en['v'] as Map?)?.cast<String, dynamic>() ?? const {};
    final note = '${en['note'] ?? ''}'.trim();
    return '${_when(en['at'])} ${describe(addon, v)}${note.isEmpty ? '' : ' "$note"'}';
  }

  /// What the brain knows about the addons' DATA, not only their design: per addon today's totals, the last 7 days of
  /// every number field, the goal and streak, the newest entries (text answers included) and what its own screen
  /// saved. Kept under [budget] characters so a small on-phone model still has room to think; the brain can ask for
  /// everything with a "read" action.
  String dataBrief({int recent = 3, int budget = 5000}) {
    if (s.addons.isEmpty) return '';
    final b = StringBuffer('\nADDON DATA (what the player entered; dates are local time; ask for more with {"type":"read","addon":"<name>","days":30}):\n');
    for (final a in s.addons) {
      final fs = ((a['fields'] as List?) ?? const []).whereType<Map>().toList();
      final entries = ((a['entries'] as List?) ?? const []).whereType<Map>().toList();
      final one = StringBuffer('- ${a['name']}: ${entries.length} entr${entries.length == 1 ? 'y' : 'ies'}');
      final nums = fs.where((f) => _numeric.contains('${f['kind']}')).toList();
      if (nums.isNotEmpty && entries.isNotEmpty) {
        one.write(' · today ${nums.map((f) => '${f['label']} ${fmt(dayTotal(a, '${f['key']}', e.today))}${f['unit'] == null ? '' : ' ${f['unit']}'}').join(', ')}');
        one.write(' · last 7 days (oldest→today) ${nums.map((f) => '${f['key']} ${series(a, '${f['key']}').map((d) => fmt(d.value)).join('/')}').join('; ')}');
      }
      final g = goalStatus(a);
      if (g != null) one.write(' · goal: ${g.line}${streak(a) > 0 ? ' streak ${streak(a)}d' : ''}');
      if (entries.isNotEmpty) {
        one.write('\n    latest: ${entries.reversed.take(recent).map((en) => _entryLine(a, en)).join(' | ')}');
      }
      final store = a['store'];
      if (store is Map && store.isNotEmpty) {
        final j = jsonEncode(store);
        one.write('\n    its screen saved: ${j.length > 240 ? '${j.substring(0, 240)}…' : j}');
      }
      if (b.length + one.length > budget) {
        b.writeln('- (${s.addons.length - s.addons.indexOf(a)} more addons: read them by name)');
        break;
      }
      b.writeln(one);
    }
    return b.toString();
  }

  /// Everything one addon holds for the last [days] days, for the brain's "read" action: design, every entry (newest
  /// last), daily totals and the custom screen's saved data. Capped at [budget] characters (oldest entries dropped).
  String readData(String name, {int days = 30, int budget = 9000}) {
    final a = find(name);
    if (a == null) return 'No addon called "$name". Installed: ${s.addons.map((x) => x['name']).join(', ')}.';
    days = days.clamp(1, 365);
    final since = HesClock.dayStart(e.today).subtract(Duration(days: days - 1)).millisecondsSinceEpoch;
    final fs = ((a['fields'] as List?) ?? const []).whereType<Map>().toList();
    final head = StringBuffer('ADDON ${a['name']} [${a['domain']}] ${a['description'] ?? ''}\n')
      ..writeln('fields: ${fs.map((f) => '${f['key']} (${f['label']}, ${f['kind']}${f['unit'] == null ? '' : ', ${f['unit']}'})').join('; ')}');
    final g = goalStatus(a);
    if (g != null) head.writeln('goal: ${g.line} streak ${streak(a)} days');
    final nums = fs.where((f) => _numeric.contains('${f['kind']}')).toList();
    if (nums.isNotEmpty) {
      for (final f in nums) {
        head.writeln('daily ${f['key']} (oldest→today): ${series(a, '${f['key']}', days: days.clamp(1, 60)).map((d) => '${d.day.substring(5)}=${fmt(d.value)}').join(' ')}');
      }
    }
    final store = a['store'];
    if (store is Map && store.isNotEmpty) {
      final j = jsonEncode(store);
      head.writeln('its screen saved: ${j.length > 2500 ? '${j.substring(0, 2500)}…' : j}');
    }
    final lines = [
      for (final en in ((a['entries'] as List?) ?? const []).whereType<Map>())
        if (((en['at'] as num?) ?? 0) >= since) _entryLine(a, en),
    ];
    var shown = lines;
    while (shown.isNotEmpty && head.length + shown.join('\n').length > budget) {
      shown = shown.sublist((shown.length / 4).ceil());
    }
    head.writeln('entries in the last $days days: ${lines.length}${shown.length < lines.length ? ' (newest ${shown.length} shown)' : ''}');
    for (final l in shown) {
      head.writeln('  $l');
    }
    return head.toString();
  }

  // ── Usage and health: what evolution looks at ──

  Map<String, dynamic> _stats(Map<String, dynamic> addon) => (addon['stats'] is Map ? (addon['stats'] as Map).cast<String, dynamic>() : <String, dynamic>{});

  /// The player opened it.
  void noteOpen(Map<String, dynamic> addon) {
    final st = _stats(addon);
    st['opens'] = ((st['opens'] as num?)?.toInt() ?? 0) + 1;
    st['lastOpen'] = e.clock.now().millisecondsSinceEpoch;
    addon['stats'] = st;
  }

  /// Its screen crashed. The error is kept against the version that crashed, so a fixed version reads healthy.
  void noteError(Map<String, dynamic> addon, String message) {
    final st = _stats(addon);
    st['errors'] = ((st['errors'] as num?)?.toInt() ?? 0) + 1;
    st['lastError'] = _cut(message, 300);
    st['errorVersion'] = addon['version'] ?? 1;
    st['lastErrorAt'] = e.clock.now().millisecondsSinceEpoch;
    addon['stats'] = st;
  }

  /// The current version's crash, if it has one.
  static String? brokenWith(Map<String, dynamic> addon) {
    final st = addon['stats'];
    if (st is! Map || st['lastError'] == null) return null;
    return st['errorVersion'] == (addon['version'] ?? 1) ? '${st['lastError']}' : null;
  }

  /// One short note for the brain: broken, unused, or well used.
  String health(Map<String, dynamic> addon) {
    final broken = brokenWith(addon);
    if (broken != null) return ' · BROKEN: $broken (fix it with "edit_addon")';
    final st = _stats(addon);
    final opens = (st['opens'] as num?)?.toInt() ?? 0;
    final last = (st['lastOpen'] as num?)?.toInt() ?? (addon['createdAt'] as num?)?.toInt() ?? 0;
    final days = (e.clock.now().millisecondsSinceEpoch - last) ~/ 86400000;
    if (opens == 0 && ((addon['entries'] as List?) ?? const []).isEmpty && days >= 3) return ' · never used in $days days';
    if (days >= 10) return ' · not opened for $days days';
    return opens > 0 ? ' · opened $opens×' : '';
  }

  /// Goes back to a saved version (the current one is kept in the history too, so this can be undone).
  Map<String, dynamic> rollback(Map<String, dynamic> addon, int index) {
    final h = [for (final x in (addon['history'] as List? ?? const [])) if (x is Map) x.cast<String, dynamic>()];
    if (index < 0 || index >= h.length) throw StateError('That version is gone.');
    final target = '${h[index]['html']}';
    final now = e.clock.now().millisecondsSinceEpoch;
    addon['history'] = AddonBuilder.pushHistory(addon, '${addon['html'] ?? ''}', at: now, note: 'before going back to v${h[index]['v']}');
    addon['html'] = target;
    if (h[index]['by'] != null) {
      addon['builtBy'] = h[index]['by'];
    } else {
      addon.remove('builtBy');
    }
    final perms = AddonPerms.declared(addon['perms'], html: target);
    if (perms.isNotEmpty) addon['perms'] = perms;
    addon['version'] = ((addon['version'] as num?)?.toInt() ?? 1) + 1;
    addon['updatedAt'] = now;
    e.event('system', 'Addon ${addon['name']}: back to the code of v${h[index]['v']} (now v${addon['version']})');
    return addon;
  }

  /// Its data as CSV: one row per entry, a column per field.
  static String exportCsv(Map<String, dynamic> addon) {
    final fs = ((addon['fields'] as List?) ?? const []).whereType<Map>().toList();
    String q(Object? v) {
      final t = v == null ? '' : (v is double ? fmt(v) : '$v');
      return t.contains(RegExp('[",\n]')) ? '"${t.replaceAll('"', '""')}"' : t;
    }
    final b = StringBuffer([q('when'), ...fs.map((f) => q(f['label'] ?? f['key'])), q('note')].join(','))..writeln();
    for (final en in ((addon['entries'] as List?) ?? const []).whereType<Map>()) {
      final v = (en['v'] as Map?) ?? const {};
      b.writeln([q(_when(en['at'])), ...fs.map((f) => q(v[f['key']])), q(en['note'])].join(','));
    }
    return b.toString();
  }

  /// Everything it holds (design, entries, its screen's saved data) as one JSON document.
  static Map<String, dynamic> exportData(Map<String, dynamic> addon) => {
        'hesAddonData': 1,
        'name': addon['name'],
        'exportedAt': DateTime.now().toIso8601String(),
        'fields': addon['fields'],
        'entries': addon['entries'] ?? const [],
        'store': addon['store'],
      };

  /// The design only (no entries, no saved data): what you send a friend so their HES can install the same addon.
  static Map<String, dynamic> shareable(Map<String, dynamic> addon) => {
        'hesAddon': 1,
        for (final k in const ['name', 'domain', 'description', 'accent', 'fields', 'goal', 'views', 'rules', 'log_words', 'skill', 'html', 'items', 'screen', 'perms'])
          if (addon[k] != null) k: addon[k],
      };

  /// Installs a shared design. A name already taken gets " (2)" so nothing is overwritten.
  ({Map<String, dynamic> addon, bool created}) importShared(Map<String, dynamic> design) {
    if (design['hesAddon'] == null && design['name'] == null) throw const FormatException('That file is not a HES addon.');
    final d = Map<String, dynamic>.of(design)..remove('hesAddon');
    var name = _cut(d['name'] ?? 'Shared addon', 40);
    var i = 2;
    bool taken(String n) => s.addons.any((a) => slug('${a['name']}') == slug(n));
    while (taken(name)) {
      name = '${_cut(d['name'], 34)} ($i)';
      i++;
    }
    d['name'] = name;
    return forge(d, exact: true); // never evolves a look-alike: always a new addon
  }

  /// What a custom screen may read: the spec without its code, and recent entries.
  Map<String, dynamic> bridgeData(Map<String, dynamic> addon, {List<DaySignals> phone = const [], Map<String, String> labels = const {}}) {
    final g = goalStatus(addon);
    final fs = ((addon['fields'] as List?) ?? const []).whereType<Map>();
    return {
      'addon': {for (final k in addon.keys) if (!const {'html', 'entries', 'skill', 'store', 'use', 'history', 'stats', 'grants', 'permUse', 'inbox'}.contains(k)) k: addon[k]},
      'perms': AddonPerms.view(addon),
      'entries': ((addon['entries'] as List?) ?? const []).reversed.take(300).toList().reversed.toList(),
      'today': {for (final f in fs) '${f['key']}': dayTotal(addon, '${f['key']}', e.today)},
      'week': {for (final f in fs) '${f['key']}': [for (final d in series(addon, '${f['key']}')) d.value]},
      if (g != null) 'goal': {'value': g.value, 'target': g.target, 'ok': g.ok, 'line': g.line},
      'streak': streak(addon),
      'player': s.profile.name,
      'store': addon['store'],
      'inbox': [...((addon['inbox'] as List?) ?? const [])],
      'me': {
        'name': s.profile.name,
        'level': e.level.level,
        'rank': e.rank,
        'class': s.profile.mainClass,
        'streak': s.streak,
        'coins': s.coins,
        'stats': {for (final x in s.stats.entries) x.key.name: (x.value * 10).round() / 10},
        'quests': [for (final q in s.quests.where((q) => !q.completed).take(12)) q.title],
      },
      'phone': [
        for (final d in phone)
          {
            'date': d.date,
            'sleepHours': d.sleepMin == null ? null : (d.sleepMin! / 6).round() / 10,
            'screenMin': d.screenMin,
            'pickups': d.pickups,
            'unlocks': d.unlocks,
            'nightMin': d.nightMin,
            'apps': [for (final x in (d.apps.entries.toList()..sort((p, q) => q.value.compareTo(p.value))).take(5)) {'name': labels[x.key] ?? x.key, 'min': x.value}],
          },
      ],
      'limits': {for (final x in screenLimits.entries) x.key: x.value - (((addon['use'] is Map && (addon['use'] as Map)['day'] == e.today) ? (addon['use'] as Map)[x.key] as num? : null) ?? 0).toInt()},
    };
  }
}
