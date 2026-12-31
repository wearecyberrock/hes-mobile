import 'dart:convert';
import 'dart:math';

import 'engine.dart';
import 'models.dart';

/// What a block of the day is for. The name is part of the quest id, so an alarm or a gym log can clear its block.
enum BlockKind { wake, gym, study, make, meal, home, work, rest, review, sleep, other }

BlockKind blockKindFrom(Object? v) => BlockKind.values.firstWhere((k) => k.name == '$v', orElse: () => BlockKind.other);

/// One line of the timetable. It repeats on [days] (1 = Monday) in every mode in [modes]. Blocks without a time are
/// things to keep no matter when the day starts (that is how the things-go-wrong mode works).
class PlanBlock {
  String id;
  String title; // {theme} is replaced with the day's theme
  int? from; // minutes after midnight
  int? to;
  List<int> days;
  List<String> modes;
  StatId stat;
  BlockKind kind;
  bool quest; // becomes one of the day's quests
  bool alarm; // rings when it starts
  PlanBlock({required this.id, required this.title, this.from, this.to, required this.days, required this.modes, this.stat = StatId.DSC, this.kind = BlockKind.other, this.quest = false, this.alarm = false});

  int get minutes => from == null || to == null ? 0 : (to! - from!) % 1440;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (from != null) 'from': Plan.hm(from!),
        if (to != null) 'to': Plan.hm(to!),
        'days': days,
        'modes': modes,
        'stat': stat.name,
        'kind': kind.name,
        if (quest) 'quest': true,
        if (alarm) 'alarm': true,
      };
}

/// The player's own plan: a timetable with modes (normal, school, work, things go wrong, or any others they name), a
/// theme for each day, the skills they are building, their gym programme and a weekly scorecard.
///
/// Nothing in it is built in. It lives in `state.ext['plan']`, is made from [starter] (the player's own hours), from a
/// file someone shared, or by the Core, and every line can be changed. While it is on, the blocks marked as quests are
/// the day's quests, so XP, streaks, the shields and the laptop all follow it. Pure and offline.
class Plan {
  final HesEngine e;
  Plan(this.e);
  HesState get s => e.s;

  static const maxQuests = 5; // a day's quests, as the System rules ask
  static const maxBlocks = 240, maxModes = 6, maxSkills = 60, maxCriteria = 16, maxLogs = 1500;
  static const rescue = 'wrong';
  static const dayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  Map<String, dynamic> get _p => s.ext['plan'] is Map ? (s.ext['plan'] as Map).cast<String, dynamic>() : const {};
  void _put(Map<String, dynamic> v) => s.ext['plan'] = {..._p, ...v};

  /// The plan before the last replacement, so installing a new one can be undone.
  bool get canUndo => s.ext['planBefore'] is Map;
  void undo() {
    if (!canUndo) return;
    final now = _p;
    // The design goes back; what was done since (lifts, scores, steps learned, alarms set) stays.
    s.ext['plan'] = {
      ...(s.ext['planBefore'] as Map).cast<String, dynamic>(),
      for (final k in const ['gymLog', 'scores', 'skills', 'alarmIds']) if (now[k] != null) k: now[k],
    };
    now.isEmpty ? s.ext.remove('planBefore') : s.ext['planBefore'] = now;
    e.reissueToday();
  }

  bool get exists => blocks.isNotEmpty;
  bool get on => exists && _p['on'] != false;
  set on(bool v) => _put({'on': v});
  void remove() {
    s.ext['planBefore'] = _p;
    s.ext.remove('plan');
  }

  // ── Small helpers ──

  static String hm(int m) => '${(m ~/ 60 % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  /// 5:00 am style, for people.
  static String clock(int m) {
    final h = m ~/ 60 % 24, mm = m % 60;
    return '${h % 12 == 0 ? 12 : h % 12}:${mm.toString().padLeft(2, '0')} ${h < 12 ? 'am' : 'pm'}';
  }

  static int? minutesOf(Object? v) {
    final m = RegExp(r'^\s*(\d{1,2}):(\d{2})\s*$').firstMatch('${v ?? ''}');
    if (m == null) return null;
    final h = int.parse(m.group(1)!), mm = int.parse(m.group(2)!);
    return h > 23 || mm > 59 ? null : h * 60 + mm;
  }

  static String _cut(Object? v, int n) {
    final t = '${v ?? ''}'.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= n ? t : t.substring(0, n);
  }

  static String _slug(Object? v) {
    final t = '${v ?? ''}'.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    return t.length <= 24 ? t : t.substring(0, 24);
  }

  static List _list(Object? v) => v is List ? v : const [];
  static Map<String, dynamic> _map(Object? v) => v is Map ? v.map((k, x) => MapEntry('$k', x)) : <String, dynamic>{};
  static List<int> _days(Object? v) => ({for (final d in _list(v)) if (d is num && d >= 1 && d <= 7) d.toInt()}.toList()..sort());

  /// Minutes since the HES day began (04:00), so 1 am sorts after 11 pm.
  static int _since4(int m) => (m - HesClock.dayBoundaryHour * 60) % 1440;

  /// The weekday of the running HES day (before 04:00 it is still yesterday).
  int get weekday => HesClock.dayStart(e.today).weekday;

  // ── Modes ──

  List<({String id, String name})> get modes => [for (final m in _list(_p['modes'])) if (m is Map) (id: '${m['id']}', name: '${m['name']}')];
  String modeName(String id) => modes.where((m) => m.id == id).firstOrNull?.name ?? id;

  // ── Dates: a part of the year with its own usual week (a school term, exams, a summer job) ──

  static const maxSeasons = 12;
  static final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Name, first day, last day (both counted) and the week it runs. Soonest first.
  List<({String name, String from, String to, Map<String, dynamic> week})> get seasons => [
        for (final x in _list(_p['seasons'])) if (x is Map) (name: '${x['name']}', from: '${x['from']}', to: '${x['to']}', week: _map(x['week'])),
      ];

  static List<Map<String, dynamic>> _seasons(Object? raw, Set<String> ids) => ([
        for (final x in _list(raw).take(maxSeasons))
          if (x is Map && _isDate(x['from']) && _isDate(x['to']) && '${x['from']}'.compareTo('${x['to']}') <= 0)
            {
              'name': _cut(x['name'], 40).isEmpty ? 'Term' : _cut(x['name'], 40),
              'from': '${x['from']}',
              'to': '${x['to']}',
              'week': {for (var d = 1; d <= 7; d++) if (ids.contains(_slug(_map(x['week'])['$d']))) '$d': _slug(_map(x['week'])['$d'])},
            },
      ]..sort((a, b) => '${a['from']}'.compareTo('${b['from']}')));

  static bool _isDate(Object? v) {
    final t = '${v ?? ''}', d = _date.hasMatch(t) ? DateTime.tryParse(t) : null;
    return d != null && _key(d) == t; // 2027-02-31 is not a day
  }

  static String _key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// The date a weekday falls on next, today included. The week screen and the alarms look ahead with it.
  String dateOf(int day) {
    final t = HesClock.dayStart(e.today);
    return _key(DateTime(t.year, t.month, t.day + (day - weekday) % 7));
  }

  /// Which season a date is in; when two overlap, the one that began last.
  int _seasonAt(String date) => seasons.lastIndexWhere((x) => x.from.compareTo(date) <= 0 && date.compareTo(x.to) <= 0);

  /// "Semester 2 until 9 April", "Semester 2 starts 18 January", or nothing.
  String get seasonLine {
    String nice(String d) => '${int.parse(d.substring(8))} ${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][int.parse(d.substring(5, 7)) - 1]}';
    final i = _seasonAt(e.today);
    if (i >= 0) return '${seasons[i].name} until ${nice(seasons[i].to)}';
    final next = seasons.where((x) => x.from.compareTo(e.today) > 0).firstOrNull;
    return next == null ? '' : '${next.name} starts ${nice(next.from)}';
  }

  /// Adds a season, or changes the one with the same name. Returns an error, or null.
  String? saveSeason(String name, String from, String to, Map<String, dynamic> week) {
    final made = _seasons([{'name': name, 'from': from, 'to': to, 'week': week}], {for (final m in modes) m.id});
    if (made.isEmpty) return 'Give it a first and a last day, like 2027-01-18.';
    if ((made.first['week'] as Map).isEmpty) return 'Say which mode it runs in.';
    final rest = [for (final x in _list(_p['seasons'])) if (x is Map && _slug(x['name']) != _slug(name)) x];
    if (rest.length >= maxSeasons) return 'That is too many. Remove an old one first.';
    _put({'seasons': [...rest, ...made]..sort((a, b) => '${a['from']}'.compareTo('${b['from']}'))});
    return null;
  }

  bool dropSeason(String name) {
    final all = _list(_p['seasons']), rest = [for (final x in all) if (x is Map && _slug(x['name']) != _slug(name)) x];
    _put({'seasons': rest});
    return rest.length < all.length;
  }

  /// The mode a date will run in: the season it falls in, then the usual week.
  String modeOn(DateTime d) => _modeFor(d.weekday, _key(d));

  /// The mode a weekday normally runs in: the season its next date falls in decides first, then the usual week.
  String defaultMode(int day) => _modeFor(day, dateOf(day));

  String _modeFor(int day, String date) {
    final i = _seasonAt(date);
    for (final v in [if (i >= 0) '${seasons[i].week['$day'] ?? ''}', '${_map(_p['week'])['$day'] ?? ''}']) {
      if (modes.any((m) => m.id == v)) return v;
    }
    return modes.firstOrNull?.id ?? '';
  }

  void setDefaultMode(int day, String mode) {
    if (!modes.any((m) => m.id == mode)) return;
    final i = _seasonAt(dateOf(day));
    if (i < 0) return _put({'week': {..._map(_p['week']), '$day': mode}});
    _put({
      'seasons': [
        for (final (n, x) in seasons.indexed) {'name': x.name, 'from': x.from, 'to': x.to, 'week': {...x.week, if (n == i) '$day': mode}},
      ],
    });
  }

  void renameMode(String id, String name) {
    final n = _cut(name, 24);
    if (n.isEmpty) return;
    _put({'modes': [for (final m in modes) {'id': m.id, 'name': m.id == id ? n : m.name}]});
  }

  /// Today's mode: what the player switched to, or the weekday's own.
  String get mode {
    final t = _map(_p['today']);
    return t['day'] == e.today && modes.any((m) => m.id == t['mode']) ? '${t['mode']}' : defaultMode(weekday);
  }

  /// Finds a mode by id or name ("school", "Things go wrong").
  String? findMode(String text) {
    final t = _slug(text);
    if (t.isEmpty) return null;
    if (const {'rescue', 'bad', 'wrong', 'thingsgowrong', 'thingswentwrong'}.contains(t) && modes.any((m) => m.id == rescue)) return rescue;
    return (modes.where((m) => m.id == t || _slug(m.name) == t).firstOrNull ?? modes.where((m) => _slug(m.name).startsWith(t)).firstOrNull)?.id;
  }

  /// Switches today only. Quests already done or started stay; the untouched ones change to the new mode's.
  void setMode(String id) {
    if (id == mode || !modes.any((m) => m.id == id)) return;
    _put({'today': {'day': e.today, 'mode': id}});
    e.event('quest', 'Today is a ${modeName(id)} day', meta: {'mode': id});
    if (on) e.reissueToday();
  }

  String theme(int day) => '${_map(_p['themes'])['$day'] ?? ''}';
  void setTheme(int day, String v) => _put({'themes': {..._map(_p['themes']), '$day': _cut(v, 40)}});

  // ── Blocks ──

  List<PlanBlock> get blocks => [for (final b in _list(_p['blocks'])) if (b is Map) _block(b)];

  static PlanBlock _block(Map b) => PlanBlock(
        id: '${b['id']}',
        title: '${b['title']}',
        from: minutesOf(b['from']),
        to: minutesOf(b['to']),
        days: _days(b['days']),
        modes: [for (final m in _list(b['modes'])) '$m'],
        stat: statFrom(b['stat']),
        kind: blockKindFrom(b['kind']),
        quest: b['quest'] == true,
        alarm: b['alarm'] == true,
      );

  void _saveBlocks(List<PlanBlock> l) => _put({'blocks': [for (final b in l.take(maxBlocks)) b.toJson()]});

  String newId() {
    final taken = {for (final b in blocks) b.id};
    var n = blocks.length + 1;
    while (taken.contains('b$n')) {
      n++;
    }
    return 'b$n';
  }

  /// Adds a block, or replaces the one with the same id.
  String? save(PlanBlock b) {
    b.title = _cut(b.title, 160);
    if (b.title.isEmpty) return 'Say what this block is for.';
    if (b.days.isEmpty || b.modes.isEmpty) return 'Pick at least one day and one mode.';
    if (b.to != null && b.from == null) return 'Give it a start time too.';
    final l = blocks;
    final i = l.indexWhere((x) => x.id == b.id);
    if (i < 0 && l.length >= maxBlocks) return 'The timetable is full.';
    i < 0 ? l.add(b) : l[i] = b;
    _saveBlocks(l);
    return null;
  }

  void drop(String id) => _saveBlocks(blocks.where((b) => b.id != id).toList());

  String titleOf(PlanBlock b, int day) => b.title.replaceAll('{theme}', theme(day).isEmpty ? 'today\'s main job' : theme(day));

  /// One day in one mode, in the order it happens; blocks without a time keep the order they were written in.
  List<PlanBlock> day(int day, String mode) {
    final l = blocks.where((b) => b.days.contains(day) && b.modes.contains(mode)).toList();
    final at = {for (final (i, b) in l.indexed) b.id: b.from == null ? i / 1000 : _since4(b.from!) + 1.0};
    return l..sort((a, b) => at[a.id]!.compareTo(at[b.id]!));
  }

  List<PlanBlock> get todayBlocks => day(weekday, mode);

  /// What the player should be doing now, and what comes after it.
  ({PlanBlock? now, PlanBlock? next}) get now {
    final t = e.clock.now(), m = _since4(t.hour * 60 + t.minute);
    PlanBlock? cur, next;
    for (final b in todayBlocks.where((b) => b.from != null)) {
      final from = _since4(b.from!);
      if (from > m) {
        next ??= b;
      } else if (b.to == null || m < _since4(b.to!) || _since4(b.to!) <= from) {
        cur = b;
      } else {
        cur = null; // a block with an end has passed since an open-ended one began
      }
    }
    return (now: cur, next: next);
  }

  String nowLine() {
    if (!on) return 'You have no plan yet. Open System → Plan to make one.';
    final n = now;
    if (n.now == null && n.next == null) {
      final open = e.todaysDailies.where((q) => !q.completed).map((q) => q.title).take(3).join('; ');
      return '${modeName(mode)} day. ${open.isEmpty ? 'Everything is done. Rest.' : 'Still to do, at any time: $open.'}';
    }
    final next = n.next == null ? '' : ' Next, ${clock(n.next!.from!)}: ${titleOf(n.next!, weekday)}.';
    return n.now == null ? 'Free time.$next' : 'Now: ${titleOf(n.now!, weekday)}${n.now!.to == null ? '' : ', until ${clock(n.now!.to!)}'}.$next';
  }

  /// The day's quests from the plan (at most [maxQuests]), in the shape the engine issues. Null when the plan is off or
  /// has none for today: the usual daily quests are used then.
  List<DailyTemplate>? templates() {
    if (!on) return null;
    final l = todayBlocks.where((b) => b.quest).take(maxQuests).toList();
    if (l.isEmpty) return null;
    return [
      for (final b in l)
        DailyTemplate(
          id: 'p-${b.kind.name}-${b.id}',
          title: _cut(titleOf(b, weekday), 120),
          stat: b.stat,
          target: 1,
          unit: 'done',
          xp: (20 + b.minutes / 6).round().clamp(20, 60),
          coins: (10 + b.minutes / 12).round().clamp(10, 30),
        ),
    ];
  }

  /// The alarms the plan asks for: one per time and name, on the weekdays whose normal mode has that block.
  List<({int minute, String label, List<int> days, bool wake})> alarms() {
    final out = <String, ({int minute, String label, List<int> days, bool wake})>{};
    for (var d = 1; d <= 7; d++) {
      for (final b in day(d, defaultMode(d)).where((b) => b.alarm && b.from != null)) {
        final wake = b.kind == BlockKind.wake;
        final label = wake ? 'Wake up' : _cut(b.title.replaceAll('{theme}', '').replaceAll(RegExp(r'\s+([,.:])'), r'$1'), 60);
        final k = '${b.from}|$wake';
        out[k] = (minute: b.from!, label: out[k]?.label ?? label, days: [...?out[k]?.days, d], wake: wake);
      }
    }
    return out.values.toList()..sort((a, b) => a.minute.compareTo(b.minute));
  }

  /// Puts the plan's alarms in place of the ones it set before. Alarms the player made themselves are left alone.
  /// Returns the ids that no longer ring (the phone has to cancel those too).
  List<String> syncAlarms() {
    final old = {for (final x in _list(_p['alarmIds'])) '$x'};
    s.alarms.removeWhere((a) => old.contains(a.id));
    final ids = [
      if (on)
        for (final a in alarms()) e.addAlarm(a.minute ~/ 60, a.minute % 60, weekdays: a.days, label: a.label, wakeQuest: a.wake).id,
    ];
    if (exists) _put({'alarmIds': ids, 'alarmWeek': _alarmWeek});
    return old.toList();
  }

  String get _alarmWeek => [for (var d = 1; d <= 7; d++) defaultMode(d)].join(',');

  /// A season began or ended since the alarms were set, so they ring for the wrong week.
  bool get alarmsStale => on && alarmsOn && _p['alarmWeek'] != _alarmWeek;

  List<String> clearAlarms() {
    final old = [for (final x in _list(_p['alarmIds'])) '$x'];
    s.alarms.removeWhere((a) => old.contains(a.id));
    if (exists) _put({'alarmIds': <String>[]});
    return old;
  }

  Set<String> get alarmIds => {for (final x in _list(_p['alarmIds'])) '$x'};
  bool get alarmsOn => s.alarms.any((a) => _list(_p['alarmIds']).contains(a.id));

  // ── Skills ──

  /// What the plan adds to a skill: its group, its share of the study time, the steps in order and what to make.
  /// Name, stat, level and rust stay in `state.skills`.
  Map<String, dynamic> skillPlan(String skillId) => _map(_map(_p['skills'])[skillId]);

  void setSkillPlan(String skillId, Map<String, dynamic> v) => _put({'skills': {..._map(_p['skills']), skillId: _skillPlan(v)}});

  void dropSkill(String skillId) {
    s.skills.removeWhere((k) => k.id == skillId);
    _put({'skills': _map(_p['skills'])..remove(skillId)});
  }

  static Map<String, dynamic> _skillPlan(Map v) => {
        'group': _cut(v['group'], 40),
        'share': (v['share'] is num ? (v['share'] as num).toDouble() : 0.0).clamp(0, 100),
        'steps': [for (final x in _list(v['steps']).take(20)) if (_cut(x, 100).isNotEmpty) _cut(x, 100)],
        'done': (v['done'] is num ? (v['done'] as num).toInt() : 0).clamp(0, 20),
        'make': _cut(v['make'], 200),
        'why': _cut(v['why'], 200),
      };

  /// The skill groups in the order they were added, biggest share first inside each.
  Map<String, List<Skill>> get skillGroups {
    final out = <String, List<Skill>>{};
    for (final k in s.skills) {
      final g = '${skillPlan(k.id)['group'] ?? ''}';
      (out[g.isEmpty ? 'Other skills' : g] ??= []).add(k);
    }
    double share(Skill k) => (skillPlan(k.id)['share'] as num?)?.toDouble() ?? 0;
    for (final l in out.values) {
      l.sort((a, b) => share(b).compareTo(share(a)));
    }
    return out;
  }

  /// The step being learned now, or null when every step is done (or none are set).
  String? nextStep(String skillId) {
    final p = skillPlan(skillId), steps = _list(p['steps']), i = (p['done'] as num?)?.toInt() ?? 0;
    return i < steps.length ? '${steps[i]}' : null;
  }

  /// Marks the current step learned; counts as practice.
  List<SystemNotice> finishStep(String skillId) {
    final p = skillPlan(skillId);
    if (nextStep(skillId) == null) return const [];
    setSkillPlan(skillId, {...p, 'done': ((p['done'] as num?)?.toInt() ?? 0) + 1});
    return e.practiceSkill(skillId);
  }

  // ── Gym ──

  static ({String name, List<Map<String, dynamic>> items}) _gymDay(Map m) => (
        name: _cut(m['name'], 40),
        items: [
          for (final x in _list(m['items']).take(20))
            if (x is Map && _cut(x['name'], 60).isNotEmpty)
              {
                'name': _cut(x['name'], 60),
                'sets': (x['sets'] is num ? (x['sets'] as num).toInt() : 3).clamp(1, 12),
                'low': (x['low'] is num ? (x['low'] as num).toInt() : 8).clamp(1, 100),
                'high': (x['high'] is num ? (x['high'] as num).toInt() : 12).clamp(1, 100),
              },
        ]
      );

  ({String name, List<Map<String, dynamic>> items})? gymDay(int day) {
    final m = _map(_p['gym'])['$day'];
    if (m is! Map) return null;
    final g = _gymDay(m);
    return g.items.isEmpty && g.name.isEmpty ? null : g;
  }

  void setGymDay(int day, String name, List<Map<String, dynamic>> items) {
    final g = _gymDay({'name': name, 'items': items});
    final all = _map(_p['gym']);
    g.name.isEmpty && g.items.isEmpty ? all.remove('$day') : all['$day'] = {'name': g.name, 'items': g.items};
    _put({'gym': all});
  }

  List<Map<String, dynamic>> get gymLog => [for (final x in _list(_p['gymLog'])) if (x is Map) x.cast<String, dynamic>()];

  Map<String, dynamic>? lastLift(String exercise, {bool beforeToday = false}) =>
      gymLog.reversed.where((x) => '${x['ex']}'.toLowerCase() == exercise.toLowerCase() && (!beforeToday || x['day'] != e.today)).firstOrNull;

  /// Saves one exercise ([reps] per set). Logging the same exercise again the same day replaces it.
  void logLift(String exercise, double kg, List<int> reps) {
    final ex = _cut(exercise, 60), r = [for (final x in reps.take(12)) x.clamp(0, 200)];
    if (ex.isEmpty || r.isEmpty) return;
    final l = gymLog..removeWhere((x) => x['day'] == e.today && '${x['ex']}'.toLowerCase() == ex.toLowerCase());
    l.add({'day': e.today, 'ex': ex, 'kg': kg.clamp(0, 1000), 'reps': r});
    _put({'gymLog': l.length > maxLogs ? l.sublist(l.length - maxLogs) : l});
  }

  /// What to do this time, from last time: add a little weight once every set reached the top of the range.
  String advice(Map<String, dynamic> item) {
    final low = item['low'] as int, high = item['high'] as int, sets = item['sets'] as int;
    final last = lastLift('${item['name']}', beforeToday: true);
    if (last == null) return '$sets sets of $low to $high. Start light and learn the form.';
    final reps = [for (final r in _list(last['reps'])) if (r is num) r.toInt()], kg = (last['kg'] as num?)?.toDouble() ?? 0;
    final w = kg == 0 ? 'bodyweight' : '${_kg(kg)} kg';
    if (reps.length >= sets && reps.every((r) => r >= high)) {
      return kg == 0 ? 'All sets hit $high. Make it harder: slower, or add weight.' : 'All sets hit $high. Go up to ${_kg(kg + 2.5)} kg.';
    }
    return 'Last time $w × ${reps.join(', ')}. Beat it by one rep.';
  }

  static String _kg(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  /// The session is over: clears today's gym block, or logs a workout when there is none.
  List<SystemNotice> finishGym() {
    final done = gymLog.where((x) => x['day'] == e.today).length;
    if (done == 0) return const [];
    final q = e.todaysDailies.where((q) => !q.completed && q.id.startsWith('p-gym-')).firstOrNull;
    if (q != null) return e.completeQuest(q.id);
    final said = _map(_p['gymDone'])['day'] == e.today || e.todaysDailies.any((q) => q.completed && q.id.startsWith('p-gym-'));
    if (said) return const [];
    _put({'gymDone': {'day': e.today}});
    return e.logActivity('Gym: $done exercise${done == 1 ? '' : 's'}', StatId.STR, xp: 40, coins: 20);
  }

  // ── Scorecard ──

  /// The Monday that starts the running week.
  String get week => weekOf(HesClock.dayStart(e.today));
  static String weekOf(DateTime d) => HesClock.dayKey(DateTime(d.year, d.month, d.day - (d.weekday - 1), 12));

  List<({String id, String text})> get criteria => [for (final c in _list(_p['criteria'])) if (c is Map) (id: '${c['id']}', text: '${c['text']}')];

  void setCriteria(List<String> texts) {
    final old = {for (final c in criteria) c.text: c.id};
    var n = 0;
    final used = {...old.values};
    String fresh() {
      while (!used.add('c${++n}')) {}
      return 'c$n';
    }

    _put({
      'criteria': [
        for (final t in {for (final x in texts) _cut(x, 160)}.where((t) => t.isNotEmpty).take(maxCriteria)) {'id': old[t] ?? fresh(), 'text': t},
      ],
    });
  }

  bool? score(String weekKey, String id) => _map(_map(_p['scores'])[weekKey])[id] as bool?;

  void setScore(String weekKey, String id, bool? v) {
    final all = _map(_p['scores']);
    final w = _map(all[weekKey]);
    v == null ? w.remove(id) : w[id] = v;
    all[weekKey] = w;
    final keep = (all.keys.toList()..sort()).reversed.take(60).toSet();
    _put({'scores': {for (final k in all.keys) if (keep.contains(k)) k: all[k]}});
  }

  /// Rows failed two weeks running: the plan should change there, not the player try harder.
  List<String> get failing {
    final d = HesClock.dayStart(week);
    final before = weekOf(DateTime(d.year, d.month, d.day - 7, 12)), older = weekOf(DateTime(d.year, d.month, d.day - 14, 12));
    return [
      for (final c in criteria)
        if ((score(week, c.id) == false && score(before, c.id) == false) || (score(week, c.id) == null && score(before, c.id) == false && score(older, c.id) == false)) c.text,
    ];
  }

  // ── Sharing: files in and out ──

  /// A plan file for someone else: the design only, never logs, scores or the days done.
  Map<String, dynamic> shareable() => {
        'hes': 'plan',
        'version': 1,
        'modes': [for (final m in modes) {'id': m.id, 'name': m.name}],
        'week': _map(_p['week']),
        if (seasons.isNotEmpty) 'seasons': _list(_p['seasons']),
        'themes': _map(_p['themes']),
        'blocks': [for (final b in blocks) b.toJson()],
        'skills': [for (final k in s.skills) {'name': k.name, 'stat': k.stat.name, ...(skillPlan(k.id)..remove('done'))}],
        'gym': _map(_p['gym']),
        'criteria': [for (final c in criteria) c.text],
      };

  /// The copy both HES apps keep in the shared Drive folder: the design, and the mode today was switched to.
  Map<String, dynamic> shared() => {
        ...shareable(),
        if (_map(_p['today'])['day'] == e.today) 'today': {'day': e.today, 'mode': mode},
      };

  /// Puts the shared copy in place, with the mode another device switched today to. Returns an error, or null.
  String? importShared(Map raw) {
    final err = importMap(raw);
    final t = _map(raw['today']), m = findMode('${t['mode'] ?? ''}');
    if (err == null && t['day'] == e.today && m != null) setMode(m);
    return err;
  }

  String exportText() => const JsonEncoder.withIndent('  ').convert(shareable());

  /// Checks a plan file and puts it in place of the timetable, themes, gym programme and scorecard. Skills are added to
  /// the ones already there (same name = updated, its level kept). Gym logs and scores stay. Nothing in the file is
  /// trusted: every value is checked and cut to size, and a file that is not a plan changes nothing. Returns an error, or null.
  String? importText(String text) {
    Object? raw;
    try {
      raw = jsonDecode(text.trim());
    } catch (_) {
      return 'That is not a plan file.';
    }
    return raw is Map ? importMap(raw) : 'That is not a plan file.';
  }

  String? importMap(Map raw) {
    final modes = <Map<String, String>>[];
    for (final m in _list(raw['modes']).take(maxModes)) {
      if (m is! Map) continue;
      final id = _slug(m['id'] ?? m['name']), name = _cut(m['name'], 24);
      if (id.isNotEmpty && name.isNotEmpty && modes.every((x) => x['id'] != id)) modes.add({'id': id, 'name': name});
    }
    if (modes.isEmpty) return 'That plan has no modes.';
    final ids = {for (final m in modes) m['id']!};
    final out = <PlanBlock>[];
    for (final b in _list(raw['blocks']).take(maxBlocks)) {
      if (b is! Map) continue;
      final p = _block(b);
      p
        ..id = 'b${out.length + 1}'
        ..title = _cut(b['title'], 160)
        ..modes = p.modes.map(_slug).where(ids.contains).toSet().toList();
      if (p.from == null) p.to = null;
      if (p.title.isNotEmpty && p.days.isNotEmpty && p.modes.isNotEmpty) out.add(p);
    }
    if (out.isEmpty) return 'That plan has no blocks.';
    if (exists) s.ext['planBefore'] = jsonDecode(jsonEncode(_p));
    final week = _map(raw['week']), themes = _map(raw['themes']), gym = _map(raw['gym']);
    _put({
      'on': true,
      'modes': modes,
      'week': {for (var d = 1; d <= 7; d++) '$d': ids.contains(_slug(week['$d'])) ? _slug(week['$d']) : modes.first['id']},
      'seasons': _seasons(raw['seasons'], ids),
      'themes': {for (var d = 1; d <= 7; d++) if (_cut(themes['$d'], 40).isNotEmpty) '$d': _cut(themes['$d'], 40)},
      'blocks': [for (final b in out) b.toJson()],
      'gym': {
        for (var d = 1; d <= 7; d++)
          if (gym['$d'] is Map) '$d': {'name': _gymDay(gym['$d'] as Map).name, 'items': _gymDay(gym['$d'] as Map).items},
      },
      'today': <String, dynamic>{},
    });
    setCriteria([for (final c in _list(raw['criteria'])) c is Map ? '${c['text'] ?? ''}' : '$c']);
    for (final k in _list(raw['skills']).take(maxSkills)) {
      if (k is! Map) continue;
      final name = _cut(k['name'], 48);
      if (name.isEmpty) continue;
      final had = s.skills.where((x) => x.name.toLowerCase() == name.toLowerCase()).firstOrNull;
      if (had == null && s.skills.length >= maxSkills) continue;
      final skill = had ?? e.addSkill(name, statFrom(k['stat'], StatId.INT));
      setSkillPlan(skill.id, {for (final x in k.entries) '${x.key}': x.value, 'done': skillPlan(skill.id)['done'] ?? 0});
    }
    e.event('system', 'Plan installed: ${out.length} blocks, ${modes.length} modes');
    e.reissueToday();
    return null;
  }

  /// The timetable as a table a spreadsheet opens and prints.
  String csv() {
    String c(Object? v) => '"${'${v ?? ''}'.replaceAll('"', '""')}"';
    final b = StringBuffer('Day,Mode,From,To,What,Stat,Quest\n');
    for (var d = 1; d <= 7; d++) {
      for (final m in modes) {
        for (final x in day(d, m.id)) {
          b.writeln([dayNames[d - 1], m.name, x.from == null ? '' : hm(x.from!), x.to == null ? '' : hm(x.to!), titleOf(x, d), x.stat.name, x.quest ? 'yes' : ''].map(c).join(','));
        }
      }
    }
    return b.toString();
  }

  /// A few lines for the brain.
  String brief({bool compact = false}) {
    if (!on) return '';
    final b = StringBuffer('PLAN: today runs in ${modeName(mode)} mode${theme(weekday).isEmpty ? '' : ', theme: ${theme(weekday)}'}. ${nowLine()}\n');
    if (compact) return b.toString();
    b.writeln('PLAN MODES: ${modes.map((m) => m.name).join(', ')} · THEMES: ${[for (var d = 1; d <= 7; d++) if (theme(d).isNotEmpty) '${dayNames[d - 1].substring(0, 3)} ${theme(d)}'].join(', ')}');
    b.writeln('TIMETABLE TODAY: ${todayBlocks.map((x) => '${x.from == null ? '' : '${hm(x.from!)} '}${titleOf(x, weekday)}').join(' · ')}');
    final g = gymDay(weekday);
    if (g != null) b.writeln('GYM TODAY: ${g.name}: ${g.items.map((x) => x['name']).join(', ')}');
    final learning = [for (final k in s.skills) if (nextStep(k.id) != null) '${k.name}: ${nextStep(k.id)}'].take(8);
    if (learning.isNotEmpty) b.writeln('LEARNING NOW: ${learning.join(' · ')}');
    if (failing.isNotEmpty) b.writeln('FAILED TWO WEEKS RUNNING (change the plan there): ${failing.join(' · ')}');
    return b.toString();
  }

  // ── The starter ──

  /// A first timetable from the player's own hours: four modes, one wake time and one bedtime for every day, body and
  /// study before anything else, and a things-go-wrong mode with no clock in it. Every line is theirs to change.
  static Map<String, dynamic> starter({
    int wake = 6 * 60,
    int bed = 22 * 60,
    int schoolFrom = 9 * 60,
    int schoolTo = 16 * 60,
    int workFrom = 9 * 60,
    int workTo = 17 * 60,
    int travel = 45,
  }) {
    wake = wake.clamp(4 * 60, 9 * 60);
    bed = bed.clamp(20 * 60, 23 * 60 + 45);
    schoolFrom = max(schoolFrom, wake + 60);
    workFrom = max(workFrom, wake + 60);
    schoolTo = schoolTo.clamp(schoolFrom + 60, bed - 120);
    workTo = workTo.clamp(workFrom + 60, bed - 120);
    const week = [1, 2, 3, 4, 5], all = [1, 2, 3, 4, 5, 6, 7];
    const every = ['normal', 'school', 'work'];
    final out = <Map<String, dynamic>>[];
    void add(String title, int? from, int? to, List<int> days, List<String> modes, StatId stat, BlockKind kind, {bool quest = false, bool alarm = false}) {
      if (from != null && to != null && to <= from) return; // no room for it in these hours
      out.add(PlanBlock(id: 'b${out.length + 1}', title: title, from: from, to: to, days: days, modes: modes, stat: stat, kind: kind, quest: quest, alarm: alarm).toJson());
    }

    add('Wake up, water, wash face', wake, wake + 15, all, every, StatId.VIT, BlockKind.wake, quest: true, alarm: true);

    // Normal weekdays: body, then learn, then make.
    final ready = wake + 90, start = wake + 150, lunch = max(start + 120, 12 * 60 + 45), reset = max(lunch + 45 + 120, 17 * 60);
    add('Train', wake + 15, ready, week, ['normal'], StatId.STR, BlockKind.gym, quest: true);
    add('Shower, breakfast, get ready', ready, start, week, ['normal'], StatId.CHA, BlockKind.meal);
    add('Learn {theme}: get it taught, then practise it alone', start, lunch, week, ['normal'], StatId.INT, BlockKind.study, quest: true, alarm: true);
    add('Lunch, away from the screen', lunch, lunch + 45, week, ['normal'], StatId.VIT, BlockKind.meal);
    add('Make something with {theme}, then rebuild a part from memory', lunch + 45, reset, week, ['normal'], StatId.INT, BlockKind.make, quest: true);
    add('Walk, tidy, reset', reset, reset + 60, week, ['normal'], StatId.DSC, BlockKind.home);

    // School and work weekdays: train or study early, the day itself, then one block of your own.
    for (final (mode, from, to, name) in [('school', schoolFrom, schoolTo, 'SCHOOL'), ('work', workFrom, workTo, 'WORK')]) {
      final leave = from - travel, home = min(to + travel, bed - 40);
      add('Train', wake + 15, min(wake + 60, leave - 30), week, [mode], StatId.STR, BlockKind.gym, quest: true);
      add('Breakfast, get ready, pack food', max(wake + 15, min(wake + 60, leave - 30)), leave, week, [mode], StatId.VIT, BlockKind.meal);
      add('Travel: flashcards', leave, from, week, [mode], StatId.INT, BlockKind.other);
      add(name, from, to, week, [mode], mode == 'school' ? StatId.INT : StatId.WIS, BlockKind.work);
      add('Travel home, reset', to, home, week, [mode], StatId.DSC, BlockKind.home);
      final study = max(home + 60, bed - 150);
      add('Eat, wash up', home, min(study, bed - 40), week, [mode], StatId.VIT, BlockKind.meal);
      add(mode == 'school' ? 'Redo today\'s classes from memory' : 'Your own work: {theme}', study, bed - 40, week, [mode], StatId.INT, BlockKind.study, quest: true);
    }

    add('Cook, eat, wash up', reset + 60, max(reset + 120, bed - 120), week, ['normal'], StatId.VIT, BlockKind.meal);
    add('Review the day from memory', max(reset + 120, bed - 120), bed - 40, week, ['normal'], StatId.INT, BlockKind.review);

    // The weekend is the same in every mode.
    add('Home jobs and laundry', start, 12 * 60, [6], every, StatId.DSC, BlockKind.home, quest: true);
    add('Your own project, for fun', 13 * 60, 17 * 60, [6], every, StatId.CHA, BlockKind.make, quest: true);
    add('Off: friends, games, music', 18 * 60, bed - 15, [6], every, StatId.CHA, BlockKind.rest);
    add('Family, faith or rest', start, 13 * 60, [7], every, StatId.VIT, BlockKind.rest);
    add('Business, money and errands', 14 * 60, 17 * 60, [7], every, StatId.WIS, BlockKind.work, quest: true);
    add('Score the week, then set one goal for the next', bed - 90, bed - 40, [7], every, StatId.WIS, BlockKind.review, quest: true);

    add('Mistake notebook; write tomorrow\'s first task', bed - 40, bed - 20, week, every, StatId.WIS, BlockKind.review, quest: true);
    add('Skin care, phone away', bed - 15, bed, all, every, StatId.CHA, BlockKind.sleep, alarm: true);
    add('Sleep', bed, null, all, every, StatId.VIT, BlockKind.sleep);

    add('Whenever you wake: water, wash, brush teeth', null, null, all, [rescue], StatId.VIT, BlockKind.wake);
    add('Write one task you can still finish, and finish it', null, null, all, [rescue], StatId.DSC, BlockKind.other, quest: true);
    add('Eat a real meal', null, null, all, [rescue], StatId.VIT, BlockKind.meal, quest: true);
    add('Deal with what went wrong', null, null, all, [rescue], StatId.WIS, BlockKind.other);
    add('10 minutes: write what happened and tomorrow\'s first task', null, null, all, [rescue], StatId.WIS, BlockKind.review, quest: true);
    add('Bed as close to ${clock(bed)} as you can; restart at ${clock(wake)}', null, null, all, [rescue], StatId.VIT, BlockKind.sleep);

    Map<String, dynamic> g(String name, List<String> l) => {'name': name, 'items': [for (final x in l) {'name': x, 'sets': 3, 'low': 8, 'high': 12}]};
    return {
      'modes': [
        {'id': 'normal', 'name': 'Normal'},
        {'id': 'school', 'name': 'School'},
        {'id': 'work', 'name': 'Work'},
        {'id': rescue, 'name': 'Things go wrong'},
      ],
      'week': {for (final d in all) '$d': 'normal'},
      'blocks': out,
      'gym': {
        '1': g('Upper body', ['Push-ups or bench press', 'Row', 'Shoulder press', 'Pulldown or pull-ups']),
        '2': g('Lower body', ['Squat', 'Romanian deadlift', 'Lunge', 'Calf raise']),
        '4': g('Upper body', ['Incline press', 'Pull-ups or pulldown', 'Side raise', 'Curl']),
        '5': g('Lower body', ['Deadlift', 'Split squat', 'Hip thrust', 'Hanging knee raise']),
      },
      'criteria': [
        'In bed on time and up on time, 6 nights of 7',
        'Did the focused study I planned',
        'Trained on every gym day',
        'Explained each day\'s main idea without notes',
        'Finished something other people can see',
        'Took a real rest',
      ],
    };
  }
}
