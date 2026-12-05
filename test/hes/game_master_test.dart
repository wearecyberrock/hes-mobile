import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/game_master.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/signals/phone_signals.dart';

DaySignals _night(int day, int? sleepMin, {int night = 0, bool complete = true}) => DaySignals(
      date: '2026-12-${day.toString().padLeft(2, '0')}',
      screenMin: 300,
      pickups: 70,
      nightMin: night,
      sleepMin: sleepMin,
      sleepStart: sleepMin == null ? null : DateTime(2026, 12, day, 7).subtract(Duration(minutes: sleepMin)),
      sleepEnd: sleepMin == null ? null : DateTime(2026, 12, day, 7),
      complete: complete,
    );

BrainAction _a(String type, Map<String, dynamic> args) => BrainAction(type, args);

void main() {
  late FixedClock clock;
  late HesState s;
  GameMaster gm() => GameMaster(HesEngine(s, clock: clock));

  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 5, 9));
    s = HesEngine.newPlayer(name: 'Jin', clock: clock);
  });

  test('three bad nights: with no brain, the rules still pop a notice and set a recovery quest', () {
    final days = [_night(1, 470), _night(2, 320), _night(3, 290), _night(4, 310), _night(5, 200, complete: false)];
    final moves = GameMaster.rules(days);
    final out = gm().apply(moves);
    expect(out.notices.first.title, 'SLEEP DEBT');
    expect(out.notices.first.body, contains('5h20, 4h50, 5h10'));
    expect(out.notices.first.level, NoticeLevel.urgent);
    final q = s.quests.singleWhere((q) => q.source == 'gm');
    expect(q.title, 'Phone down by 23:00 tonight');
    expect(q.kind, QuestKind.urgent);
    expect(s.events.where((e) => e.kind == 'gm').length, 2);

    // An hour later the same pattern is not announced again.
    clock.t = clock.t.add(const Duration(hours: 3));
    final again = gm().apply(GameMaster.rules(days));
    expect(again.notices, isEmpty);
    expect(again.refused.join(), contains('already shown'));
    expect(again.refused.join(), contains('already open'));
  });

  test('good nights: the rules stay quiet', () {
    expect(GameMaster.rules([_night(1, 470), _night(2, 450), _night(3, 480)]), isEmpty);
    expect(GameMaster.rules(const []), isEmpty);
    expect(GameMaster.rules([_night(3, 470, night: 75)]).single.str('title'), 'NIGHT SCROLL');
  });

  test('stat moves are capped per move and per day, and need a reason', () {
    final before = s.stats[StatId.VIT]!;
    final out = gm().apply([
      _a('stat', {'stat': 'VIT', 'delta': -3, 'why': 'Three short nights'}),
      _a('stat', {'stat': 'VIT', 'delta': -0.4, 'why': 'Again'}),
      _a('stat', {'stat': 'VIT', 'delta': -0.4, 'why': 'And again'}),
      _a('stat', {'stat': 'STR', 'delta': 0.3}),
    ]);
    expect(s.stats[StatId.VIT], closeTo(before - 1.0, 1e-9)); // -0.5, -0.4, then only 0.1 room left
    expect(out.done, ['VIT -0.50', 'VIT -0.40', 'VIT -0.10']);
    expect(out.refused.single, contains('needs a reason'));
    final more = gm().apply([_a('stat', {'stat': 'VIT', 'delta': -0.2, 'why': 'x'})]);
    expect(more.refused.single, contains('already moved'));
    expect(gm().apply([_a('stat', {'stat': 'LUCK', 'delta': 1, 'why': 'x'})]).refused.single, contains('unknown stat'));
  });

  test('quests: two a day, at most 48 hours, at most 4 moves per review', () {
    final out = gm().apply([
      _a('quest', {'title': 'Walk 10 minutes after lunch', 'stat': 'VIT', 'hours': 500}),
      _a('quest', {'title': 'Read 10 pages', 'stat': 'INT', 'kind': 'boss'}),
      _a('quest', {'title': 'One more', 'stat': 'INT'}),
    ]);
    expect(out.done.length, 2);
    expect(out.refused.single, contains('already 2'));
    final walk = s.quests.firstWhere((q) => q.title.startsWith('Walk'));
    expect(walk.deadlineAt, clock.t.add(const Duration(hours: 48)).millisecondsSinceEpoch);
    expect(s.quests.firstWhere((q) => q.title == 'Read 10 pages').kind, QuestKind.side); // no boss fights from the GM

    clock.t = clock.t.add(const Duration(days: 1));
    final many = gm().apply([
      for (var i = 0; i < 6; i++) _a('remember', {'fact': 'fact $i'}),
    ]);
    expect(many.done.length, GameMaster.maxMoves);
    expect(many.refused.length, 2);
  });

  test('class and title change at most once a week', () {
    final out = gm().apply([
      _a('class', {'main': 'Night Owl', 'sub': 'Shadow Scholar', 'why': 'A week of 02:00 bedtimes'}),
      _a('title', {'title': 'Sleepless', 'why': 'Five nights under 6h'}),
    ]);
    expect(s.profile.mainClass, 'Night Owl');
    expect(s.profile.subclass, 'Shadow Scholar');
    expect(s.profile.activeTitle, 'Sleepless');
    expect(s.profile.titles, contains('Sleepless'));
    expect(out.notices.map((n) => n.tag), containsAll(['SYSTEM // CLASS CHANGE', 'SYSTEM // TITLE']));

    clock.t = clock.t.add(const Duration(days: 3));
    final soon = gm().apply([_a('class', {'main': 'Early Riser'}), _a('title', {'title': 'Reformed'})]);
    expect(soon.done, isEmpty);
    expect(s.profile.mainClass, 'Night Owl');

    clock.t = clock.t.add(const Duration(days: 5));
    expect(gm().apply([_a('class', {'main': 'Early Riser'})]).done, ['Class: Early Riser']);
  });

  test('one popup per review; unknown moves are ignored', () {
    final out = gm().apply([
      _a('notice', {'title': 'Good week', 'body': 'Seven dailies in a row.', 'level': 'gold'}),
      _a('notice', {'title': 'Second', 'body': 'x'}),
      _a('guard', {'app': 'tiktok'}),
    ]);
    expect(out.notices.single.title, 'GOOD WEEK');
    expect(out.notices.single.level, NoticeLevel.gold);
    expect(out.refused.single, contains('one popup'));
  });

  test('due every 3 hours; the first review of a HES day is the morning review', () {
    expect(gm().due(), isTrue);
    expect(gm().morning, isTrue);
    gm().markRun();
    expect(gm().due(), isFalse);
    expect(gm().morning, isFalse);
    clock.t = clock.t.add(const Duration(hours: 3));
    expect(gm().due(), isTrue);
    expect(gm().morning, isFalse);
    clock.t = DateTime(2026, 12, 6, 3, 30); // still the 5th's HES day
    expect(gm().morning, isFalse);
    clock.t = DateTime(2026, 12, 6, 4, 10);
    expect(gm().morning, isTrue);
  });

  test('the brief carries the player, the ledger, the signals and the limits left', () {
    final g = gm();
    g.apply([_a('quest', {'title': 'Phone down by 23:00', 'stat': 'VIT', 'why': 'sleep'})]);
    final b = gm().brief([_night(3, 320), _night(4, 290), _night(5, 300)], morning: true);
    expect(b, startsWith('MORNING REVIEW'));
    expect(b, contains('PLAYER Jin: Lv 1'));
    expect(b, contains('YOUR LEDGER'));
    expect(b, contains('Quest: Phone down by 23:00 (sleep)'));
    expect(b, contains('Short sleep 3 nights in a row'));
    expect(b, contains('LIMITS LEFT TODAY: quests 1'));
    expect(gm().brief(const []), contains('PHONE SIGNALS: not available'));
  });

  test('the AI answer is read with the Game Master moves only, and survives a reload', () {
    final r = BrainResult.parse('{"reply":"Sleep debt noted.","actions":[{"type":"stat","stat":"VIT","delta":-0.3,"why":"x"},{"type":"open_app","app":"tiktok"}]}', 'chatgpt',
        (x) => {'reply': 'Sleep debt noted.', 'actions': [{'type': 'stat', 'stat': 'VIT', 'delta': -0.3, 'why': 'x'}, {'type': 'open_app', 'app': 'tiktok'}]},
        types: GameMaster.moves);
    expect(r.actions.map((a) => a.type), ['stat']);
    gm()
      ..apply(r.actions)
      ..markRun();
    final back = HesState.fromJson(s.toJson());
    expect(back.gmLastRun, clock.t.millisecondsSinceEpoch);
    expect(back.settings.gameMaster, isTrue);
  });
}
