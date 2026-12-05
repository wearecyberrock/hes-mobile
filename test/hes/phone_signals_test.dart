import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/signals/phone_signals.dart';

int _ms(int day, int h, [int m = 0]) => DateTime(2026, 12, day, h, m).millisecondsSinceEpoch;

Map<String, dynamic> _day(int day, {int? sleepMin, int bedH = 23, int night = 0, int wakes = 0, int screen = 240, bool complete = true}) => {
      'date': '2026-12-${day.toString().padLeft(2, '0')}',
      'screenMin': screen,
      'pickups': 60,
      'unlocks': 50,
      'nightMin': night,
      'nightWakes': wakes,
      'firstPickup': sleepMin == null ? null : _ms(day, 7),
      'lastUse': _ms(day, 23),
      'sleepStart': sleepMin == null ? null : DateTime(2026, 12, day, 7).subtract(Duration(minutes: sleepMin)).millisecondsSinceEpoch,
      'sleepEnd': sleepMin == null ? null : _ms(day, 7),
      'sleepMin': sleepMin,
      'apps': {'com.zhiliaoapp.musically': 90, 'com.instagram.android': 40},
      'categories': {'social': 130, 'video': 30},
      'complete': complete,
    };

void main() {
  test('channel maps round-trip', () {
    final d = DaySignals.fromMap(_day(3, sleepMin: 300, night: 45, wakes: 2));
    expect(d.sleepMin, 300);
    expect(d.sleepEnd, DateTime(2026, 12, 3, 7));
    expect(d.apps['com.zhiliaoapp.musically'], 90);
    expect(DaySignals.fromMap(d.toJson()).toJson(), d.toJson());
    expect(DaySignals.fromMap({'date': 'x'}).sleepMin, isNull);
  });

  test('three short nights in a row are called out, with late-night use', () {
    final days = [
      DaySignals.fromMap(_day(1, sleepMin: 480, complete: false)),
      DaySignals.fromMap(_day(2, sleepMin: 470)),
      DaySignals.fromMap(_day(3, sleepMin: 320, night: 40)),
      DaySignals.fromMap(_day(4, sleepMin: 290, night: 55)),
      DaySignals.fromMap(_day(5, sleepMin: 310, night: 70, wakes: 4)),
    ];
    final f = SignalDigest.facts(days);
    expect(f, contains('Short sleep 3 nights in a row (under 7h): 5h20, 4h50, 5h10.'));
    expect(f, contains('Used the phone 70 min between 00:00 and 05:00 last night.'));
    expect(f, contains('The screen came on 4 times between 00:00 and 06:00 last night.'));
    expect(f, contains('Late-night phone use on 3 of the last 4 nights.'));
    expect(f.any((x) => x.startsWith('Most time goes to social 2h10/day')), isTrue);
    expect(f, contains('Picked up the phone right on waking (07:00).'));
  });

  test('good nights give no sleep warning', () {
    final days = [for (var d = 1; d <= 4; d++) DaySignals.fromMap(_day(d, sleepMin: 470))];
    expect(SignalDigest.facts(days).where((f) => f.startsWith('Short sleep')), isEmpty);
  });

  test('table: one line per date with readable times', () {
    final t = SignalDigest.table([DaySignals.fromMap(_day(4, sleepMin: 290, night: 55))], labels: {'com.zhiliaoapp.musically': 'TikTok'});
    expect(t, contains('2026-12-04 | 4h50 | 02:10→07:00 | 55m | 0 | 4h00 | 60 | 50 | TikTok 90m'));
  });

  test('no data, no facts', () {
    expect(SignalDigest.facts(const []), isEmpty);
    expect(SignalDigest.facts([DaySignals.fromMap(_day(1, complete: false))]), isEmpty);
  });
}
