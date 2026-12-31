import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/pulse.dart';
import 'package:hes/hes/engine/stat_lab.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/sync/snapshot.dart';
import 'package:hes/hes/ui/growth_view.dart';
import 'package:hes/hes/ui/hes_ui.dart';

void main() {
  final now = DateTime(2026, 12, 21, 10);
  String key(int ago) => HesClock.dayKey(now.subtract(Duration(days: ago)));

  Pulse made(List<Map<String, dynamic>> days) {
    final p = Pulse({}, now);
    for (final (i, d) in days.indexed) {
      p.put(key(days.length - i), d);
    }
    return p;
  }

  test('a new player is not judged', () {
    final p = made([{'done': 0, 'all': 5}, {'done': 1, 'all': 5}]);
    expect(p.state, PulseState.fresh);
    expect(p.signs, isEmpty);
    expect(p.patterns, isEmpty);
    expect(Pulse({}, now).brief(), '');
  });

  test('slipping is measured against their own normal', () {
    final low = made([for (var i = 0; i < 20; i++) {'done': 2, 'all': 5}]); // always 40%: steady, not slipping
    expect(low.state, PulseState.steady);
    final slip = made([for (var i = 0; i < 20; i++) {'done': 5, 'all': 5, 'screen': 120, 'sleep': 460}, for (var i = 0; i < 3; i++) {'done': 2, 'all': 5, 'screen': 300, 'sleep': 330}]);
    expect(slip.state, PulseState.slipping);
    expect(slip.signs.join(), allOf(contains('Your normal is 100%'), contains('5 h 0 min'), contains('sleep less')));
    expect(slip.brief(), contains('slipping'));
    final down = made([for (var i = 0; i < 10; i++) {'done': 4, 'all': 5}, for (var i = 0; i < 3; i++) {'done': 0, 'all': 5, 'opened': false}]);
    expect(down.state, PulseState.down);
    final up = made([for (var i = 0; i < 10; i++) {'done': 2, 'all': 5}, for (var i = 0; i < 3; i++) {'done': 5, 'all': 5}]);
    expect(up.state, PulseState.rising);
  });

  test('patterns need enough days and a clear gap', () {
    final p = made([for (var i = 0; i < 28; i++) {'done': i.isEven ? 5 : 2, 'all': 5, 'sleep': i.isEven ? 480 : 330, 'steps': 5000 + (i % 3)}]);
    expect(p.patterns.first, contains('You do more after sleeping over'));
    expect(p.patterns.where((x) => x.contains('steps')), isEmpty);
    expect(p.oldAndNew, isNotNull);
  });

  test('weak hours come from their own shield hits', () {
    final p = made([for (var i = 0; i < 10; i++) {'done': 3, 'all': 5, 'pull': [21, 21, 8]}]);
    expect(p.riskyHours.first.hour, 21);
    expect(Pulse(p.ext, DateTime(2026, 12, 21, 20, 40)).warnAhead(), contains('21:00'));
    expect(Pulse(p.ext, DateTime(2026, 12, 21, 15, 40)).warnAhead(), isNull);
  });

  test('the day is kept before it is thrown away, and days away are not a wall of red', () {
    final clock = FixedClock(DateTime(2026, 12, 14, 10));
    final e = HesEngine(HesEngine.newPlayer(clock: clock), clock: clock)..rollover();
    e.completeQuest(e.todaysDailies.first.id);
    clock.t = DateTime(2026, 12, 15, 10);
    e.rollover();
    final d = Pulse(e.s.ext, clock.t).all.single;
    expect(d.done, 1);
    expect(d.all, greaterThan(1));
    expect(d.m['first'], 600);
    e.s.quests.removeWhere((q) => q.kind == QuestKind.recovery);
    clock.t = DateTime(2026, 12, 20, 10);
    final said = e.rollover();
    expect(said.single.title, contains('GOOD THAT YOU ARE BACK'));
    expect(e.todaysDailies, isNotEmpty);
    expect(Pulse(e.s.ext, clock.t).comeback, isTrue);
    expect(e.inPenaltyZone, isTrue);
    e.completeQuest(e.todaysDailies.first.id); // any one small thing
    expect(e.inPenaltyZone, isFalse);
    expect(Pulse(e.s.ext, clock.t).all.where((d) => !d.opened), hasLength(4));
  });

  test('points go where the real work was, with a reason, and can be taken back', () {
    final clock = FixedClock(now), e = HesEngine(HesEngine.newPlayer(clock: clock), clock: clock);
    final lab = StatLab(e);
    e.s.ap = 3;
    expect(lab.allocate(), isEmpty); // nothing logged: nothing invented
    for (var i = 0; i < 6; i++) {
      e.event('log', 'Gym session', stat: StatId.STR);
    }
    for (var i = 0; i < 3; i++) {
      e.event('log', 'Studied', stat: StatId.INT);
    }
    final before = {...e.s.stats};
    final did = lab.allocate();
    expect(e.s.ap, 0);
    expect(e.s.stats[StatId.STR]! - (before[StatId.STR] ?? 10), 2);
    expect(e.s.stats[StatId.INT]! - (before[StatId.INT] ?? 10), 1);
    expect(did.first, contains('Gym session ×6'));
    lab.undo();
    expect(e.s.ap, 1);
  });

  test('tests: norms, weekly limit, small moves', () {
    final clock = FixedClock(now), e = HesEngine(HesEngine.newPlayer(clock: clock), clock: clock), lab = StatLab(e);
    expect(lab.record('pushups', 50), contains('78 out of 100'));
    final v = e.s.stats[StatId.STR]!;
    expect(v, lessThanOrEqualTo(10 + StatLab.maxMove + 5));
    lab.record('pushups', 100);
    expect(e.s.stats[StatId.STR], v);
    clock.t = now.add(const Duration(days: 8));
    lab.record('pushups', 100);
    expect(e.s.stats[StatId.STR], greaterThan(v));
    expect(lab.record('pushups', double.nan), contains('not a result'));
    for (final t in StatLab.tests) {
      for (final x in [0.0, 5.0, 50.0, 500.0]) {
        expect(t.norm(x), inInclusiveRange(0, 100), reason: t.id);
      }
    }
    expect(StatLab.find('rest')!.norm(50), greaterThan(StatLab.find('rest')!.norm(80)));
  });

  test('body and health numbers never go into a sync', () {
    final clock = FixedClock(now), e = HesEngine(HesEngine.newPlayer(clock: clock), clock: clock)..rollover();
    e.s.ext['soulBody'] = {'weightKg': 71.25};
    Pulse(e.s.ext, now).put(e.today, {'done': 1, 'all': 3, 'heart': 5871, 'sleep': 5872, 'gym': 5873, 'hard': 'private words'});
    StatLab(e).record('rest', 58.71);
    final files = HesSnapshot.build(e, since: 0).files;
    final all = files.values.map((b) => utf8.decode(b, allowMalformed: true)).join('\n');
    for (final x in ['71.25', '5871', '5872', '5873', '58.7', 'private words']) {
      expect(all, isNot(contains(x)), reason: x);
    }
    expect(all, contains('"done": 1'));
    expect(e.s.ext['soulBody'], isNotNull); // still on the phone
  });

  group('in the app', () {
    late HesController hes;
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async => c.method == 'healthRead'
          ? {
              'ok': true,
              'days': [{'date': HesClock.dayKey(DateTime.now()), 'sleep': 450, 'steps': 8000}],
              'workouts': [{'id': 'w1', 'name': 'Running', 'min': 30, 'at': DateTime.now().millisecondsSinceEpoch}],
            }
          : null);
      hes = HesController()..state = HesEngine.newPlayer(name: 'P');
      hes.e.rollover();
      Get.put(hes);
    });
    tearDown(Get.reset);

    testWidgets('Growth opens, and a workout from the watch counts once', (t) async {
      t.view.physicalSize = const Size(1080, 6000);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const GrowthView()));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Push-ups'), findsOneWidget);
      await hes.healthSync();
      expect(hes.state.quests.firstWhere((q) => q.title.startsWith('Train')).completed, isTrue);
      final xp = hes.state.xpTotal;
      await hes.healthSync();
      expect(hes.state.xpTotal, xp);
      expect(hes.pulse.all.last.m['sleep'], 450);
      await t.pump(const Duration(seconds: 8));
    });

    testWidgets('every test page opens and starts', (t) async {
      for (final x in StatLab.tests.where((x) => x.kind != 'data')) {
        await t.pumpWidget(GetMaterialApp(key: ValueKey(x.id), theme: Hes.theme(), home: StatTestPage(x)));
        await t.pump();
        if (find.text('START').evaluate().isNotEmpty) await t.tap(find.text('START'));
        await t.pump(const Duration(seconds: 1));
        expect(t.takeException(), isNull, reason: x.id);
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });

    test('rescue keeps two quests; the evening is kept', () async {
      expect(await hes.run(const BrainAction('rescue')), contains('Only this'));
      expect(hes.e.todaysDailies.where((q) => !q.completed).length, lessThanOrEqualTo(2));
      expect(await hes.run(const BrainAction('evening', {'good': 'gym', 'tomorrow': 'call the bank'})), contains('call the bank'));
      expect(hes.pulse.all.last.m['tomorrow'], 'call the bank');
    });
  });
}
