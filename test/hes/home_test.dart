import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/home.dart';
import 'package:hes/hes/engine/life.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/plan.dart';
import 'package:hes/hes/engine/pulse.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/launcher_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _At extends HesClock {
  DateTime t;
  _At(this.t);
  @override
  DateTime now() => t;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final monday = DateTime(2026, 12, 7);
  late HesState s;
  late HesEngine e;
  late _At clock;
  HomeNow at(int h, [int m = 0]) {
    clock.t = monday.add(Duration(hours: h, minutes: m));
    return HomeNow(e, clock.t);
  }

  setUp(() {
    s = HesEngine.newPlayer(name: 'Jin Woo');
    clock = _At(monday.add(const Duration(hours: 5)));
    e = HesEngine(s, clock: clock);
    e.rollover();
  });

  void plan() {
    final p = Plan(e);
    PlanBlock b(String id, String t, int from, int to, BlockKind k, {bool quest = false}) => PlanBlock(id: id, title: t, from: from * 60, to: to * 60, days: const [1, 2, 3, 4, 5, 6, 7], modes: ['normal', Plan.rescue], kind: k, quest: quest);
    s.ext['plan'] = {'modes': [{'id': 'normal', 'name': 'Normal'}, {'id': Plan.rescue, 'name': 'Things go wrong'}], 'blocks': []};
    for (final x in [b('up', 'Get up', 6, 7, BlockKind.wake), b('read', 'Read chapter 4', 9, 11, BlockKind.study, quest: true), b('lift', 'Push day', 17, 18, BlockKind.gym)]) {
      expect(p.save(x), isNull);
    }
  }

  test('the face follows the plan, the clock and the trip', () {
    plan();
    expect(at(6, 10).face, HomeFace.wake);
    expect(at(9, 30).face, HomeFace.focus);
    expect(at(13).face, HomeFace.free);
    expect(at(17, 5).face, HomeFace.train);
    expect(at(23, 30).face, HomeFace.night);
    s.ext['leave'] = {'title': 'Maths', 'to': 'School', 'place': 'p1', 'by': monday.add(const Duration(hours: 9, minutes: 40)).millisecondsSinceEpoch, 'at': monday.add(const Duration(hours: 10, minutes: 30)).millisecondsSinceEpoch};
    final h = at(9, 20);
    expect((h.face, h.next.kind, h.title), (HomeFace.leaving, 'go', 'Leave in 21 min'));
    expect(at(10, 45).face, HomeFace.focus); // the lesson started: no more "leave now"
  });

  test('the first look after a night is the morning, later looks are not', () {
    HomeNow.seen(s.ext, monday.add(const Duration(hours: 2)));
    expect(s.ext['homeDay'], isNull); // still up from yesterday
    HomeNow.seen(s.ext, monday.add(const Duration(hours: 8)));
    HomeNow.seen(s.ext, monday.add(const Duration(hours: 9)));
    expect(at(8, 30).face, HomeFace.wake);
    expect(at(10).face, HomeFace.free);
  });

  test('one next thing; not now moves on and comes back', () {
    final h = at(13), first = h.next;
    expect(first.kind, 'quest');
    HomeNow.skip(s.ext, first.key, clock.t);
    expect(at(13, 5).next.key, isNot(first.key));
    expect(at(13, 50).next.key, first.key);
    for (final q in s.quests) {
      q.completed = true;
    }
    expect(at(14).next.kind, 'rest');
    expect(at(23, 30).next.kind, 'talk');
  });

  test('slipping offers the short list first, a hard day shows only one thing', () {
    final p = Pulse(s.ext, monday);
    for (var i = 30; i > 0; i--) {
      p.put(HesClock.dayKey(monday.subtract(Duration(days: i))), {'done': i > 4 ? 8 : 2, 'all': 10});
    }
    final h = at(13);
    expect(h.face, anyOf(HomeFace.slipping, HomeFace.bad));
    if (h.face == HomeFace.slipping) expect(h.next.kind, 'rescue');
    plan();
    Plan(e).setMode(Plan.rescue);
    final r = at(13);
    expect((r.face, r.after.length, r.tiles.length), (HomeFace.bad, 0, 0));
  });

  test('apps are learned by the hour, weekends apart, and shielded ones stay out of focus time', () {
    plan();
    for (var i = 0; i < 5; i++) {
      HomeNow.opened(s.ext, 'notes', monday.add(const Duration(hours: 9)));
      HomeNow.opened(s.ext, 'tiktok', monday.add(const Duration(hours: 9)));
      HomeNow.opened(s.ext, 'music', monday.add(const Duration(hours: 17)));
      HomeNow.opened(s.ext, 'games', monday.add(const Duration(days: 5, hours: 9)));
    }
    s.guardRules.add(GuardRule(id: 'r', packageName: 'tiktok', label: 'TikTok'));
    expect(at(9, 10).apps(), contains('notes'));
    expect(at(9, 10).apps(), isNot(contains('tiktok')));
    expect(at(17, 10).apps().first, 'music');
    for (var i = 0; i < 80; i++) {
      HomeNow.opened(s.ext, 'music', monday.add(const Duration(hours: 17)));
    }
    expect(((s.ext['homeApps'] as Map)['music'] as List)[17], lessThan(61));
  });

  test('people show when there is room for them, whoever is due first', () {
    final ms = monday.millisecondsSinceEpoch;
    LifeBook(s.ext)
      ..keep('Ana', now: ms)
      ..keep('Bo', born: '12-07', now: ms);
    expect(at(13).people.first['name'], 'Bo');
    expect(at(13).next.kind, 'person');
    plan();
    expect(at(9, 30).people, isEmpty);
    expect(at(9, 30).next.title, isNot(contains('birthday')));
  });

  group('the page', () {
    late HesController hes;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async => null);
      Get.testMode = true;
      hes = HesController()..state = HesEngine.newPlayer(name: 'Jin');
      hes.e.rollover();
      Get.put(hes);
    });
    tearDown(Get.reset);

    for (final size in const [Size(320, 560), Size(411, 860)]) {
      testWidgets('fits ${size.width.round()}x${size.height.round()}, does the next thing, and shows what happened', (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final now = DateTime.now().millisecondsSinceEpoch;
        hes.state.ext['nudges'] = {'quiet': false};
        hes.state.ext['homeSeenAt'] = now - 3 * 3600000;
        hes.life.keep('Ana', now: now);
        hes.team.change('updater', 'Learned: ask first', 'You corrected me.', now - 1000, {'lessons': [{'t': 'ask first', 'at': 1}]});
        await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const HomeScreen(preview: true)));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(t.takeException(), isNull);
        final next = hes.home.next, before = hes.e.todaysDailies.where((q) => q.completed).length;
        expect(find.text(next.title), findsOneWidget);
        await t.ensureVisible(find.text(next.button));
        await t.pump();
        if (next.kind == 'quest') {
          await t.tap(find.text(next.button));
          await t.pump();
          expect(hes.e.todaysDailies.where((q) => q.completed).length, before + 1);
        }
        await t.scrollUntilVisible(find.text('UNDO'), 80, scrollable: find.byType(Scrollable).first);
        await t.tap(find.text('UNDO'));
        await t.pump();
        await t.pump();
        expect(hes.team.lessons, isEmpty);
        expect(find.text('WHILE YOU WERE AWAY'), findsNothing);
        await t.pump(const Duration(seconds: 5));
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      });
    }
  });
}
