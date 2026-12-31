import 'dart:math';

import 'engine.dart';
import 'models.dart';

/// One finished (or running) day, in numbers.
class DayRecord {
  final String day;
  final Map<String, dynamic> m;
  const DayRecord(this.day, this.m);
  num? n(String k) => m[k] is num ? m[k] as num : null;
  int get done => (n('done') ?? 0).toInt();
  int get all => (n('all') ?? 0).toInt();
  double get ratio => all == 0 ? 0 : done / all;
  bool get opened => m['opened'] != false;
  DateTime get date => HesClock.dayStart(day);
}

enum PulseState { fresh, steady, rising, slipping, down }

/// THE PULSE: how well the player follows their own quests, measured against their own normal and nobody else's.
/// One small record a day in `state.ext['days']` (kept a year). Everything here is counted, not guessed.
class Pulse {
  final Map<String, dynamic> ext;
  final DateTime now;
  Pulse(this.ext, this.now);

  static const keep = 400;

  Map<String, dynamic> get _days => ext['days'] is Map ? (ext['days'] as Map).cast<String, dynamic>() : {};

  /// Oldest first.
  List<DayRecord> get all => [for (final k in _days.keys.toList()..sort()) if (_days[k] is Map) DayRecord(k, (_days[k] as Map).cast<String, dynamic>())];

  void put(String day, Map<String, dynamic> values) {
    final d = Map<String, dynamic>.from(_days);
    d[day] = {...?(d[day] as Map?)?.cast<String, dynamic>(), for (final e in values.entries) if (e.value != null) e.key: e.value};
    final keys = d.keys.toList()..sort();
    while (keys.length > keep) {
      d.remove(keys.removeAt(0));
    }
    ext['days'] = d;
  }

  /// Called when a HES day ends, before its quests are thrown away.
  static void close(HesState s, String day, List<Quest> dailies, int skipped, DateTime now) {
    final p = Pulse(s.ext, now), from = HesClock.dayStart(day), to = from.add(const Duration(days: 1));
    bool inDay(HesEvent e) => e.at >= from.millisecondsSinceEpoch && e.at < to.millisecondsSinceEpoch;
    final ev = s.events.where(inDay).toList();
    final done = ev.where((e) => e.kind == 'quest' && e.xp > 0).map((e) => DateTime.fromMillisecondsSinceEpoch(e.at)).toList()..sort();
    final guard = [for (final e in ev) if (e.kind == 'guard') DateTime.fromMillisecondsSinceEpoch(e.at).hour];
    p.put(day, {
      'done': dailies.where((q) => q.completed).length,
      'all': dailies.length,
      if (done.isNotEmpty) 'first': done.first.hour * 60 + done.first.minute,
      if (guard.isNotEmpty) 'pull': guard,
      'meals': ev.where((e) => e.kind == 'meal').length,
      'missed': [for (final q in dailies) if (!q.completed) q.title].take(8).toList(),
      'xp': ev.fold<int>(0, (a, e) => a + (e.xp > 0 ? e.xp : 0)),
    });
    for (var i = 1; i <= min(skipped, 30); i++) {
      final d = HesClock.dayKey(from.add(Duration(days: i, hours: 6)));
      if (!p._days.containsKey(d)) p.put(d, {'done': 0, 'all': dailies.length, 'opened': false});
    }
  }

  static double _avg(Iterable<num> l) => l.isEmpty ? 0 : l.fold<double>(0, (a, b) => a + b) / l.length;
  static double _median(List<num> l) {
    if (l.isEmpty) return 0;
    final s = [...l]..sort();
    return s.length.isOdd ? s[s.length ~/ 2].toDouble() : (s[s.length ~/ 2 - 1] + s[s.length ~/ 2]) / 2;
  }

  List<DayRecord> last(int n, {int skip = 0}) {
    final l = all.where((d) => d.all > 0).toList();
    final end = max(0, l.length - skip);
    return l.sublist(max(0, end - n), end);
  }

  /// Their own usual share of quests done: the 28 days before the last three.
  double get normal {
    final l = last(28, skip: 3);
    return l.length < 4 ? _avg(all.where((d) => d.all > 0).map((d) => d.ratio)) : _avg(l.map((d) => d.ratio));
  }

  double get lately => _avg(last(3).map((d) => d.ratio));

  /// 0 to 100: this week against their own best. 100 = everything they set out to do.
  int get score => (100 * _avg(last(7).map((d) => d.ratio))).round();

  PulseState get state {
    final l = last(40);
    if (l.length < 4) return PulseState.fresh;
    if (l.reversed.take(3).every((d) => d.done == 0)) return PulseState.down;
    final gap = lately - normal;
    if (gap <= -0.25 || (signs.length >= 2 && gap < 0)) return PulseState.slipping;
    return gap >= 0.15 ? PulseState.rising : PulseState.steady;
  }

  /// What changed, in plain words with the numbers. Each one compares the last 3 days with their own normal.
  List<String> get signs {
    final a = last(3), b = last(28, skip: 3);
    if (a.length < 3 || b.length < 5) return const [];
    final out = <String>[];
    (double, double)? two(String k) {
      final x = [for (final d in a) ?d.n(k)], y = [for (final d in b) ?d.n(k)];
      return x.length < 2 || y.length < 4 ? null : (_avg(x), _median(y));
    }

    String hm(num m) => m >= 60 ? '${m ~/ 60} h ${(m % 60).round()} min' : '${m.round()} min';
    if (lately <= normal - 0.2) out.add('You did ${(lately * 100).round()}% of your quests in the last 3 days. Your normal is ${(normal * 100).round()}%.');
    if (two('screen') case (final x, final y) when x > y * 1.35 && x - y > 40) out.add('Screen time is up: ${hm(x)} a day, usually ${hm(y)}.');
    if (two('sleep') case (final x, final y) when x < y - 50) out.add('You sleep less: ${hm(x)}, usually ${hm(y)}.');
    if (two('night') case (final x, final y) when x > y + 25) out.add('You are on the phone at night: ${hm(x)} after midnight, usually ${hm(y)}.');
    if (two('first') case (final x, final y) when x > y + 90) out.add('Your first quest comes later: around ${_clock(x)}, usually ${_clock(y)}.');
    if (two('steps') case (final x, final y) when x < y * 0.6 && y > 2000) out.add('You move less: ${x.round()} steps a day, usually ${y.round()}.');
    final gone = a.where((d) => !d.opened).length;
    if (gone > 0) out.add('You did not open HES on $gone of the last 3 days.');
    return out;
  }

  static String _clock(num m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).round().toString().padLeft(2, '0')}';

  /// The hours when their own shielded apps pull hardest, worst first (needs a week of data).
  List<({int hour, int hits})> get riskyHours {
    final h = List.filled(24, 0);
    final l = last(28);
    for (final d in l) {
      for (final x in (d.m['pull'] is List ? d.m['pull'] as List : const [])) {
        if (x is num && x >= 0 && x < 24) h[x.toInt()]++;
      }
    }
    final total = h.fold<int>(0, (a, b) => a + b);
    if (l.length < 7 || total < 6) return const [];
    return ([for (var i = 0; i < 24; i++) if (h[i] >= 3 && h[i] / total >= 0.12) (hour: i, hits: h[i])]..sort((a, b) => b.hits.compareTo(a.hits))).take(3).toList();
  }

  /// "9 pm is your weakest hour", 30 minutes before it, or nothing.
  String? warnAhead() {
    final t = now.add(const Duration(minutes: 30));
    final r = riskyHours.where((x) => x.hour == t.hour).firstOrNull;
    if (r == null || t.minute >= 30) return null;
    return 'Around ${_clock(r.hour * 60)} your apps pull you in most (${r.hits} times this month). Decide now what you do then.';
  }

  /// Links between the numbers, found by splitting their days in two halves. Only shown with enough days and a clear gap.
  List<String> get patterns {
    final l = last(90);
    if (l.length < 14) return const [];
    final out = <(double, String)>[];
    void check(String key, String high, String low, {bool nextDay = false}) {
      final pairs = <(num, double)>[];
      for (var i = 0; i < l.length; i++) {
        final x = l[i].n(key);
        if (x == null) continue;
        if (!nextDay) {
          pairs.add((x, l[i].ratio));
        } else if (i + 1 < l.length && l[i + 1].date.difference(l[i].date).inHours <= 26) {
          pairs.add((x, l[i + 1].ratio));
        }
      }
      if (pairs.length < 12) return;
      final mid = _median([for (final p in pairs) p.$1]);
      final hi = [for (final p in pairs) if (p.$1 > mid) p.$2], lo = [for (final p in pairs) if (p.$1 <= mid) p.$2];
      if (hi.length < 5 || lo.length < 5) return;
      final gap = _avg(hi) - _avg(lo);
      if (gap.abs() < 0.12) return;
      final words = (gap > 0 ? high : low).replaceAll('{x}', key == 'steps' ? '${mid.round()}' : (key == 'first' ? _clock(mid) : '${(mid / 60).toStringAsFixed(1)} h'));
      out.add((gap.abs(), '$words: ${(max(_avg(hi), _avg(lo)) * 100).round()}% of quests done, against ${(min(_avg(hi), _avg(lo)) * 100).round()}% (${pairs.length} days).'));
    }

    check('sleep', 'You do more after sleeping over {x}', 'You do more after sleeping under {x}');
    check('screen', 'You do more on days with over {x} of screen', 'You do more on days with under {x} of screen');
    check('night', 'You do more the day after late phone use', 'You do more the day after no late phone use', nextDay: true);
    check('steps', 'You do more on days with over {x} steps', 'You do more on days with under {x} steps');
    check('first', 'You do more when your first quest is after {x}', 'You do more when your first quest is before {x}');
    final days = [for (var d = 1; d <= 7; d++) [for (final x in l) if (x.date.weekday == d) x.ratio]];
    if (days.every((x) => x.length >= 2)) {
      final a = [for (final x in days) _avg(x)], hi = a.indexOf(a.reduce(max)), lo = a.indexOf(a.reduce(min));
      if (a[hi] - a[lo] >= 0.2) out.add((a[hi] - a[lo], '${_names[hi]} is your strongest day (${(a[hi] * 100).round()}%), ${_names[lo]} your weakest (${(a[lo] * 100).round()}%).'));
    }
    return [for (final x in out..sort((a, b) => b.$1.compareTo(a.$1))) x.$2].take(4).toList();
  }

  static const _names = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  /// The player when they began against the player now. Null before there are four weeks.
  List<({String what, String then, String now, bool better})>? get oldAndNew {
    final l = all.where((d) => d.all > 0).toList();
    if (l.length < 28) return null;
    final a = l.take(14).toList(), b = l.sublist(l.length - 14);
    final out = <({String what, String then, String now, bool better})>[];
    void row(String what, double x, double y, String Function(double) f, {bool less = false}) {
      if (x == 0 && y == 0) return;
      out.add((what: what, then: f(x), now: f(y), better: less ? y < x : y > x));
    }

    double avg(List<DayRecord> d, String k) => _avg([for (final x in d) ?x.n(k)]);
    row('Quests done', _avg(a.map((d) => d.ratio)), _avg(b.map((d) => d.ratio)), (v) => '${(v * 100).round()}%');
    row('Sleep', avg(a, 'sleep'), avg(b, 'sleep'), (v) => '${(v / 60).toStringAsFixed(1)} h');
    row('Screen', avg(a, 'screen'), avg(b, 'screen'), (v) => '${(v / 60).toStringAsFixed(1)} h', less: true);
    row('Steps', avg(a, 'steps'), avg(b, 'steps'), (v) => '${v.round()}');
    row('Phone after midnight', avg(a, 'night'), avg(b, 'night'), (v) => '${v.round()} min', less: true);
    return out;
  }

  /// Back after two or more empty days: a short, kind restart instead of the full list.
  bool get comeback {
    final until = ext['comebackUntil'];
    return until is num && now.millisecondsSinceEpoch < until;
  }

  void startComeback() => ext['comebackUntil'] = now.add(const Duration(days: 2)).millisecondsSinceEpoch;
  void endComeback() => ext.remove('comebackUntil');

  /// For the brain: counted facts, so it never guesses how they are doing.
  String brief() {
    if (last(1).isEmpty) return '';
    final s = state, r = riskyHours;
    return [
      'FOLLOW-THROUGH: ${s.name}${s == PulseState.fresh ? ' (too few days to judge)' : ', week $score/100, last 3 days ${(lately * 100).round()}%, their normal ${(normal * 100).round()}%'}',
      if (signs.isNotEmpty) 'SIGNS: ${signs.join(' ')}',
      if (r.isNotEmpty) 'WEAK HOURS: ${r.map((x) => '${x.hour}:00').join(', ')}',
      if (comeback) 'COMEBACK MODE: they just came back after empty days. Be warm, ask for ONE small thing only.',
    ].join('\n');
  }

  /// The Sunday review, in plain words.
  String week() {
    final l = last(7), before = last(7, skip: 7);
    if (l.isEmpty) return 'There is no week to look at yet.';
    final done = l.fold<int>(0, (a, d) => a + d.done), all = l.fold<int>(0, (a, d) => a + d.all);
    final missed = <String, int>{};
    for (final d in l) {
      for (final t in (d.m['missed'] is List ? d.m['missed'] as List : const [])) {
        missed['$t'] = (missed['$t'] ?? 0) + 1;
      }
    }
    final worst = (missed.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).where((x) => x.value >= 3).firstOrNull;
    final best = l.reduce((a, b) => b.ratio > a.ratio ? b : a);
    final was = before.isEmpty ? null : (100 * _avg(before.map((d) => d.ratio))).round();
    return [
      'Your week: $done of $all quests, $score out of 100${was == null ? '' : ' (last week $was)'}.',
      'Best day: ${_names[best.date.weekday - 1]}, ${best.done} of ${best.all}.',
      if (worst != null) 'Skipped most: "${worst.key}", ${worst.value} times. Make it smaller, move it, or drop it?',
      ...signs,
      if (patterns.isNotEmpty) 'I noticed: ${patterns.first}',
    ].join('\n');
  }
}
