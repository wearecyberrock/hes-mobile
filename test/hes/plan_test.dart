import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/game_master.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/plan.dart';
import 'package:hes/hes/engine/progression.dart';
import 'package:hes/hes/engine/real_class.dart';
import 'package:hes/hes/sync/plan_share.dart';
import 'package:hes/hes/sync/snapshot.dart';
import 'package:hes/hes/ui/plan_view.dart' show parseExercise;
import 'package:hes/hes/wahgwan/laptop_shield.dart';

void main() {
  late FixedClock clock;
  late HesEngine e;
  late Plan p;

  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 21, 9, 30)); // a Monday
    e = HesEngine(HesEngine.newPlayer(paths: [MaxPath.mindmax], clock: clock), clock: clock);
    e.rollover();
    p = Plan(e);
  });

  void install([Map<String, dynamic>? raw]) => expect(p.importMap(raw ?? Plan.starter()), isNull);
  List<String> dailies() => [for (final q in e.todaysDailies) q.id];

  group('the starter timetable', () {
    test('fits every set of hours: no overlaps, 3 to 5 quests, in every mode and day', () {
      for (final (wake, bed, from, to, travel) in [(300, 1260, 540, 960, 60), (360, 1320, 540, 1020, 45), (420, 1380, 480, 900, 0), (540, 1425, 600, 1080, 30), (240, 1200, 420, 1020, 120)]) {
        install(Plan.starter(wake: wake, bed: bed, schoolFrom: from, schoolTo: to, workFrom: from, workTo: to, travel: travel));
        for (var d = 1; d <= 7; d++) {
          for (final m in p.modes) {
            final l = p.day(d, m.id), why = 'day $d ${m.name}, wake ${Plan.hm(wake)}, bed ${Plan.hm(bed)}, travel $travel: ${l.map((b) => '${b.from == null ? '' : Plan.hm(b.from!)}-${b.to == null ? '' : Plan.hm(b.to!)} ${b.title}').join(' | ')}';
            expect(l, isNotEmpty, reason: why);
            final timed = l.where((b) => b.from != null).toList();
            for (var i = 1; i < timed.length; i++) {
              if (timed[i - 1].to != null) expect(timed[i - 1].to! <= timed[i].from!, isTrue, reason: why);
            }
            final quests = l.where((b) => b.quest).length;
            expect(quests, inInclusiveRange(3, Plan.maxQuests), reason: why);
          }
        }
      }
    });

    test('things go wrong has no clock in it', () {
      install();
      for (var d = 1; d <= 7; d++) {
        expect(p.day(d, Plan.rescue).every((b) => b.from == null), isTrue);
      }
    });
  });

  group('the day follows the plan', () {
    test('its quest blocks replace the usual dailies; without a plan nothing changes', () {
      final usual = dailies();
      expect(usual.every((id) => !id.startsWith('p-')), isTrue);
      install();
      expect(dailies().every((id) => id.startsWith('p-')), isTrue);
      expect(dailies(), hasLength(5));
      p.on = false;
      e.reissueToday();
      expect(dailies(), usual);
    });

    test('a daily the player asked for stays next to the plan', () {
      install();
      e.s.dailies.add(DailyTemplate(id: 'd-ai-1', title: 'Drink water', stat: StatId.VIT));
      e.reissueToday();
      expect(dailies(), contains('d-ai-1-2026-12-21'));
    });

    test('switching mode keeps what is done and swaps the rest, for today only', () {
      install();
      final wake = dailies().firstWhere((id) => id.startsWith('p-wake-'));
      e.completeQuest(wake);
      p.setMode(Plan.rescue);
      expect(e.todaysDailies.firstWhere((q) => q.id == wake).completed, isTrue);
      expect(e.todaysDailies.where((q) => !q.completed), hasLength(3));
      clock.t = DateTime(2026, 12, 22, 9);
      e.rollover();
      expect(p.mode, 'normal');
      expect(dailies(), hasLength(5));
    });

    test('now and next follow the clock, also after midnight', () {
      install();
      expect(p.now.now!.kind, BlockKind.study);
      expect(p.nowLine(), startsWith('Now: Learn'));
      clock.t = DateTime(2026, 12, 22, 1); // still Monday night for HES
      expect(p.weekday, 1);
      expect(p.now.now!.title, 'Sleep');
    });

    test('the wake alarm clears the wake block, and the plan only replaces its own alarms', () {
      install();
      final mine = e.addAlarm(7, 15, label: 'Mine');
      expect(p.syncAlarms(), isEmpty);
      final wake = e.s.alarms.firstWhere((a) => a.wakeQuest && a.id != mine.id);
      expect([wake.hour, wake.minute, ...wake.weekdays], [6, 0, 1, 2, 3, 4, 5, 6, 7]);
      e.alarmDismissed(wake.id, lateBy: const Duration(minutes: 1));
      expect(e.todaysDailies.firstWhere((q) => q.id.startsWith('p-wake-')).completed, isTrue);
      final n = e.s.alarms.length;
      expect(p.syncAlarms(), hasLength(n - 1));
      expect(e.s.alarms, hasLength(n));
      p.clearAlarms();
      expect(e.s.alarms.single.id, mine.id);
    });
  });

  group('it is the player\'s own', () {
    test('any modes and names work, and a theme fills the title', () {
      install({
        'modes': [{'id': 'shift', 'name': 'Night shift'}, {'name': 'Kids home'}],
        'week': {'1': 'kidshome'},
        'themes': {'1': 'anatomy'},
        'blocks': [
          {'title': 'Study {theme}', 'from': '20:00', 'to': '21:00', 'days': [1], 'modes': ['kidshome'], 'stat': 'INT', 'kind': 'study', 'quest': true},
        ],
      });
      expect(p.mode, 'kidshome');
      expect(e.todaysDailies.single.title, 'Study anatomy');
      expect(p.findMode('night shift'), 'shift');
      p.renameMode('shift', 'Ward nights');
      expect(p.modeName('shift'), 'Ward nights');
    });

    test('a block can be added, changed and removed', () {
      install();
      final b = PlanBlock(id: p.newId(), title: 'Piano', from: 1200, to: 1230, days: [1], modes: ['normal']);
      expect(p.save(b), isNull);
      expect(p.save(b..title = 'Violin'), isNull);
      expect(p.blocks.where((x) => x.id == b.id).single.title, 'Violin');
      p.drop(b.id);
      expect(p.blocks.any((x) => x.id == b.id), isFalse);
      expect(p.save(PlanBlock(id: 'x', title: ' ', days: [1], modes: ['normal'])), isNotNull);
    });

    test('a shared plan carries the design, not the logs, and comes in checked', () {
      install();
      p.logLift('Squat', 40, [12, 12, 12]);
      p.setScore(p.week, p.criteria.first.id, true);
      final k = e.addSkill('Anatomy', StatId.INT);
      p.setSkillPlan(k.id, {'group': 'Medicine', 'share': 40, 'steps': ['Bones', 'Muscles']});
      p.finishStep(k.id);
      final text = p.exportText();
      expect(text, isNot(contains('gymLog')));
      expect(text, isNot(contains('scores')));

      final other = Plan(HesEngine(HesEngine.newPlayer(clock: clock), clock: clock));
      expect(other.importText(text), isNull);
      expect(other.blocks.length, p.blocks.length);
      expect(other.nextStep(other.s.skills.single.id), 'Bones'); // their own start, not mine

      final before = jsonEncode(other.shareable());
      for (final bad in ['hello', '[]', '{}', '{"modes":[{"name":"A"}],"blocks":[]}', '{"modes":[{"name":"A"}],"blocks":[{"title":"x","days":[9],"modes":["a"]}]}', '{"modes":"x","blocks":7}']) {
        expect(other.importText(bad), isNotNull, reason: bad);
      }
      expect(jsonEncode(other.shareable()), before);
      expect(
          other.importText(jsonEncode({
            'modes': [{'name': 'A'}],
            'blocks': [{'title': 'x' * 9000, 'from': '25:99', 'days': [1, 'two', 1], 'modes': ['a', 'ghost']}],
            'week': 5, 'themes': [], 'gym': {'1': {'items': [{'name': 'Squat', 'sets': 9999}]}}, 'skills': 'no', 'criteria': {'a': 1},
          })),
          isNull);
      expect(other.blocks.single.title.length, 160);
      expect([other.blocks.single.from, ...other.blocks.single.modes, ...other.blocks.single.days], [null, 'a', 1]);
      expect(other.gymDay(1)!.items.single['sets'], 12);
    });

    test('a new plan can be undone, keeping the lifts logged since', () {
      install();
      final blocks = p.blocks.length;
      install({'modes': [{'name': 'Only'}], 'blocks': [{'title': 'One thing', 'days': [1], 'modes': ['only'], 'quest': true}]});
      p.logLift('Row', 30, [10, 10, 10]);
      p.undo();
      expect(p.blocks.length, blocks);
      expect(p.lastLift('row')!['kg'], 30);
    });

    test('it survives a save and load', () {
      install();
      p.setMode('school');
      final back = HesState.fromJson((jsonDecode(jsonEncode(e.s.toJson())) as Map).cast<String, dynamic>());
      final q = Plan(HesEngine(back, clock: clock));
      expect(q.mode, 'school');
      expect(q.exportText(), p.exportText());
    });
  });

  group('gym', () {
    test('weight goes up only after every set reached the top', () {
      install();
      final squat = {'name': 'Squat', 'sets': 3, 'low': 8, 'high': 12};
      expect(p.advice(squat), contains('Start light'));
      p.logLift('Squat', 40, [12, 12, 12]);
      clock.t = DateTime(2026, 12, 28, 9);
      expect(p.advice(squat), contains('42.5 kg'));
      p.logLift('Squat', 42.5, [12, 10, 9]);
      clock.t = DateTime(2027, 1, 4, 9);
      expect(p.advice(squat), contains('Beat it by one rep'));
    });

    test('finishing the session clears the gym quest once', () {
      install();
      expect(p.finishGym(), isEmpty); // nothing logged
      p.logLift('Squat', 40, [12]);
      expect(p.finishGym(), isNotEmpty);
      expect(e.todaysDailies.firstWhere((q) => q.id.startsWith('p-gym-')).completed, isTrue);
      expect(p.finishGym(), isEmpty);
    });

    test('exercise lines', () {
      expect(parseExercise('Squat, 3x8-12'), {'name': 'Squat', 'sets': 3, 'low': 8, 'high': 12});
      expect(parseExercise('Plank 4 x 30'), {'name': 'Plank', 'sets': 4, 'low': 30, 'high': 30});
      expect(parseExercise('Lunge'), {'name': 'Lunge', 'sets': 3, 'low': 8, 'high': 12});
    });
  });

  test('a line failed two weeks running is named', () {
    install();
    final c = p.criteria.first;
    p.setScore('2026-12-14', c.id, false);
    expect(p.failing, isEmpty);
    p.setScore(p.week, c.id, false);
    expect(p.failing, [c.text]);
  });

  group('the class is the player\'s real-life aim', () {
    test('aims map to real work', () {
      for (final (aim, name) in [
        ('doctor', 'Doctor'), ('I want to be a doctor', 'Doctor'), ('to become a nurse', 'Nurse'), ('medicine', 'Doctor'), ('cybersecurity', 'Cybersecurity Engineer'),
        ('a professional footballer', 'Athlete'), ('my goal is to be an electrician', 'Electrician'), ('marine archaeologist', 'Marine Archaeologist'), ('study law', 'Lawyer'), ('a barber', 'Stylist'),
      ]) {
        expect(RealClass.of(aim)!.$1.name, name, reason: aim);
      }
      final two = RealClass.of('cybersecurity and art')!;
      expect((two.$1.name, two.$2!.name), ('Cybersecurity Engineer', 'Artist'));
      expect(RealClass.of('  '), isNull);
    });

    test('setting an aim gives the class at level 1, levels raise the stage, the Game Master cannot change it', () {
      final r = Progression(e).applyProfile({'aim': 'doctor'});
      expect((e.s.profile.mainClass, e.s.profile.subclass), ('Doctor', 'Novice'));
      expect(r.notices.single.body, contains('Novice'));
      e.gain(kind: 'log', summary: 'big day', xp: 100000);
      expect(e.s.profile.mainClass, 'Doctor');
      expect(e.s.profile.subclass, isNot('Novice'));
      expect(GameMaster(e).apply([const BrainAction('class', {'main': 'Night Owl', 'why': 'late'})]).refused.single, contains('aim'));
      Progression(e).applyProfile({'class': 'Shadow Monarch'}); // their own choice still wins
      expect(e.s.profile.mainClass, 'Shadow Monarch');
      Progression(e).applyProfile({'class': 'auto'});
      expect(e.s.profile.mainClass, 'Doctor');
    });
  });

  test('plain commands work offline', () {
    Map<String, dynamic>? plan(String t) {
      final a = InstantParser.parse(t)?.actions.firstOrNull;
      return a?.type == 'plan' ? a!.args : null;
    }

    expect(plan('school mode'), {'do': 'mode', 'mode': 'school'});
    expect(plan('Today is a work day'), {'do': 'mode', 'mode': 'work'});
    expect(plan('things went wrong'), {'do': 'mode', 'mode': 'wrong'});
    expect(plan('I overslept'), {'do': 'mode', 'mode': 'wrong'});
    expect(plan('switch my plan to night shift'), {'do': 'mode', 'mode': 'night shift'});
    expect(plan('what should I do now?'), {'do': 'now'});
    expect(plan('undo my plan'), {'do': 'undo'});
    expect(plan('bench press 40kg 12 10 9'), {'do': 'lift', 'exercise': 'Bench press', 'kg': 40.0, 'reps': [12, 10, 9]});
    final aim = InstantParser.parse('I want to be a doctor')!.actions.single;
    expect((aim.type, RealClass.of(aim.str('aim'))!.$1.name), ('profile', 'Doctor'));
    for (final t in ['I want to be happy', 'silent mode', 'how was your day', 'my goal is to lose 5 kg']) {
      expect(plan(t), isNull, reason: t);
      expect(InstantParser.parse(t)?.actions.any((a) => a.type == 'profile') ?? false, isFalse, reason: t);
    }
  });

  group('sharing with the desktop', () {
    test('the snapshot has the plan and a timetable to print', () {
      expect(HesSnapshot.build(e, since: 0).files.keys, isNot(contains('plan.json')));
      install();
      final f = HesSnapshot.build(e, since: 0).files;
      final j = jsonDecode(utf8.decode(f['plan.json']!)) as Map;
      expect((j['today'] as Map)['mode'], 'Normal');
      final csv = utf8.decode(f['timetable.csv']!).trim().split('\n');
      expect(csv.first, 'Day,Mode,From,To,What,Stat,Quest');
      expect(csv.length, greaterThan(100));
      expect(utf8.decode(f['journal.md']!), contains('## Plan'));
    });

    test('plan quests go to the laptop, and one ticked there is done here', () {
      install();
      final shield = LaptopShield(e);
      final sent = shield.toSend(const {});
      final out = Platform.environment['HES_PAYLOAD_OUT']; // lets the desktop's own guard code read the same request
      if (out != null) File(out).writeAsStringSync(jsonEncode(sent));
      final ids = [for (final q in sent['quests'] as List) (q as Map)['id']];
      expect(ids.where((id) => '$id'.startsWith('p-')), hasLength(5));
      shield.take({'done': [ids.first], 'events': [], 'at': 1});
      expect(e.s.quests.firstWhere((q) => q.id == ids.first).completed, isTrue);
    });
  });

  group('dates and the shared copy', () {
    const term = {'name': 'Semester 2', 'from': '2027-01-18', 'to': '2027-04-09', 'week': {'1': 'school', '2': 'school', '3': 'school', '4': 'school', '5': 'school'}};
    setUp(() => install({...Plan.starter(), 'week': {for (var d = 1; d <= 7; d++) '$d': 'normal'}, 'seasons': [term]}));

    test('the mode changes by itself on the first day and after the last', () {
      for (final (day, mode) in [(DateTime(2027, 1, 15, 9), 'normal'), (DateTime(2027, 1, 18, 3), 'normal'), (DateTime(2027, 1, 18, 5), 'school'), (DateTime(2027, 1, 23, 9), 'normal'), (DateTime(2027, 4, 9, 9), 'school'), (DateTime(2027, 4, 12, 9), 'normal')]) {
        clock.t = day;
        expect(p.mode, mode, reason: '$day');
      }
    });

    test('alarms follow the coming week, and are stale once it changes', () {
      clock.t = DateTime(2027, 1, 11, 9);
      p.syncAlarms();
      expect(p.alarmsStale, isFalse);
      clock.t = DateTime(2027, 1, 16, 9); // Saturday: the next Monday is in the term
      expect(p.defaultMode(1), 'school');
      expect(p.alarmsStale, isTrue);
      p.syncAlarms();
      expect(p.alarmsStale, isFalse);
    });

    test('a changed weekday lands in the term it is in', () {
      clock.t = DateTime(2027, 2, 1, 9);
      p.setDefaultMode(4, 'normal');
      expect(p.defaultMode(4), 'normal');
      expect(p.seasons.single.week['3'], 'school');
      clock.t = DateTime(2027, 5, 3, 9);
      expect(p.defaultMode(3), 'normal');
    });

    test('bad dates are refused, and a term can be added and dropped', () {
      expect(p.saveSeason('X', '2027-02-31', '2027-04-01', {'1': 'work'}), isNotNull);
      expect(p.saveSeason('X', '2027-05-01', '2027-04-01', {'1': 'work'}), isNotNull);
      expect(p.saveSeason('X', '2027-06-01', '2027-07-01', {'1': 'nope'}), isNotNull);
      expect(p.saveSeason('Summer', '2027-06-01', '2027-07-01', {'1': 'work'}), isNull);
      expect(p.seasons, hasLength(2));
      expect(p.dropSeason('summer'), isTrue);
      expect(p.seasons.single.name, 'Semester 2');
    });

    test('the shared note comes back the same, with today\'s mode', () {
      p.setMode('wrong');
      final note = '---\ntitle: HES plan\ntags: []\n---\n\n${jsonEncode(p.shared())}';
      final other = Plan(HesEngine(HesEngine.newPlayer(paths: [MaxPath.mindmax], clock: clock), clock: clock)..rollover());
      expect(other.importShared(PlanShare.parse(note)!), isNull);
      expect(other.mode, 'wrong');
      expect(PlanShare.mark(PlanShare.parse(note)), PlanShare.mark(p.shared()));
      expect(PlanShare.parse('---\na: 1\n---\nhello'), isNull);
    });

    test('whoever changed it last is followed', () {
      PlanMove go(String c, String l, String sc, String sl) => PlanShare.decide(cloud: c, local: l, seenCloud: sc, seenLocal: sl);
      expect(go('a', 'a', '', ''), PlanMove.none);
      expect(go('new', 'mine', '', ''), PlanMove.pull);
      expect(go('', 'mine', '', ''), PlanMove.push);
      expect(go('a', 'b', 'a', 'a'), PlanMove.push);
      expect(go('c', 'b', 'a', 'a'), PlanMove.pull);
      expect(go('a', 'b', 'a', 'b'), PlanMove.none);
      expect(go('a', '', 'a', 'x'), PlanMove.none); // deleted on the phone: stays deleted
    });
  });
}
