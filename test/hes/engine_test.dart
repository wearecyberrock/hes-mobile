import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';

void main() {
  late FixedClock clock;
  late HesState s;
  HesEngine e() => HesEngine(s, clock: clock);

  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 5, 9));
    s = HesEngine.newPlayer(name: 'Player One', paths: [MaxPath.looksmax, MaxPath.moneymax], clock: clock);
  });

  test('a new player starts at level 1 rank E with 3 baseline + chosen path dailies', () {
    expect(e().level.level, 1);
    expect(e().rank, 'E');
    expect(e().todaysDailies.map((q) => q.title), contains('AM/PM skincare + 3L water'));
    expect(e().todaysDailies.length, 5);
  });

  test('day key starts at 04:00', () {
    expect(HesClock.dayKey(DateTime(2026, 12, 6, 3, 59)), '2026-12-05');
    expect(HesClock.dayKey(DateTime(2026, 12, 6, 4)), '2026-12-06');
  });

  test('clearing every daily builds a streak; missing one enters the Penalty Zone', () {
    for (final q in e().todaysDailies) {
      e().completeQuest(q.id);
    }
    clock.t = DateTime(2026, 12, 6, 9);
    final notices = e().rollover();
    expect(s.streak, 1);
    expect(notices.first.title, contains('DAY 1'));
    expect(e().inPenaltyZone, isFalse);

    // Day 2: clear nothing.
    clock.t = DateTime(2026, 12, 7, 9);
    final n2 = e().rollover();
    expect(s.streak, 0);
    expect(s.momentum, closeTo(0.85, 1e-9));
    expect(e().inPenaltyZone, isTrue);
    expect(n2.any((n) => n.tag == 'PENALTY ZONE'), isTrue);
    expect(e().redeem('shop-gaming'), contains('Penalty Zone'));

    final rec = s.quests.firstWhere((q) => q.kind == QuestKind.recovery);
    final out = e().completeQuest(rec.id);
    expect(e().inPenaltyZone, isFalse);
    expect(out.any((n) => n.title == 'PENALTY ZONE LIFTED'), isTrue);
  });

  test('rollover is idempotent within a day and drops yesterday\'s dailies', () {
    final before = s.quests.length;
    e().rollover();
    expect(s.quests.length, before);
    clock.t = DateTime(2026, 12, 6, 10);
    e().rollover();
    expect(s.quests.where((q) => q.kind == QuestKind.daily).every((q) => q.dayKey == '2026-12-06'), isTrue);
  });

  test('XP is scaled by momentum and levels up with AP', () {
    s.momentum = 0.5;
    e().gain(kind: 'log', summary: 'x', xp: 100);
    expect(s.xpTotal, 50);
    s.momentum = 1;
    final n = e().gain(kind: 'log', summary: 'big', xp: 1000);
    expect(e().level.level, greaterThan(1));
    expect(s.ap, greaterThan(0));
    expect(n.any((x) => x.tag == 'SYSTEM // LEVEL UP'), isTrue);
  });

  test('logging an activity clears the matching daily quest', () {
    final train = e().todaysDailies.firstWhere((q) => q.stat == StatId.STR);
    e().logActivity('did 100 push-ups', StatId.STR);
    expect(s.quests.firstWhere((q) => q.id == train.id).completed, isTrue);
  });

  test('meals add up and the protein daily clears at the target', () {
    s.dailies = HesEngine.dailiesFor([MaxPath.physiquemax]);
    s.lastDayKey = null;
    s.quests.clear();
    e().rollover();
    s.settings.proteinTarget = 100;
    e().logMeal('chicken', 600, protein: 60);
    expect(s.quests.firstWhere((q) => q.id.startsWith('d-protein-')).completed, isFalse);
    e().logMeal('shake', 300, protein: 45);
    expect(e().mealsToday().calories, 900);
    expect(s.quests.firstWhere((q) => q.id.startsWith('d-protein-')).completed, isTrue);
  });

  test('loosening a Pact waits for the cooldown; tightening applies at once', () {
    final r = s.guardRules.first..pact = true;
    expect(e().updateGuardRule(r, dailyLimitMin: 10), isNull);
    expect(r.dailyLimitMin, 10);
    expect(e().updateGuardRule(r, dailyLimitMin: 60), contains('Pact'));
    expect(r.dailyLimitMin, 10);
    clock.t = clock.t.add(const Duration(minutes: 9));
    expect(e().settlePacts(), isEmpty);
    clock.t = clock.t.add(const Duration(minutes: 2));
    expect(e().settlePacts().single.id, r.id);
    expect(r.dailyLimitMin, 60);
  });

  test('a force-close from the native guard adds one penalty quest', () {
    final n = e().ingestGuardReport({'step': 'close', 'label': 'TikTok', 'package': 'com.zhiliaoapp.musically', 'minutes': 24});
    expect(n.single.title, 'TikTok SEALED');
    e().ingestGuardReport({'step': 'lockout', 'label': 'TikTok', 'minutes': 30});
    expect(s.quests.where((q) => q.source == 'guard').length, 1);
  });

  test('coins buy guard passes and shop items', () {
    s.coins = 50;
    expect(e().buyGuardPass(s.guardRules.first), isNull);
    expect(s.coins, 10);
    expect(e().redeem('shop-gaming'), contains('Not enough'));
  });

  test('alarm on time clears the sleep daily; late gives a notice', () {
    final a = e().addAlarm(6, 30);
    final out = e().alarmDismissed(a.id, lateBy: const Duration(minutes: 2));
    expect(out.any((n) => n.title == 'QUEST COMPLETED'), isTrue);
    final b = e().addAlarm(7, 0, weekdays: [1, 2, 3, 4, 5]);
    expect(e().alarmDismissed(b.id, lateBy: const Duration(minutes: 20)).single.title, 'LATE AWAKENING');
    expect(b.enabled, isTrue); // repeating alarms stay on
  });

  test('next alarm fire respects weekdays', () {
    final a = HesAlarm(id: 'a', hour: 6, minute: 0, weekdays: [1]); // Mondays
    final next = a.nextFire(DateTime(2026, 12, 5, 9)); // a Saturday
    expect(next, DateTime(2026, 12, 7, 6));
  });

  test('state survives a JSON round trip', () {
    e().logMeal('rice', 500, protein: 20);
    e().addAlarm(5, 45);
    final copy = HesState.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
    expect(jsonEncode(copy.toJson()), jsonEncode(s.toJson()));
  });

  test('fog of war hides the shop until day 7 unless switched off', () {
    expect(e().unlocked(HesFeature.shop), isFalse);
    expect(e().daysUntil(HesFeature.shop), 7);
    s.settings.fogOfWar = false;
    expect(e().unlocked(HesFeature.shop), isTrue);
  });

  test('rust after 21 days, cleared by practice', () {
    final k = e().addSkill('Figure drawing', StatId.CHA);
    clock.t = clock.t.add(const Duration(days: 22));
    expect(e().isRusty(k), isTrue);
    e().practiceSkill(k.id);
    expect(e().isRusty(k), isFalse);
  });

  test('changing paths reissues today\'s untouched dailies and keeps started ones', () {
    final key = e().today;
    final started = s.quests.firstWhere((q) => q.kind == QuestKind.daily && q.id == 'd-focus-$key');
    e().progressQuest(started.id, 10);
    s.dailies = HesEngine.dailiesFor([MaxPath.mindmax]);
    e().reissueToday();
    final today = e().todaysDailies.map((q) => q.id).toSet();
    expect(today, contains('d-learn-$key'));
    expect(today, isNot(contains('d-looks-$key')));
    expect(s.quests.where((q) => q.id == started.id).single.progress, 10);
  });

  test('a Pact also delays mode changes and ending the Pact', () {
    final r = s.guardRules.first;
    expect(e().updateGuardRule(r, pact: true), isNull);
    expect(e().updateGuardRule(r, mode: GuardMode.always), isNull); // tightening: at once
    expect(r.mode, GuardMode.always);
    expect(e().updateGuardRule(r, mode: GuardMode.dailyLimit), isNotNull);
    expect(r.mode, GuardMode.always);
    expect(e().updateGuardRule(r, pact: false), isNotNull);
    expect(r.pact, isTrue);
  });
}
