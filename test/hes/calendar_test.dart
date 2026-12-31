import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/engine/calendar.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/jobs.dart';
import 'package:hes/hes/engine/plan.dart';

void main() {
  final mon = DateTime(2026, 12, 7, 12);
  int ms(DateTime t) => t.millisecondsSinceEpoch;

  HesCalendar cal({List<Map<String, dynamic>> events = const [], List<Map<String, dynamic>> popups = const [], void Function(HesEngine e)? then}) {
    final e = HesEngine(HesEngine.newPlayer(name: 'P'));
    then?.call(e);
    return HesCalendar(e.s, Plan(e), events: events, popups: popups);
  }

  test('puts events, reminders, alarms and jobs on their days', () {
    final c = cal(events: [
      {'id': 4, 'title': 'Class', 'start': ms(DateTime(2026, 12, 8, 9)), 'end': ms(DateTime(2026, 12, 8, 11))},
      {'id': 5, 'title': 'Holiday', 'start': DateTime.utc(2026, 12, 8).millisecondsSinceEpoch, 'end': DateTime.utc(2026, 12, 9).millisecondsSinceEpoch, 'allDay': true},
    ], popups: [
      {'id': 'w', 'title': 'Take medicine', 'every': 1440, 'state': {'next': ms(DateTime(2026, 12, 7, 17))}},
      {'id': 'x', 'title': 'Old', 'state': {'next': ms(DateTime(2026, 12, 8, 17)), 'ended': true}},
    ], then: (e) {
      e.addAlarm(6, 30, weekdays: [2]);
      Jobs(e.s.ext).add({'type': 'send_message', 'to': 'Mom', 'text': 'hi'}, DateTime(2026, 12, 8, 17), now: mon);
    });
    final l = c.on(DateTime(2026, 12, 8), now: mon);
    expect(l.map((x) => '${x.kind} ${x.title}'), ['event Holiday', 'alarm Wake up', 'event Class', 'reminder Take medicine', 'job Send Mom on WhatsApp: "hi"']);
    expect(l.last.waits, isTrue);
    expect(c.on(DateTime(2026, 12, 9), now: mon).map((x) => x.title), ['Take medicine']);
    expect(c.on(DateTime(2026, 12, 7), now: mon).map((x) => x.title), ['Take medicine']);
    expect(c.load(DateTime(2026, 12, 8)), greaterThan(c.load(DateTime(2026, 12, 9))));
  });

  test('an event over midnight shows on both days', () {
    final c = cal(events: [{'id': 1, 'title': 'Party', 'start': ms(DateTime(2026, 12, 11, 22)), 'end': ms(DateTime(2026, 12, 12, 2))}]);
    expect(c.on(DateTime(2026, 12, 11), now: mon).single.title, 'Party');
    expect(c.on(DateTime(2026, 12, 12), now: mon).single.title, 'Party');
    expect(c.on(DateTime(2026, 12, 13), now: mon), isEmpty);
  });

  test('things at the same time sit side by side', () {
    CalItem i(String t, int h, int m) => CalItem('event', t, DateTime(2026, 12, 7, h), end: DateTime(2026, 12, 7, h, m));
    final l = HesCalendar.lanes([CalItem('event', 'a', DateTime(2026, 12, 7, 9), end: DateTime(2026, 12, 7, 11)), i('b', 10, 30), i('c', 12, 30)]);
    expect([for (final x in l) (x.item.title, x.lane, x.lanes)], [('a', 0, 2), ('b', 1, 2), ('c', 0, 1)]);
  });

  test('month pages start on Monday and hold the whole month', () {
    for (var m = 1; m <= 12; m++) {
      final g = HesCalendar.monthGrid(DateTime(2027, m));
      expect(g.first.weekday, 1);
      expect(g.length % 7, 0);
      expect(g.where((d) => d.month == m).length, DateTime(2027, m + 1, 0).day);
    }
  });

  test('finds the free time', () {
    final c = cal(events: [{'id': 1, 'title': 'Class', 'start': ms(DateTime(2026, 12, 8, 10)), 'end': ms(DateTime(2026, 12, 8, 12))}]);
    expect(c.free(DateTime(2026, 12, 8), now: mon), [(DateTime(2026, 12, 8, 8), DateTime(2026, 12, 8, 10)), (DateTime(2026, 12, 8, 12), DateTime(2026, 12, 8, 22))]);
  });

  test('a future date uses its own term, not this week', () {
    final e = HesEngine(HesEngine.newPlayer(name: 'P'));
    final p = Plan(e)..importMap(Plan.starter());
    p.saveSeason('Summer', '2099-06-01', '2099-07-01', {'1': 'work'});
    expect(p.modeOn(DateTime(2099, 6, 1)), 'work');
    expect(p.modeOn(DateTime(2099, 5, 25)), p.defaultMode(1));
  });
}
