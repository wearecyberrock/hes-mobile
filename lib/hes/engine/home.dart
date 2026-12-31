import 'addons.dart';
import 'engine.dart';
import 'life.dart';
import 'missions.dart';
import 'models.dart';
import 'nudges.dart';
import 'plan.dart';
import 'pulse.dart';

/// What the home page is about right now.
enum HomeFace { wake, leaving, train, focus, bad, slipping, free, night }

/// One thing to do, and how the big button does it.
class HomeAct {
  final String key; // for "not now"
  final String kind; // quest | gym | plan | go | mission | person | rescue | talk | open | rest
  final String button, title, why, arg;
  const HomeAct(this.key, this.kind, this.button, this.title, {this.why = '', this.arg = ''});
}

/// THE CHANGING HOME PAGE. Pure: from the plan, the place, the time and how things go it picks a face, one next thing
/// to do, and what is worth showing. Everything is counted from what HES keeps; nothing here asks an AI, so it works
/// offline and at once.
class HomeNow {
  final HesEngine e;
  final DateTime now;
  HomeNow(this.e, this.now);
  Map<String, dynamic> get x => e.s.ext;
  Plan get plan => Plan(e);
  int get _ms => now.millisecondsSinceEpoch;

  /// The first look at the home page after four in the morning starts the day.
  static void seen(Map<String, dynamic> ext, DateTime now) {
    final day = HesClock.dayKey(now), h = ext['homeDay'];
    if (now.hour >= 4 && !Nudges(ext).quiet(now) && (h is! Map || h['day'] != day)) ext['homeDay'] = {'day': day, 'at': now.millisecondsSinceEpoch};
  }

  bool get _justUp {
    final h = x['homeDay'];
    return now.hour >= 4 && now.hour < 13 && h is Map && h['day'] == HesClock.dayKey(now) && _ms - (h['at'] as num) < 75 * 60000;
  }

  /// {title, to, place, by, at}: written by the trip watcher when a trip with a known length comes up.
  ({String title, String to, String place, DateTime by})? get trip {
    final l = x['leave'];
    if (l is! Map) return null;
    final by = DateTime.fromMillisecondsSinceEpoch((l['by'] as num).toInt());
    if (by.difference(now).inMinutes > 60 || _ms > (l['at'] as num)) return null;
    return (title: '${l['title']}', to: '${l['to']}', place: '${l['place']}', by: by);
  }

  HomeFace get face {
    final k = plan.on ? plan.now.now?.kind : null, p = Pulse(x, now);
    if (trip != null && trip!.by.difference(now).inMinutes <= 45) return HomeFace.leaving;
    if (k == BlockKind.wake) return HomeFace.wake; // their own wake-up time wins over the quiet hours
    if (Nudges(x).quiet(now) || k == BlockKind.sleep) return HomeFace.night;
    if (_justUp) return HomeFace.wake;
    if (k == BlockKind.gym) return HomeFace.train;
    if (k == BlockKind.study || k == BlockKind.make || k == BlockKind.work) return HomeFace.focus;
    if (plan.on && plan.mode == Plan.rescue || p.state == PulseState.down) return HomeFace.bad;
    if (p.state == PulseState.slipping) return HomeFace.slipping;
    return HomeFace.free;
  }

  String get title => switch (face) {
        HomeFace.wake => 'Good morning${_name.isEmpty ? '' : ', $_name'}',
        HomeFace.leaving => trip!.by.isAfter(now) ? 'Leave in ${trip!.by.difference(now).inMinutes + 1} min' : 'Leave now',
        HomeFace.train => 'Training',
        HomeFace.focus => 'Focus',
        HomeFace.bad => 'A small day',
        HomeFace.slipping => 'Back on track',
        HomeFace.night => 'Good night',
        HomeFace.free => now.hour < 12 ? 'Morning' : now.hour < 17 ? 'Afternoon' : 'Evening',
      };
  String get _name => e.s.profile.name.split(' ').first;

  String get line {
    final p = plan;
    switch (face) {
      case HomeFace.leaving:
        return '${trip!.title}. ${trip!.to}, leave by ${Plan.hm(trip!.by.hour * 60 + trip!.by.minute)}.';
      case HomeFace.night:
        final wd = now.hour >= 4 ? now.weekday % 7 + 1 : now.weekday;
        final first = e.s.alarms.where((a) => a.enabled && (a.weekdays.isEmpty || a.weekdays.contains(wd))).map((a) => a.hour * 60 + a.minute).fold<int?>(null, (a, b) => a == null || b < a ? b : a);
        final said = '${Pulse(x, now).all.lastOrNull?.m['tomorrow'] ?? ''}';
        return '${first == null ? 'No alarm for the morning.' : 'Alarm at ${Plan.clock(first)}.'}${said.isEmpty ? '' : ' First thing: $said.'}';
      case HomeFace.bad:
        return 'Only what matters. The rest can wait.';
      case HomeFace.slipping:
        return Pulse(x, now).signs.firstOrNull ?? 'You do less than your normal.';
      default:
        return p.on ? p.nowLine() : _progress;
    }
  }

  String get _progress {
    final d = e.todaysDailies, n = d.where((q) => q.completed).length;
    return d.isEmpty ? 'A free day.' : n == d.length ? 'Everything for today is done.' : '$n of ${d.length} done today.';
  }

  bool _skipped(String key) {
    final until = (x['homeSkip'] as Map?)?[key];
    return until is num && until > _ms;
  }

  static void skip(Map<String, dynamic> ext, String key, DateTime now) {
    final ms = now.millisecondsSinceEpoch, old = (ext['homeSkip'] as Map?) ?? const {};
    ext['homeSkip'] = {for (final s in old.entries) if (s.value is num && (s.value as num) > ms) '${s.key}': s.value, key: ms + 45 * 60000};
  }

  /// The one next thing. "Not now" moves on to the one after it for a while.
  HomeAct get next => _all.where((a) => !_skipped(a.key)).firstOrNull ?? const HomeAct('rest', 'rest', 'TALK TO ME', 'Nothing has to happen now', why: 'Rest, or tell me what is on your mind.');

  Iterable<HomeAct> get _all sync* {
    final f = face, p = plan, n = p.on ? p.now : (now: null, next: null), t = trip;
    if (t != null) yield HomeAct('go:${t.place}', 'go', 'SHOW THE WAY', 'Go to ${t.to}', why: t.title, arg: t.place);
    if (f == HomeFace.night) {
      yield const HomeAct('night', 'talk', 'CLOSE THE DAY', 'Two minutes, then sleep', why: 'What went well, and one thing for tomorrow.', arg: 'Evening talk: ');
      return;
    }
    if (f == HomeFace.slipping) yield const HomeAct('rescue', 'rescue', 'MAKE TODAY SHORT', 'Keep only the few that matter', why: 'A small day done beats a big day skipped.');
    final open = e.todaysDailies.where((q) => !q.completed).toList(), cur = n.now;
    if (cur != null && cur.kind == BlockKind.gym) yield HomeAct('gym', 'gym', 'OPEN MY PROGRAMME', p.titleOf(cur, p.weekday), why: cur.to == null ? '' : 'Until ${Plan.clock(cur.to!)}');
    if (cur != null) {
      final q = open.where((q) => q.id.contains(cur.id) || q.title.toLowerCase() == p.titleOf(cur, p.weekday).toLowerCase()).firstOrNull;
      if (q != null && cur.kind != BlockKind.gym) yield HomeAct('q:${q.id}', 'quest', 'DONE', q.title, why: cur.to == null ? 'Now' : 'Now, until ${Plan.clock(cur.to!)}', arg: q.id);
    }
    final due = LifeBook(x).due(now).firstOrNull;
    if (due != null && f != HomeFace.focus && f != HomeFace.train) yield HomeAct('p:${due.id}${due.kind}', 'person', 'WRITE', due.title, why: due.body, arg: due.id);
    for (final q in open) {
      yield HomeAct('q:${q.id}', 'quest', 'DONE', q.title, why: q.target > 1 ? '${q.progress.round()} of ${q.target.round()} ${q.unit}' : 'Today', arg: q.id);
    }
    final m = Missions(x).all.where((m) => m.status == 'waiting').firstOrNull;
    if (m != null) yield HomeAct('m:${m.id}', 'mission', 'ANSWER', m.question.isEmpty ? '${m.next?['do'] ?? m.goal}' : m.question, why: 'For your mission: ${m.goal}', arg: m.id);
    for (final q in e.s.quests.where((q) => q.kind != QuestKind.daily && !q.completed).take(5)) {
      yield HomeAct('q:${q.id}', 'quest', 'DONE', q.title, why: 'When you have time', arg: q.id);
    }
  }

  /// The three after it, small.
  List<HomeAct> get after {
    final first = next.key, seen = <String>{first};
    return _all.where((a) => a.kind == 'quest' && seen.add(a.key)).take(face == HomeFace.bad || face == HomeFace.night ? 0 : face == HomeFace.focus ? 1 : 3).toList();
  }

  // ── What they open, and when ──

  static void opened(Map<String, dynamic> ext, String pkg, DateTime now) {
    final m = {...((ext['homeApps'] as Map?) ?? const {}).cast<String, dynamic>()}, l = m[pkg] is List ? [...m[pkg] as List] : List<Object?>.filled(48, 0);
    final i = now.hour + (now.weekday > 5 ? 24 : 0);
    l[i] = ((l[i] as num?) ?? 0) + 1;
    m[pkg] = l;
    // Old habits fade: when one gets big, everything is halved.
    ext['homeApps'] = (l[i] as num) > 60 ? {for (final e in m.entries) if (e.value is List) e.key: [for (final v in e.value as List) ((v as num?) ?? 0) ~/ 2]} : m;
  }

  /// The apps for this hour, best first. Shielded apps never are suggested while they should be working.
  List<String> apps({int max = 5}) {
    final m = (x['homeApps'] as Map?) ?? const {}, base = now.weekday > 5 ? 24 : 0, score = <String, double>{};
    for (final a in m.entries.where((a) => a.value is List && (a.value as List).length == 48)) {
      double v(int h) => ((a.value as List)[base + (h + 24) % 24] as num?)?.toDouble() ?? 0;
      final s = v(now.hour) * 3 + v(now.hour - 1) + v(now.hour + 1) * 1.5 + (a.value as List).fold<num>(0, (x, y) => x + ((y as num?) ?? 0)) * .05;
      if (s >= 1) score['${a.key}'] = s;
    }
    final hide = face == HomeFace.focus || face == HomeFace.night || face == HomeFace.wake ? {for (final r in e.s.guardRules) r.packageName} : const <String>{};
    return (score.keys.where((k) => !hide.contains(k)).toList()..sort((a, b) => score[b]!.compareTo(score[a]!))).take(max).toList();
  }

  // ── Add-ons on the home page ──

  /// Add-ons that put something here (`hes.home.set`) or that they pinned: name and a few words.
  List<({String id, String name, String text, String accent})> get tiles {
    if (face == HomeFace.night || face == HomeFace.bad) return const [];
    final t = (x['homeTiles'] as Map?) ?? const {}, out = <({String id, String name, String text, String accent})>[];
    for (final a in e.s.addons) {
      final v = t['${a['id']}'];
      if (v is! Map || v['off'] == true) continue;
      final last = ((a['entries'] as List?) ?? const []).whereType<Map>().lastOrNull;
      final text = '${v['text'] ?? ''}'.isNotEmpty ? '${v['text']}' : last == null ? '' : Addons.describe(a, ((last['v'] as Map?) ?? const {}).cast<String, dynamic>());
      out.add((id: '${a['id']}', name: '${a['name']}', text: text, accent: '${v['accent'] ?? ''}'));
    }
    return out.take(4).toList();
  }

  /// People to keep close: whoever is due first, then who they have not talked to for longest.
  List<Map<String, dynamic>> get people {
    if (face == HomeFace.focus || face == HomeFace.train || face == HomeFace.night) return const [];
    final l = LifeBook(x), due = {for (final d in l.due(now)) d.id};
    return (l.people..sort((a, b) {
          final x = (due.contains(a['id']) ? 0 : 1) - (due.contains(b['id']) ? 0 : 1);
          return x != 0 ? x : ((a['last'] as num?) ?? 0).compareTo((b['last'] as num?) ?? 0);
        }))
        .take(5)
        .toList();
  }
}
