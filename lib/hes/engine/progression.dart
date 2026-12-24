import 'dart:math';

import 'engine.dart';
import 'models.dart';
import 'real_class.dart';

/// One milestone the System watches for. [title] is also granted as a wearable title when [grants] is set.
class Milestone {
  final String id;
  final String name;
  final String desc;
  final String? grants;
  final int ap;
  final bool Function(HesEngine e, Map<String, int> tally) reached;
  const Milestone(this.id, this.name, this.desc, this.reached, {this.grants, this.ap = 1});
}

/// The continuous identity system: achievements earned from what the player does, titles that come with them,
/// a class that evolves with the stats (until the player names one), and the player's own profile changes
/// ("change my class to Shadow Monarch", "call me Shak", "update my profile: I run a YouTube channel").
///
/// Everything here is deterministic and offline. The Core's `profile` / `achievement` actions and the Game Master's
/// `achievement` move go through [applyProfile] and [awardCustom], which cap lengths and counts.
class Progression {
  final HesEngine e;
  Progression(this.e);
  HesState get s => e.s;

  static const customPerDay = 3;
  static const classFromLevel = 5;

  static const statClass = {
    StatId.STR: 'Vanguard',
    StatId.VIT: 'Warden',
    StatId.INT: 'Scholar',
    StatId.WIS: 'Strategist',
    StatId.CHA: 'Envoy',
    StatId.DSC: 'Ascetic',
  };
  static const statTitle = {
    StatId.STR: 'Titan',
    StatId.VIT: 'Ironblood',
    StatId.INT: 'Sage',
    StatId.WIS: 'Tycoon Mind',
    StatId.CHA: 'Magnetic',
    StatId.DSC: 'Unshakable',
  };

  /// What the player did, counted as it happens (`s.ext['tally']`): log, quest, meal, plus perfect days.
  Map<String, int> get tally {
    final raw = s.ext['tally'];
    if (raw is Map) return raw.map((k, v) => MapEntry('$k', v is num ? v.toInt() : 0));
    // First run on an older save: seed from the event log so long-time players are not reset to zero.
    final t = <String, int>{};
    for (final ev in s.events) {
      if (const {'log', 'quest', 'meal'}.contains(ev.kind)) t[ev.kind] = (t[ev.kind] ?? 0) + 1;
    }
    s.ext['tally'] = t;
    return t;
  }

  void count(String kind, [int by = 1]) {
    final t = tally;
    t[kind] = (t[kind] ?? 0) + by;
    s.ext['tally'] = t;
  }

  static final List<Milestone> milestones = [
    Milestone('first-log', 'First Step', 'Logged your first activity.', (e, t) => (t['log'] ?? 0) >= 1),
    Milestone('first-clear', 'First Clear', 'Cleared your first quest.', (e, t) => (t['quest'] ?? 0) >= 1),
    for (final n in [10, 50, 100, 250, 500, 1000])
      Milestone('quests-$n', '$n Quests Cleared', 'Cleared $n quests.', (e, t) => (t['quest'] ?? 0) >= n,
          grants: const {100: 'Quest Hunter', 500: 'Raid Veteran', 1000: 'Thousand-Quest Monarch'}[n], ap: n >= 100 ? 2 : 1),
    for (final n in [10, 100, 500])
      Milestone('logs-$n', '$n Logs', 'Logged $n activities.', (e, t) => (t['log'] ?? 0) >= n, grants: n == 500 ? 'Chronicler' : null),
    for (final n in [30, 200])
      Milestone('meals-$n', '$n Meals Tracked', 'Tracked $n meals.', (e, t) => (t['meal'] ?? 0) >= n, grants: n == 200 ? 'Fuel Master' : null),
    Milestone('perfect-day', 'Perfect Day', 'Cleared every daily quest in one day.', (e, t) => (t['perfect'] ?? 0) >= 1),
    for (final n in [3, 7, 14, 30, 60, 100])
      Milestone('streak-$n', '$n-Day Streak', 'Cleared every daily $n days in a row.', (e, t) => e.s.bestStreak >= n, ap: 0),
    for (final n in [5, 10, 20, 30, 50, 75, 100])
      Milestone('level-$n', 'Level $n', 'Reached level $n.', (e, t) => e.level.level >= n,
          grants: const {10: 'Seasoned', 20: 'Veteran', 30: 'Elite', 50: 'Transcendent', 100: 'Monarch Candidate'}[n], ap: n >= 20 ? 2 : 1),
    for (final (_, g) in rankLadder.skip(1))
      Milestone('rank-$g', '$g-Rank', 'Your overall rank reached $g.', (e, t) => _rankAtLeast(e.rank, g), grants: '$g-Rank Hunter', ap: 2),
    for (final st in StatId.values)
      for (final n in [25, 50])
        Milestone('stat-${st.name}-$n', '${st.name} $n', '${st.label} reached $n.', (e, t) => (e.s.stats[st] ?? 0) >= n,
            grants: n == 50 ? statTitle[st] : null),
    Milestone('first-app', 'Architect', 'HES built your first app or tracker.', (e, t) => e.s.addons.isNotEmpty),
  ];

  static int _rankIndex(String g) {
    final i = rankLadder.indexWhere((r) => r.$2 == g);
    return i < 0 ? rankLadder.length : i;
  }

  static bool _rankAtLeast(String now, String want) => _rankIndex(now) >= _rankIndex(want);

  /// One the player removed counts as had, so it does not come straight back.
  bool has(String id) => s.profile.achievements.any((a) => a['id'] == id) || ((s.ext['achievementsGone'] as List?) ?? const []).contains(id);

  /// Checks every milestone and the class; returns the popups for anything new. Cheap: call after any change.
  List<SystemNotice> check() {
    final out = <SystemNotice>[];
    final t = tally;
    for (final m in milestones) {
      if (has(m.id) || !m.reached(e, t)) continue;
      out.addAll(_award(m.id, m.name, m.desc, grants: m.grants, ap: m.ap, source: 'system'));
    }
    out.addAll(evolveClass());
    return out;
  }

  List<SystemNotice> _award(String id, String name, String desc, {String? grants, int ap = 1, String source = 'system'}) {
    s.profile.achievements.add({'id': id, 'title': name, 'desc': desc, 'at': e.clock.now().millisecondsSinceEpoch, 'source': source});
    if (s.profile.achievements.length > 400) s.profile.achievements.removeRange(0, s.profile.achievements.length - 400);
    s.ap += ap;
    e.event('level', 'Achievement: $name${ap > 0 ? ' (+$ap AP)' : ''}', meta: {'achievement': id});
    final out = [SystemNotice('SYSTEM // ACHIEVEMENT', name.toUpperCase(), '$desc${ap > 0 ? ' +$ap AP.' : ''}', NoticeLevel.gold)];
    if (grants != null) out.addAll(grantTitle(grants, why: desc));
    return out;
  }

  /// Adds a title; wears it unless the player pinned the one they wear.
  List<SystemNotice> grantTitle(String title, {String why = '', bool wear = false}) {
    final t = _cut(title, 32);
    if (t.isEmpty) return const [];
    final isNew = !s.profile.titles.contains(t);
    if (isNew) s.profile.titles.add(t);
    final wears = wear || !s.profile.titlePinned || s.profile.activeTitle.isEmpty;
    if (wears) s.profile.activeTitle = t;
    if (!isNew && !wears) return const [];
    e.event('level', 'Title: [$t]${why.isEmpty ? '' : ' — $why'}', meta: {'title': t});
    return [SystemNotice('SYSTEM // TITLE', 'TITLE ACQUIRED: $t', why.isEmpty ? 'A new title.' : why, NoticeLevel.gold)];
  }

  /// The player's class. With an aim it is the real-world one ("doctor" → Doctor), and the subclass is the second aim or
  /// how far along they are. Without an aim the stats choose: the top stat names it, the second is the subclass, and the
  /// level adds a tier.
  (String, String) suggestedClass() {
    final real = RealClass.of(s.profile.aim);
    if (real != null) return (real.$1.name, real.$2?.name ?? RealClass.stage(e.level.level));
    final ranked = StatId.values.toList()..sort((a, b) => (s.stats[b] ?? 0).compareTo(s.stats[a] ?? 0));
    final lv = e.level.level;
    final tier = lv >= 60 ? 'Grand ' : lv >= 30 ? 'High ' : '';
    return ('$tier${statClass[ranked[0]]}', statClass[ranked[1]]!);
  }

  /// Re-reads the class at each new level while it is automatic (from level [classFromLevel]).
  List<SystemNotice> evolveClass({bool force = false}) {
    if (!s.profile.classAuto) return const [];
    final lv = e.level.level;
    final byAim = RealClass.of(s.profile.aim) != null;
    if (lv < classFromLevel && !force && !byAim) return const [];
    if (!force && (s.ext['classLevel'] as num?)?.toInt() == lv) return const [];
    s.ext['classLevel'] = lv;
    final (main, sub) = suggestedClass();
    if (main == s.profile.mainClass && sub == s.profile.subclass) return const [];
    final was = s.profile.mainClass;
    s.profile
      ..mainClass = main
      ..subclass = sub;
    e.event('level', 'Class: $was → $main / $sub (from your ${byAim ? 'aim' : 'stats'})', meta: {'class': main});
    return [SystemNotice('SYSTEM // CLASS CHANGE', main.toUpperCase(), byAim ? 'Your aim in real life is your class. ${RealClass.of(s.profile.aim)!.$2 == null ? 'You are at $sub stage.' : 'Second class: $sub.'}' : 'Subclass: $sub. Your strongest stats chose it.', NoticeLevel.gold)];
  }

  /// A milestone the Core or the Game Master noticed (a first client, a 10 km run): at most [customPerDay] a day.
  /// Returns null when refused, with the reason in [refusal].
  String? refusal;
  List<SystemNotice>? awardCustom(String title, String desc, {String source = 'core'}) {
    final name = _cut(title, 40);
    if (name.isEmpty) {
      refusal = 'an achievement needs a title';
      return null;
    }
    if (s.profile.achievements.any((a) => '${a['title']}'.toLowerCase() == name.toLowerCase())) {
      refusal = '"$name" is already earned';
      return null;
    }
    final today = e.today;
    final todays = s.profile.achievements.where((a) => a['source'] != 'system' && HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch((a['at'] as num).toInt())) == today).length;
    if (todays >= customPerDay) {
      refusal = 'already $customPerDay achievements given today';
      return null;
    }
    final id = 'custom-${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')}';
    return _award(id, name, _cut(desc, 160).isEmpty ? 'Earned.' : _cut(desc, 160), ap: 1, source: source);
  }

  /// The player's own profile change, asked for in chat. Keys (all optional): name, aim (the class comes from it), class (or main),
  /// subclass (or sub), title, remove_title, bio, paths, why. `"class": "auto"` hands the class back to the aim or the stats.
  ({List<SystemNotice> notices, List<String> done}) applyProfile(Map<String, dynamic> a) {
    final notices = <SystemNotice>[];
    final done = <String>[];
    String arg(List<String> keys) {
      for (final k in keys) {
        final v = a[k];
        if (v != null && '$v'.trim().isNotEmpty) return '$v'.trim();
      }
      return '';
    }

    final why = _cut(arg(['why']), 160);
    final name = _cut(arg(['name']), 32);
    if (name.isNotEmpty && name != s.profile.name) {
      s.profile.name = name;
      done.add('Name: $name');
    }
    final aim = _cut(arg(['aim']), 80);
    if (aim.isNotEmpty) {
      s.profile.aim = aim.toLowerCase() == 'none' ? '' : aim;
      s.profile.classAuto = true;
      s.ext.remove('classLevel');
      notices.addAll(evolveClass(force: true));
      done.add(s.profile.aim.isEmpty ? 'Aim cleared' : 'Aim: $aim · class ${s.profile.mainClass} / ${s.profile.subclass}');
    }
    final main = _cut(arg(['class', 'main', 'mainClass']), 32);
    final sub = _cut(arg(['subclass', 'sub']), 32);
    if (main.toLowerCase() == 'auto') {
      s.profile.classAuto = true;
      s.ext.remove('classLevel');
      notices.addAll(evolveClass(force: true));
      done.add('Class: ${s.profile.mainClass} (follows your ${s.profile.aim.isEmpty ? 'stats' : 'aim'})');
    } else if (main.isNotEmpty || sub.isNotEmpty) {
      final was = s.profile.mainClass;
      if (main.isNotEmpty) s.profile.mainClass = main;
      if (sub.isNotEmpty || main.isNotEmpty) s.profile.subclass = sub.toLowerCase() == 'none' ? '' : sub;
      s.profile.classAuto = false;
      e.event('level', 'Class: $was → ${s.profile.mainClass}${s.profile.subclass.isEmpty ? '' : ' / ${s.profile.subclass}'}${why.isEmpty ? '' : ' — $why'}', meta: {'class': s.profile.mainClass, 'by': 'player'});
      notices.add(SystemNotice('SYSTEM // CLASS CHANGE', s.profile.mainClass.toUpperCase(),
          '${s.profile.subclass.isEmpty ? '' : 'Subclass: ${s.profile.subclass}. '}${why.isEmpty ? 'Class set.' : why}', NoticeLevel.gold));
      done.add('Class: ${s.profile.mainClass}${s.profile.subclass.isEmpty ? '' : ' / ${s.profile.subclass}'}');
    }
    final title = _cut(arg(['title']), 32);
    if (title.isNotEmpty) {
      s.profile.titlePinned = true;
      notices.addAll(grantTitle(title, why: why, wear: true));
      done.add('Title: [$title]');
    }
    final drop = _cut(arg(['remove_title']), 32);
    if (drop.isNotEmpty && s.profile.titles.remove(drop)) {
      if (s.profile.activeTitle == drop) s.profile.activeTitle = s.profile.titles.isEmpty ? '' : s.profile.titles.last;
      done.add('Removed title [$drop]');
    }
    final bio = _cut(arg(['bio', 'about']), 600);
    if (bio.isNotEmpty) {
      s.profile.bio = bio;
      done.add('Profile updated');
    }
    final paths = a['paths'];
    if (paths is List && paths.isNotEmpty) {
      final picked = <MaxPath>{
        for (final p in paths)
          ...MaxPath.values.where((m) => m.name == '$p'.toLowerCase() || m.label.toLowerCase() == '$p'.toLowerCase() || '${p}max' == m.name),
      }.toList();
      if (picked.isNotEmpty) {
        s.profile.paths = picked;
        done.add('Paths: ${picked.map((p) => p.label).join(', ')}');
      }
    }
    if (done.isNotEmpty) e.event('system', 'Profile: ${done.join(' · ')}', meta: {'profile': true});
    return (notices: notices, done: done);
  }

  /// Earned achievements, newest first, for screens and the brain.
  List<Map<String, dynamic>> get recent => s.profile.achievements.reversed.toList();

  /// One line for the brain.
  String brief() {
    final p = s.profile;
    final last = recent.take(5).map((a) => a['title']).join(', ');
    return 'PROFILE: ${p.name} · class ${p.mainClass}${p.subclass.isEmpty ? '' : ' / ${p.subclass}'}${p.classAuto ? ' (auto: follows the ${p.aim.isEmpty ? 'stats' : 'aim'})' : ''}${p.aim.isEmpty ? '' : ' · aims to be: ${p.aim}'} · '
        'title [${p.activeTitle}] · ${p.achievements.length} achievements${last.isEmpty ? '' : ' (latest: $last)'}'
        '${p.bio.isEmpty ? '' : '\nABOUT THE PLAYER: ${p.bio}'}\n';
  }

  static String _cut(String v, int n) {
    final t = v.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= n ? t : t.substring(0, max(0, n));
  }
}
