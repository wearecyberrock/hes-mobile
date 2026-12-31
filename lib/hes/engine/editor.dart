import 'dart:convert';
import 'dart:math' as math;

import 'addons.dart';
import 'desk.dart';
import 'engine.dart';
import 'icm_memory.dart';
import 'life.dart';
import 'models.dart';
import 'overlay_engine.dart';
import 'plan.dart';
import 'script_engine.dart';

/// One kind of thing the Core can change: how to list it, put one back, drop one, and which keys may be set.
class _Kind {
  final String nameKey;
  final Map<String, Object? Function(Object? v)> can; // key → checked value, or null when it is no good
  final List<Map<String, dynamic>> Function() all;
  final void Function(Map<String, dynamic> item) put; // replaces the one with the same id, or adds it
  final void Function(String id) drop;
  const _Kind(this.nameKey, this.can, this.all, this.put, this.drop);
}

/// Changes or removes anything the player keeps in HES, on the player's word: the chat's `edit` action. What the model
/// sends is untrusted, so only the listed keys can be set, each checked and cut to size, and every change can be undone.
///
/// Raising what is earned (XP, level, coins, stats, quest rewards) and touching the recovery quest need a reason first:
/// [needsReason] says so, and [apply] refuses without `agreed`. Shields, locks, Auto mode and the adult block go through
/// `Council` (engine/council.dart).
class HesEditor {
  final HesEngine e;
  HesEditor(this.e);
  HesState get s => e.s;

  static const maxUndo = 20;
  static const kinds = {
    'quest', 'daily', 'alarm', 'meal', 'reward', 'skill', 'memory', 'person', 'decision', 'letter', 'client', 'idea', 'note', 'watcher', 'job', 'mission', 'payment', 'about', 'addon', 'entry', 'popup', 'script', 'log', 'gym', 'score', 'criteria', 'achievement', 'numbers', //
  };
  static final _alias = {
    'quests': 'quest', 'dailies': 'daily', 'daily_quest': 'daily', 'alarms': 'alarm', 'meals': 'meal', 'food': 'meal', 'shop': 'reward', 'shop_item': 'reward', 'rewards': 'reward', //
    'people': 'person', 'decisions': 'decision', 'letters': 'letter', 'clients': 'client', 'ideas': 'idea', 'notes': 'note', 'watchers': 'watcher', 'jobs': 'job', 'scheduled': 'job', 'missions': 'mission', 'payments': 'payment', 'money': 'payment', 'skills': 'skill', 'fact': 'memory', 'facts': 'memory', 'soul': 'about', 'body': 'about', 'addons': 'addon', 'overlay': 'popup', 'overlays': 'popup', 'popups': 'popup', //
    'scripts': 'script', 'event': 'log', 'events': 'log', 'workout': 'gym', 'scorecard': 'score', 'achievements': 'achievement', //
    for (final n in ['xp', 'level', 'coins', 'stat', 'stats', 'streak', 'best_streak', 'rank', 'ap', 'momentum']) n: 'numbers',
  };

  // ── Checks ──

  static Object? Function(Object?) _text(int n) => (v) {
        final t = '${v ?? ''}'.trim();
        return t.isEmpty ? null : (t.length > n ? t.substring(0, n) : t);
      };
  static Object? Function(Object?) _num(num lo, num hi, {bool whole = false}) => (v) {
        final n = v is num ? v : num.tryParse('$v');
        if (n == null || !n.isFinite) return null;
        final c = n.clamp(lo, hi);
        return whole ? c.round() : c.toDouble();
      };
  static Object? _bool(Object? v) => v is bool ? v : const {'true': true, 'on': true, 'yes': true, 'false': false, 'off': false, 'no': false}['$v'.toLowerCase()];
  static Object? _stat(Object? v) => StatId.values.where((x) => x.name == '$v'.toUpperCase()).firstOrNull?.name;
  static Object? _days(Object? v) => v is List ? ({for (final d in v) if (d is num && d >= 1 && d <= 7) d.toInt()}.toList()..sort()) : null;
  static Object? _list(Object? v) => v is List ? v : null;
  static Object? _map(Object? v) => v is Map ? v : null;

  static void _swap<T>(List<T> l, String Function(T) id, T x) {
    final i = l.indexWhere((y) => id(y) == id(x));
    i < 0 ? l.add(x) : l[i] = x;
  }

  _Kind? _kind(String what, Map<String, dynamic>? addon) {
    switch (what) {
      case 'quest':
        return _Kind('title', {'title': _text(160), 'stat': _stat, 'target': _num(0.1, 1e6), 'unit': _text(24), 'note': _text(300), 'deadlineAt': _num(0, 4e12, whole: true), 'xp': _num(0, 1000, whole: true), 'coins': _num(0, 1000, whole: true), 'completed': _bool},
            () => [for (final q in s.quests) q.toJson()], (j) => _swap(s.quests, (q) => q.id, Quest.fromJson(j)), (id) => e.removeQuest(id));
      case 'daily':
        return _Kind('title', {'title': _text(160), 'stat': _stat, 'target': _num(0.1, 1e6), 'unit': _text(24), 'enabled': _bool, 'xp': _num(0, 1000, whole: true), 'coins': _num(0, 1000, whole: true)}, () => [for (final d in s.dailies) d.toJson()],
            (j) => _swap(s.dailies, (d) => d.id, DailyTemplate.fromJson(j)), (id) => s.dailies.removeWhere((d) => d.id == id));
      case 'alarm':
        return _Kind('label', {'label': _text(60), 'hour': _num(0, 23, whole: true), 'minute': _num(0, 59, whole: true), 'weekdays': _days, 'enabled': _bool, 'wakeQuest': _bool},
            () => [for (final a in s.alarms) a.toJson()], (j) => _swap(s.alarms, (a) => a.id, HesAlarm.fromJson(j)), (id) => s.alarms.removeWhere((a) => a.id == id));
      case 'meal':
        final g = _num(0, 1000, whole: true);
        return _Kind('label', {'label': _text(80), 'calories': _num(0, 5000, whole: true), 'protein': g, 'carbs': g, 'fat': g, 'at': _num(1, 4e12, whole: true)},
            () => [for (final m in s.meals) m.toJson()], (j) => _swap(s.meals, (m) => m.id, Meal.fromJson(j)), (id) => s.meals.removeWhere((m) => m.id == id));
      case 'reward':
        return _Kind('name', {'name': _text(60), 'cost': _num(1, 100000, whole: true), 'description': _text(160)}, () => [for (final x in s.shop) x.toJson()],
            (j) => _swap(s.shop, (x) => x.id, ShopItem.fromJson(j)), (id) => s.shop.removeWhere((x) => x.id == id));
      case 'skill':
        final p = Plan(e);
        return _Kind(
            'name',
            {'name': _text(48), 'stat': _stat, 'group': _text(40), 'share': _num(0, 100), 'steps': _list, 'done': _num(0, 20, whole: true), 'make': _text(200), 'why': _text(200)},
            () => [for (final k in s.skills) {...p.skillPlan(k.id), ...k.toJson()}],
            (j) {
              _swap(s.skills, (k) => k.id, Skill.fromJson(j));
              if (const ['group', 'share', 'steps', 'done', 'make', 'why'].any(j.containsKey)) p.setSkillPlan('${j['id']}', j);
            },
            p.dropSkill);
      case 'memory':
        return _Kind('text', {'text': _text(400), 'category': (v) => MemoryFact.categories.contains(v) ? v : null, 'pinned': _bool}, () => [for (final f in IcmMemory(s).facts) f.toJson()], (j) {
          final m = IcmMemory(s);
          if (m.updateFact('${j['id']}', text: '${j['text']}', category: '${j['category']}', pinned: j['pinned'] == true)) return;
          m.remember('${j['text']}', category: '${j['category']}', pinned: j['pinned'] == true, source: '${j['source'] ?? 'ai'}');
        }, (id) => IcmMemory(s).deleteFact(id));
      case 'person' || 'decision' || 'letter':
        final key = const {'person': 'people', 'decision': 'decisions', 'letter': 'letters'}[what]!;
        List<Map<String, dynamic>> all() => [for (final x in (s.ext[key] is List ? s.ext[key] as List : const [])) if (x is Map) x.cast<String, dynamic>()];
        return _Kind(
            const {'person': 'name', 'decision': 'what', 'letter': 'text'}[what]!,
            switch (what) {
              'person' => {'name': _text(60), 'who': _text(40), 'born': (v) => LifeBook.birthday('$v'), 'every': _num(0, 365, whole: true), 'likes': _list},
              'decision' => {'what': _text(240), 'why': _text(400), 'expect': _text(240), 'instead': _text(240), 'lesson': _text(240), 'private': _bool},
              _ => {'text': _text(2000), 'when': (v) => v == 'bad_day' || v == 'rank_up' || DateTime.tryParse('$v') != null ? '$v' : null},
            },
            all, (j) => s.ext[key] = [for (final x in all()) if (x['id'] != j['id']) x, j], (id) => s.ext[key] = [for (final x in all()) if (x['id'] != id) x]);
      case 'client' || 'idea' || 'note' || 'watcher' || 'job' || 'mission' || 'payment':
        final key = const {'client': 'clients', 'idea': 'ideas', 'note': 'notes', 'watcher': 'watchers', 'job': 'jobs', 'mission': 'missions', 'payment': 'money'}[what]!;
        List<Map<String, dynamic>> all() => [for (final x in (s.ext[key] is List ? s.ext[key] as List : const [])) if (x is Map) x.cast<String, dynamic>()];
        return _Kind(
            const {'client': 'name', 'mission': 'goal', 'payment': 'who'}[what] ?? 'title',
            switch (what) {
              'client' => {'name': _text(60), 'what': _text(200), 'price': _num(0, 1e9), 'next': _text(200), 'stage': (v) => Desk.stages.contains(v) ? v : null},
              'idea' => {'title': _text(140), 'hook': _text(240), 'on': _text(24), 'script': _text(8000), 'views': _num(0, 1e10, whole: true), 'stage': (v) => Desk.ideaStages.contains(v) ? v : null},
              'note' => {'title': _text(100), 'sum': _text(6000)},
              'watcher' => {'title': _text(80), 'when': _text(200)},
              // What a job sends or does was agreed to word for word: only its name changes here. A new wording is a new job.
              'job' => {'title': _text(80)},
              'mission' => {'goal': _text(300)},
              _ => {'who': _text(60)},
            },
            all, (j) => s.ext[key] = [for (final x in all()) if (x['id'] != j['id']) x, j], (id) => s.ext[key] = [for (final x in all()) if (x['id'] != id) x]);
      case 'popup':
        final o = OverlayEngine(s.ext);
        return _Kind(
            'name',
            {
              'name': _text(60), 'description': _text(200), 'enabled': _bool, 'mode': _text(24), 'triggerKind': _text(24), 'triggerConfig': _map, 'escalation': _map, 'actions': _list, //
              'html': _text(240 * 1024), 'durationSeconds': _num(0, 86400, whole: true), 'intervalSeconds': _num(0, 86400, whole: true), 'perms': _list,
            },
            () => [for (final x in o.all) x.toJson()],
            (j) => o.upsert(HesOverlayRule.fromJson(j), preserveGrants: false), // the edit clears them, an undo brings back what was allowed
            o.delete);
      case 'script':
        final x = ScriptEngine(s.ext);
        return _Kind('name', {'name': _text(60), 'description': _text(200), 'variables': _list, 'schedule': _text(60), 'steps': _list}, () => [for (final y in x.all) y.toJson()],
            (j) => x.upsert(HesScript.fromJson(j)), x.delete);
      case 'log':
        return _Kind('summary', {'summary': _text(300)}, () => [for (final v in s.events) v.toJson()], (j) {
          final v = HesEvent.fromJson(j), i = s.events.indexWhere((x) => x.id == v.id);
          if (i >= 0) {
            s.events[i] = v;
          } else {
            final at = s.events.indexWhere((x) => x.at <= v.at); // newest first
            s.events.insert(at < 0 ? s.events.length : at, v);
            _pay(v, 1);
          }
        }, (id) {
          final v = s.events.where((x) => x.id == id).firstOrNull;
          if (v == null) return;
          s.events.remove(v);
          _pay(v, -1); // what the entry gave goes with it
        });
      case 'achievement':
        List<String> gone() => [for (final x in (s.ext['achievementsGone'] as List? ?? const [])) '$x'];
        return _Kind('title', {'title': _text(60), 'desc': _text(200)}, () => [for (final x in s.profile.achievements) x], (j) {
          s.ext['achievementsGone'] = gone()..remove('${j['id']}');
          _swap(s.profile.achievements, (x) => '${x['id']}', j);
        }, (id) {
          s.ext['achievementsGone'] = [...gone(), id];
          s.profile.achievements.removeWhere((x) => '${x['id']}' == id);
        });
      case 'addon':
        return _Kind('name', {'name': _text(40), 'description': _text(300)}, () => [for (final a in s.addons) a], (j) => _swap(s.addons, (a) => '${a['id']}', j), (id) => s.addons.removeWhere((a) => '${a['id']}' == id));
      case 'entry':
        if (addon == null) return null;
        final l = (addon['entries'] as List?) ?? (addon['entries'] = <Map<String, dynamic>>[]);
        Map<String, dynamic> show(Map x) => {'id': '${x['at']}', 'text': '${Addons.describe(addon, ((x['v'] as Map?) ?? const {}).cast<String, dynamic>())} ${x['note'] ?? ''}', ...x.cast<String, dynamic>()};
        return _Kind('text', {'values': _map, 'note': _text(120)}, () => [for (final x in l.reversed) if (x is Map) show(x)], (j) {
          final v = {'at': j['at'], 'v': j['v'], if (j['note'] != null) 'note': j['note']};
          final i = l.indexWhere((x) => x is Map && x['at'] == j['at']);
          if (i >= 0) {
            l[i] = v;
          } else {
            l.add(v);
            l.sort((a, b) => ((a as Map)['at'] as num).compareTo((b as Map)['at'] as num));
          }
        }, (id) => l.removeWhere((x) => x is Map && '${x['at']}' == id));
    }
    return null;
  }

  void _pay(HesEvent v, int sign) {
    s.xpTotal = math.max(0, s.xpTotal + sign * v.xp);
    s.coins = math.max(0, s.coins + sign * v.coins);
  }

  // ── XP, level, coins, stats ──

  Map<String, num> _numbers() => {
        'xp': s.xpTotal, 'coins': s.coins, 'ap': s.ap, 'momentum': s.momentum, 'streak': s.streak, 'best_streak': s.bestStreak, //
        for (final k in StatId.values) k.name: s.stats[k] ?? 10,
      };

  void _setNumbers(Map<String, num> n) {
    s
      ..xpTotal = n['xp']!.round()
      ..coins = n['coins']!.round()
      ..ap = n['ap']!.round()
      ..momentum = n['momentum']!.toDouble()
      ..streak = n['streak']!.round()
      ..bestStreak = math.max(n['best_streak']!.round(), n['streak']!.round());
    for (final k in StatId.values) {
      s.stats[k] = n[k.name]!.toDouble();
    }
  }

  static const _top = {'xp': 5000000, 'coins': 1000000, 'ap': 1000, 'momentum': 2, 'streak': 3650, 'best_streak': 3650};

  /// The numbers as [a] would leave them; null when it names none. `set` = the new value, `by` = more or less.
  Map<String, num>? _wanted(Map<String, dynamic> a) {
    final asked = '${a['what'] ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    final out = _numbers();
    var any = false;
    num? n(Object? v) {
      final x = v is num ? v : num.tryParse('$v'.replaceAll(',', ''));
      return x != null && x.isFinite ? x : null;
    }

    void put(String key, Object? v, bool by) {
      final up = key.trim().toUpperCase(), low = key.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
      if (low == 'stats' && v is Map) return v.forEach((k, x) => put('$k', x, by));
      if (low == 'rank') {
        final i = '$v'.toLowerCase() == 'monarch' ? rankLadder.length : rankLadder.indexWhere((r) => r.$2.toLowerCase() == '$v'.toLowerCase());
        if (i < 0) return;
        final floor = i == 0 ? 10.0 : rankLadder[i - 1].$1, ids = StatId.values, avg = ids.fold<double>(0, (t, k) => t + out[k.name]!) / ids.length;
        for (final k in ids) {
          out[k.name] = (math.max(0, out[k.name]! + floor - avg) * 100).ceil() / 100;
        }
        any = true;
        return;
      }
      final x = n(v);
      if (x == null) return;
      if (low == 'level') {
        final want = (by ? levelFromXp(out['xp']!.round()).level + x : x).round().clamp(1, 200);
        out['xp'] = [for (var l = 1; l < want; l++) xpToNext(l)].fold<int>(0, (t, q) => t + q);
      } else {
        final k = StatId.values.any((q) => q.name == up) ? up : low;
        if (!out.containsKey(k)) return;
        out[k] = (by ? out[k]! + x : x).clamp(0, _top[k] ?? 150);
      }
      any = true;
    }

    for (final (key, by) in [('set', false), ('by', true)]) {
      final m = a[key];
      if (m is num || m is String) {
        put(asked, m, by);
      } else if (m is Map) {
        for (final x in m.entries) {
          if (x.key == 'stat') continue;
          put(x.key == 'value' ? (m['stat'] != null ? '${m['stat']}' : asked) : '${x.key}', x.value, by);
        }
      }
    }
    return any ? out : null;
  }

  String _editNumbers(Map<String, dynamic> a) {
    final was = _numbers(), now = _wanted(a);
    if (now == null) return _no('Tell me the new number: XP, level, coins, AP, streak, best streak, momentum, rank or a stat (${StatId.values.map((x) => x.name).join(', ')}).');
    final diff = [for (final k in was.keys) if (was[k] != now[k]) k];
    if (diff.isEmpty) return _no('It already is that.');
    _remember('numbers', null, {'numbers': was});
    _setNumbers(now);
    String f(num v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(2);
    return 'Changed ${diff.map((k) => '${k.replaceAll('_', ' ').toUpperCase()} ${f(was[k]!)} → ${f(now[k]!)}').join(', ')}. Level ${levelFromXp(s.xpTotal).level}, rank ${e.rank}. Say "undo that" to go back.';
  }

  /// What the player has to give a reason for first, in words, or null. Lowering a number never does.
  String? needsReason(Map<String, dynamic> a) {
    if (a['undo'] == true) return null;
    final asked = '${a['what'] ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_'), what = _alias[asked] ?? asked;
    if (what == 'numbers') {
      final was = _numbers(), now = _wanted(a);
      if (now == null) return null;
      final up = [for (final k in was.keys) if (now[k]! > was[k]!) k.replaceAll('_', ' ').toUpperCase()];
      return up.isEmpty ? null : 'raise your ${up.join(', ')}';
    }
    if (what != 'quest' && what != 'daily') return null;
    final set = a['set'] is Map ? a['set'] as Map : const {};
    if (set.keys.any(const {'xp', 'coins', 'completed'}.contains)) return 'change what a $what gives or whether it is done';
    if (what == 'daily') return null;
    final id = '${a['id'] ?? ''}', all = [for (final q in s.quests) q.toJson()];
    final hit = (id.isNotEmpty ? all.where((q) => q['id'] == id) : _match(all, 'title', '${a['match'] ?? ''}'.trim(), open: true)).firstOrNull;
    return hit != null && hit['kind'] == QuestKind.recovery.name ? 'change your recovery quest without doing it' : null;
  }

  // ── The edit ──

  /// Runs one edit and says what happened. Args: {what, match? | id?, set?:{...}, remove?:true, add?:true, addon?, day?}
  /// or {undo:true}. [failed] tells whether anything changed.
  bool failed = false;
  String _no(String why) {
    failed = true;
    return why;
  }

  String apply(Map<String, dynamic> a, {bool agreed = false}) {
    failed = false;
    if (a['undo'] == true) return _undo();
    final asked = '${a['what'] ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    final what = _alias[asked] ?? asked;
    if (!agreed && needsReason(a) != null) return _no('Tell me why first, in the Core chat: that would ${needsReason(a)}.');
    if (what == 'numbers') return _editNumbers(a);
    if (!kinds.contains(what)) return _no('I can edit: ${kinds.join(', ')}.');
    final set = a['set'] is Map ? {...(a['set'] as Map).cast<String, dynamic>()} : <String, dynamic>{};
    // Models also write it as text, or inside "set" (2026-12-24: "remove the log entry" changed nothing).
    final remove = _bool(a['remove']) == true || _bool(set.remove('remove')) == true, find = '${a['match'] ?? ''}'.trim(), id = '${a['id'] ?? ''}'.trim();
    if (const {'gym', 'score', 'criteria', 'about'}.contains(what)) return _special(what, a, set, remove, find);

    final addon = what == 'entry' ? Addons(e).find('${a['addon'] ?? ''}') : null;
    if (what == 'entry' && addon == null) return _no('Tell me which add-on the entry is in.');
    final k = _kind(what, addon)!;
    if (a['add'] == true) return _add(what, k, set);

    final all = k.all();
    final hits = id.isNotEmpty ? all.where((x) => '${x['id']}' == id).toList() : _match(all, k.nameKey, find, open: what == 'quest');
    if (hits.isEmpty) return _no(find.isEmpty && id.isEmpty ? 'Tell me which $what.' : 'I could not find that $what${find.isEmpty ? '' : ' ("$find")'}.');
    if (remove && hits.length > 1) return _no('${hits.length} match: ${hits.take(5).map((x) => _short(x[k.nameKey])).join('; ')}. Which one?');
    final was = _copy(hits.first), name = _short(was[k.nameKey]);

    if (remove) {
      _remember(what, addon, was);
      k.drop('${was['id']}');
      return 'Removed the $what "$name". Say "undo that" to bring it back.';
    }
    final now = _copy(was), changed = <String>[];
    for (final x in set.entries) {
      final ok = k.can[x.key]?.call(x.value);
      if (ok == null) continue;
      if (what == 'entry' && x.key == 'values') {
        now['v'] = {...((was['v'] as Map?) ?? const {}), ..._checked(addon!, (ok as Map).cast<String, dynamic>())};
      } else {
        now[x.key] = ok;
      }
      changed.add(x.key);
    }
    if (changed.isEmpty) return _no('Nothing to change there. For a $what I can set: ${k.can.keys.join(', ')}.');
    _remember(what, addon, was);
    if (what == 'popup') now['grants'] = const <String>[]; // new content asks for its permissions again
    k.put(now);
    return 'Changed the $what "$name": ${changed.where((c) => c != 'html').map((c) => '$c ${_short(now[c] ?? now['v'])}').join(', ')}${changed.contains('html') ? ' (new screen)' : ''}.';
  }

  String _add(String what, _Kind k, Map<String, dynamic> set) {
    if (what != 'reward') return _no('To add a $what use its own action.');
    final item = <String, dynamic>{'id': 'shop-${e.clock.now().microsecondsSinceEpoch}', 'cost': 100};
    for (final x in set.entries) {
      final ok = k.can[x.key]?.call(x.value);
      if (ok != null) item[x.key] = ok;
    }
    if (item['name'] == null) return _no('Name the reward.');
    if (s.shop.length >= 60) return _no('The shop is full.');
    k.put(item);
    return 'New reward: ${item['name']}, ${item['cost']} coins.';
  }

  /// Exact name first, then a name containing the words. Completed quests only when nothing open fits.
  static List<Map<String, dynamic>> _match(List<Map<String, dynamic>> all, String key, String find, {bool open = false}) {
    final f = find.toLowerCase();
    if (f.isEmpty) return const [];
    if (f == 'last' || f == 'latest') return all.take(1).toList();
    String n(Map x) => '${x[key]}'.toLowerCase();
    final exact = all.where((x) => n(x) == f).toList(), l = exact.isNotEmpty ? exact : all.where((x) => n(x).contains(f)).toList();
    final still = open ? l.where((x) => x['completed'] != true).toList() : l;
    return still.isEmpty ? l : still;
  }

  /// Values for an add-on entry, through the add-on's own field checks.
  Map<String, dynamic> _checked(Map<String, dynamic> addon, Map<String, dynamic> values) {
    final probe = <String, dynamic>{'name': addon['name'], 'fields': addon['fields']};
    final events = s.events.length;
    try {
      Addons(e).log(probe, values);
      return (((probe['entries'] as List).single as Map)['v'] as Map).cast<String, dynamic>();
    } catch (_) {
      return const {};
    } finally {
      if (s.events.length > events) s.events.removeRange(0, s.events.length - events); // the check is not a log
    }
  }

  String _special(String what, Map<String, dynamic> a, Map<String, dynamic> set, bool remove, String find) {
    final p = Plan(e);
    if (what == 'about') {
      final body = SoulBodyProfile(s.ext), keys = {for (final l in SoulBodyProfile.sections.values) for (final f in l) f.key};
      final use = remove ? {for (final k in [find.toLowerCase().replaceAll(' ', '_')]) k: ''} : set;
      final ok = use.entries.where((x) => keys.contains(x.key)).toList();
      if (ok.isEmpty) return _no('About you I can set: ${keys.join(', ')}.');
      _remember(what, null, {'id': what, 'raw': body.raw});
      for (final x in ok) {
        body.set(x.key, x.value is String || x.value is num ? _text(300)(x.value) : null);
      }
      return 'Updated about you: ${ok.map((x) => x.key.replaceAll('_', ' ')).join(', ')}. It stays on this phone.';
    }
    if (!p.exists) return _no('You have no plan yet. Open System → Plan to make one.');
    final day = (a['day'] is num ? (a['day'] as num).toInt() : p.weekday).clamp(1, 7);
    void keep() => _remember(what, null, {'id': what, 'plan': s.ext['plan']});
    if (what == 'gym') {
      final items = [for (final x in _list(set['items']) as List? ?? const []) if (x is Map) x.cast<String, dynamic>() else {'name': '$x'}];
      if (!remove && items.isEmpty) return _no('Give me the exercises for that day.');
      keep();
      p.setGymDay(day, remove ? '' : '${set['name'] ?? p.gymDay(day)?.name ?? 'Training'}', remove ? const [] : items);
      return remove ? '${Plan.dayNames[day - 1]} is a rest day now.' : '${Plan.dayNames[day - 1]}: ${p.gymDay(day)!.items.map((x) => x['name']).join(', ')}.';
    }
    if (what == 'criteria') {
      final l = [for (final x in _list(set['items']) as List? ?? const []) '$x'];
      if (l.isEmpty) return _no('Give me the whole list of weekly lines.');
      keep();
      p.setCriteria(l);
      return 'Your weekly score has ${p.criteria.length} lines.';
    }
    final c = p.criteria.where((c) => find.isNotEmpty && c.text.toLowerCase().contains(find.toLowerCase())).firstOrNull;
    if (c == null) return _no('Your weekly score has: ${p.criteria.map((c) => c.text).join('; ')}.');
    final v = _bool(set['passed']);
    if (v == null && !remove) return _no('Did it pass, yes or no?');
    keep();
    p.setScore(p.week, c.id, remove ? null : v as bool);
    return 'Scored "${_short(c.text)}": ${remove ? 'cleared' : v == true ? 'passed' : 'missed'}.';
  }

  // ── Undo ──

  static Map<String, dynamic> _copy(Object? v) => (jsonDecode(jsonEncode(v)) as Map).cast<String, dynamic>();
  static String _short(Object? v) {
    final t = v is List || v is Map ? jsonEncode(v) : '$v';
    return t.length > 60 ? '${t.substring(0, 60)}…' : t;
  }

  List get _log => s.ext['editUndo'] is List ? s.ext['editUndo'] as List : const [];

  void _remember(String what, Map<String, dynamic>? addon, Map<String, dynamic> was) {
    final l = [..._log, {'what': what, if (addon != null) 'addon': addon['id'], 'was': _copy(was)}];
    s.ext['editUndo'] = l.length > maxUndo ? l.sublist(l.length - maxUndo) : l;
  }

  String _undo() {
    if (_log.isEmpty) return _no('There is no edit to undo.');
    final x = _copy(_log.last);
    s.ext['editUndo'] = _log.sublist(0, _log.length - 1);
    final what = '${x['what']}', was = (x['was'] as Map).cast<String, dynamic>();
    if (was['numbers'] is Map) {
      _setNumbers((was['numbers'] as Map).cast<String, num>());
      return 'Undone: your numbers are as they were.';
    }
    if (was['plan'] is Map) {
      s.ext['plan'] = (was['plan'] as Map).cast<String, dynamic>();
      return 'Undone: your $what is as it was.';
    }
    if (what == 'about') {
      s.ext['soulBody'] = (was['raw'] as Map).cast<String, dynamic>();
      return 'Undone.';
    }
    final k = _kind(what, x['addon'] == null ? null : s.addons.where((a) => a['id'] == x['addon']).firstOrNull);
    if (k == null) return _no('That can no longer be undone.');
    k.put(was);
    return 'Undone: the $what "${_short(was[k.nameKey])}" is back as it was.';
  }
}
