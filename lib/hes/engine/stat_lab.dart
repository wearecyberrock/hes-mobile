import 'dart:math';

import 'engine.dart';
import 'models.dart';
import 'pulse.dart';

/// A test with a number at the end. [norm] turns the number into 0 to 100.
class StatTest {
  final String id, name, how, unit;
  final StatId stat;
  final String kind; // number | timer | digits | sums | gonogo | questions | data
  final double Function(double v) norm;
  final List<String> questions;
  const StatTest(this.id, this.stat, this.name, this.how, this.unit, this.kind, this.norm, {this.questions = const []});
}

/// THE STAT LAB: stats that can be explained. Tests give measured numbers; HES puts new points where the last two weeks
/// of real events say they belong, and keeps the reason for each one (`state.ext['statLog']`).
class StatLab {
  final HesEngine e;
  StatLab(this.e);
  HesState get s => e.s;

  /// Straight line between known points.
  static double Function(double) _line(List<(double, double)> p) => (v) {
        if (v <= p.first.$1) return p.first.$2;
        for (var i = 1; i < p.length; i++) {
          if (v <= p[i].$1) return p[i - 1].$2 + (v - p[i - 1].$1) / (p[i].$1 - p[i - 1].$1) * (p[i].$2 - p[i - 1].$2);
        }
        return p.last.$2;
      };

  static final tests = <StatTest>[
    StatTest('pushups', StatId.STR, 'Push-ups', 'As many good push-ups as you can in one go. Type the number. I trust you.', 'push-ups', 'number', _line([(0, 0), (10, 20), (20, 40), (35, 60), (50, 78), (75, 95), (100, 100)])),
    StatTest('plank', StatId.STR, 'Plank', 'Hold a plank. Tap stop when you drop.', 'seconds', 'timer', _line([(0, 0), (30, 20), (60, 40), (120, 65), (180, 82), (300, 100)])),
    StatTest('rest', StatId.VIT, 'Resting heart', 'Sit still for 2 minutes, then count your heartbeats for a full minute (or read your watch).', 'beats a minute', 'number', _line([(40, 100), (50, 92), (60, 75), (70, 55), (80, 35), (95, 12), (120, 0)])),
    StatTest('sleep', StatId.VIT, 'Sleep, last 14 nights', 'Measured by your phone. Nothing to do.', 'hours a night', 'data', _line([(4, 0), (5.5, 30), (6.5, 55), (7.5, 90), (8, 100), (9.5, 85)])),
    StatTest('digits', StatId.INT, 'Number memory', 'Digits show for a moment. Type them back. It gets longer until you miss twice.', 'digits', 'digits', _line([(3, 5), (5, 30), (7, 60), (9, 85), (12, 100)])),
    StatTest('sums', StatId.INT, 'Quick sums', 'Solve as many as you can in 60 seconds.', 'right answers', 'sums', _line([(0, 0), (8, 30), (15, 55), (25, 80), (40, 100)])),
    StatTest('money', StatId.WIS, 'Money and choices', 'Five honest answers.', 'points', 'questions', _line([(0, 0), (20, 100)]),
        questions: ['I know what I spent this week', 'I saved or set money aside this month', 'I think before big choices and write them down', 'I check back on choices I made', 'I have a plan for my next 3 months']),
    StatTest('people', StatId.CHA, 'People', 'Five honest answers about the last 7 days.', 'points', 'questions', _line([(0, 0), (20, 100)]),
        questions: ['I started talks with people I do not know well', 'I kept in touch with people who matter', 'I asked for something I wanted', 'I listened more than I talked', 'I spoke in front of others or posted my own work']),
    StatTest('gonogo', StatId.DSC, 'Self-control', 'Tap on green. Do not tap on red. 40 rounds.', 'percent', 'gonogo', _line([(50, 0), (75, 30), (88, 60), (95, 82), (100, 100)])),
    StatTest('follow', StatId.DSC, 'Follow-through, last 14 days', 'Measured from your quests. Nothing to do.', 'percent', 'data', _line([(0, 0), (100, 100)])),
  ];

  static StatTest? find(String id) => tests.where((t) => t.id == id).firstOrNull;

  Map<String, dynamic> get _done => s.ext['statTests'] is Map ? (s.ext['statTests'] as Map).cast<String, dynamic>() : {};
  List<Map<String, dynamic>> history(String id) => [for (final x in (_done[id] is List ? _done[id] as List : const [])) if (x is Map) x.cast<String, dynamic>()];
  List<Map<String, dynamic>> get log => [for (final x in (s.ext['statLog'] is List ? s.ext['statLog'] as List : const [])) if (x is Map) x.cast<String, dynamic>()];

  static const again = Duration(days: 7);
  static const maxMove = 6.0;

  /// The value of a test the phone measures by itself, or null when there are too few days.
  double? measured(String id) {
    final p = Pulse(s.ext, e.clock.now());
    if (id == 'follow') {
      final l = p.last(14);
      return l.length < 7 ? null : 100 * l.map((d) => d.ratio).reduce((a, b) => a + b) / l.length;
    }
    if (id == 'sleep') {
      final l = [for (final d in p.last(14)) ?d.n('sleep')];
      return l.length < 5 ? null : l.reduce((a, b) => a + b) / l.length / 60;
    }
    return null;
  }

  /// Saves a result and moves the stat toward what was measured: 40% of the way, at most [maxMove], once a week per test.
  String record(String id, double value) {
    final t = find(id);
    if (t == null || !value.isFinite || value < 0) return 'That is not a result I can use.';
    final now = e.clock.now(), h = history(id), score = t.norm(value).clamp(0, 100).toDouble();
    final last = h.lastOrNull, soon = last != null && now.millisecondsSinceEpoch - (last['at'] as num) < again.inMilliseconds;
    final before = last == null ? '' : ' Last time: ${_n((last['v'] as num).toDouble())}.';
    s.ext['statTests'] = {..._done, id: [...h, {'v': value, 'score': score.round(), 'at': now.millisecondsSinceEpoch}].reversed.take(30).toList().reversed.toList()};
    final said = '${t.name}: ${_n(value)} ${t.unit}, ${score.round()} out of 100.$before';
    if (soon) return '$said Saved. It can move your ${t.stat.name} again a week after the last test.';
    final was = s.stats[t.stat] ?? 10, move = ((score - was) * 0.4).clamp(-maxMove, maxMove);
    _set(t.stat, was + move, 'Test "${t.name}": ${_n(value)} ${t.unit} (${score.round()}/100)', say: 'test "${t.name}"');
    return '$said ${t.stat.name} ${was.toStringAsFixed(1)} → ${s.stats[t.stat]!.toStringAsFixed(1)}.';
  }

  static String _n(double v) => v % 1 == 0 ? '${v.toInt()}' : v.toStringAsFixed(1);

  /// [say] is what the event log gets. Events are synced, so a body measurement never goes in there.
  void _set(StatId st, double to, String why, {int ap = 0, String? say}) {
    final was = s.stats[st] ?? 10;
    s.stats[st] = (to.clamp(1, 100) * 100).round() / 100;
    final l = [...log, {'stat': st.name, 'from': was, 'to': s.stats[st], 'why': why, 'ap': ap, 'at': e.clock.now().millisecondsSinceEpoch}];
    s.ext['statLog'] = l.length > 100 ? l.sublist(l.length - 100) : l;
    e.event('level', '${st.name} ${was.toStringAsFixed(1)} → ${s.stats[st]!.toStringAsFixed(1)}: ${say ?? why}', stat: st);
  }

  // ── HES puts the points in ──

  bool get auto => s.ext['statAuto'] != false;
  set auto(bool v) => s.ext['statAuto'] = v;

  /// How much each stat was really trained in the last 14 days, from logged events.
  Map<StatId, ({int times, String what})> evidence() {
    final from = e.clock.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch;
    final n = <StatId, int>{}, what = <StatId, Map<String, int>>{};
    for (final x in s.events) {
      if (x.at < from || x.stat == null || x.kind == 'level' || x.kind == 'penalty') continue;
      n[x.stat!] = (n[x.stat!] ?? 0) + 1;
      final t = x.summary.replaceFirst(RegExp(r'^[^:]{0,20}: '), '').replaceAll(RegExp(r'\s*\(.*'), '').trim();
      (what[x.stat!] ??= {})[t] = (what[x.stat!]![t] ?? 0) + 1;
    }
    return {
      for (final k in n.keys) k: (times: n[k]!, what: (what[k]!.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(2).map((x) => x.value > 1 ? '${x.key} ×${x.value}' : x.key).join(', ')),
    };
  }

  /// Gives out the waiting points by what was trained most, shared fairly. Returns what it did, one line a stat.
  List<String> allocate() {
    final ev = evidence();
    if (s.ap <= 0 || ev.isEmpty) return const [];
    final total = ev.values.fold<int>(0, (a, x) => a + x.times), points = s.ap;
    final given = <StatId, int>{};
    for (var i = 0; i < points; i++) {
      // the stat furthest behind its share gets the next one
      final next = ev.keys.reduce((a, b) => ev[b]!.times / total * (i + 1) - (given[b] ?? 0) > ev[a]!.times / total * (i + 1) - (given[a] ?? 0) ? b : a);
      given[next] = (given[next] ?? 0) + 1;
    }
    s.ap = 0;
    return [
      for (final g in given.entries)
        () {
          final why = '${ev[g.key]!.times} times in 2 weeks: ${ev[g.key]!.what}';
          _set(g.key, (s.stats[g.key] ?? 10) + g.value, why, ap: g.value);
          return '${g.key.name} +${g.value}: $why';
        }(),
    ];
  }

  /// Takes the newest change back (points return to the pool).
  String undo() {
    final l = log;
    if (l.isEmpty) return 'Nothing to take back.';
    final x = l.removeLast(), st = StatId.values.byName('${x['stat']}');
    s.stats[st] = max(1, (s.stats[st] ?? 10) - ((x['to'] as num) - (x['from'] as num))).toDouble();
    s.ap += (x['ap'] as num?)?.toInt() ?? 0;
    s.ext['statLog'] = l;
    return 'Taken back: ${st.name} is ${s.stats[st]!.toStringAsFixed(1)} again.';
  }
}
