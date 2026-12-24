import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/wahgwan/laptop_shield.dart';

void main() {
  late HesEngine e;
  late LaptopShield shield;
  setUp(() {
    final clock = FixedClock(DateTime(2026, 12, 23, 12)); // the player too: a player made "today" has missed quests on the 23rd
    e = HesEngine(HesEngine.newPlayer(clock: clock), clock: clock);
    e.rollover();
    shield = LaptopShield(e);
  });

  test('sends quests, limits, sites and the minutes of shared places only', () {
    e.blockSite('stake.com');
    final j = shield.toSend({'com.instagram.android': 12, 'com.example.bank': 5});
    expect(j['day'], '2026-12-23');
    expect((j['quests'] as List).length, e.todaysDailies.length);
    expect((j['rules'] as List).map((r) => r['package']), contains('com.zhiliaoapp.musically'));
    expect(j['sites'], ['stake.com']);
    expect(j['used'], {'com.instagram.android': 12});
  });

  test('a quest ticked on the laptop is cleared here once, and confirmed', () {
    final id = e.todaysDailies.first.id;
    shield.take({'done': [id], 'events': [], 'used': {'youtube': 14.6}, 'at': 5});
    expect(e.todaysDailies.first.completed, isTrue);
    expect(shield.laptopMinutes('com.google.android.youtube'), 15);
    final next = shield.toSend({});
    expect(next['got'], [id]);
    expect(next['since'], 5);
  });

  test('going to the laptop instead gives one penalty quest and the Penalty Zone', () {
    final out = shield.take({
      'done': [],
      'events': [
        {'kind': 'closed', 'place': 'YouTube', 'at': 1, 'minutes': 0},
        {'kind': 'closed', 'place': 'TikTok', 'at': 2, 'minutes': 0},
        {'kind': 'ignored', 'place': '', 'at': 3},
        {'kind': 'pass', 'what': 'YouTube opened for 15 minutes: posting the reel', 'at': 4},
      ],
      'used': {},
      'at': 9,
    });
    expect(out.length, 1);
    expect(e.inPenaltyZone, isTrue);
    expect(e.s.quests.where((q) => q.source == 'guard').length, 1);
    expect(e.s.quests.last.kind, QuestKind.recovery);
    expect((shield.toSend({})['penalty']), isTrue);
  });
}
