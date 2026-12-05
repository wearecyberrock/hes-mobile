import 'dart:math';

/// One date of phone signals (from `PhoneSignals.kt`). The sleep fields describe the night that ends on [date]
/// (screen-off stretch: "phone down", not a sleep stage); the rest describe the HES day that starts on [date] at 04:00.
class DaySignals {
  final String date;
  final int screenMin, pickups, unlocks, nightMin, nightWakes;
  final DateTime? firstPickup, lastUse, sleepStart, sleepEnd;
  final int? sleepMin;
  final Map<String, int> apps, categories;
  final bool complete;

  const DaySignals({
    required this.date,
    this.screenMin = 0,
    this.pickups = 0,
    this.unlocks = 0,
    this.nightMin = 0,
    this.nightWakes = 0,
    this.firstPickup,
    this.lastUse,
    this.sleepStart,
    this.sleepEnd,
    this.sleepMin,
    this.apps = const {},
    this.categories = const {},
    this.complete = true,
  });

  static DateTime? _t(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
  static int _i(Object? v) => v is num ? v.toInt() : 0;
  static Map<String, int> _m(Object? v) => v is Map ? {for (final e in v.entries) '${e.key}': _i(e.value)} : const {};

  factory DaySignals.fromMap(Map m) => DaySignals(
        date: '${m['date'] ?? ''}',
        screenMin: _i(m['screenMin']),
        pickups: _i(m['pickups']),
        unlocks: _i(m['unlocks']),
        nightMin: _i(m['nightMin']),
        nightWakes: _i(m['nightWakes']),
        firstPickup: _t(m['firstPickup']),
        lastUse: _t(m['lastUse']),
        sleepStart: _t(m['sleepStart']),
        sleepEnd: _t(m['sleepEnd']),
        sleepMin: m['sleepMin'] is num ? (m['sleepMin'] as num).toInt() : null,
        apps: _m(m['apps']),
        categories: _m(m['categories']),
        complete: m['complete'] != false,
      );

  Map<String, dynamic> toJson() => {
        'date': date,
        'screenMin': screenMin,
        'pickups': pickups,
        'unlocks': unlocks,
        'nightMin': nightMin,
        'nightWakes': nightWakes,
        'firstPickup': firstPickup?.millisecondsSinceEpoch,
        'lastUse': lastUse?.millisecondsSinceEpoch,
        'sleepStart': sleepStart?.millisecondsSinceEpoch,
        'sleepEnd': sleepEnd?.millisecondsSinceEpoch,
        'sleepMin': sleepMin,
        'apps': apps,
        'categories': categories,
        'complete': complete,
      };
}

/// Turns the raw days into what an AI can read in a few hundred tokens: a table and a short list of plain facts.
/// Facts are observations, not verdicts; the brain decides what to do with them.
class SignalDigest {
  static String hm(int minutes) => '${minutes ~/ 60}h${(minutes % 60).toString().padLeft(2, '0')}';
  static String clock(DateTime? t) => t == null ? '—' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// One line per date, newest last: sleep, bedtime → wake, night use, screen, pickups, unlocks, top apps.
  static String table(List<DaySignals> days, {Map<String, String> labels = const {}}) {
    final b = StringBuffer('date | sleep | down→up | night use | wakes | screen | pickups | unlocks | top apps\n');
    for (final d in days) {
      final top = (d.apps.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(3).map((e) => '${labels[e.key] ?? e.key} ${e.value}m').join(', ');
      b.writeln([
        d.date,
        d.sleepMin == null ? '—' : hm(d.sleepMin!),
        d.sleepMin == null ? '—' : '${clock(d.sleepStart)}→${clock(d.sleepEnd)}',
        '${d.nightMin}m',
        d.nightWakes,
        hm(d.screenMin),
        d.pickups,
        d.unlocks,
        top.isEmpty ? '—' : top,
      ].join(' | '));
    }
    return b.toString();
  }

  /// Plain observations worth a look. [today] is the newest date (its day is still running).
  static List<String> facts(List<DaySignals> days, {double sleepGoalH = 7}) {
    final out = <String>[];
    final full = days.where((d) => d.complete).toList();
    if (full.isEmpty) return out;
    final nights = full.where((d) => d.sleepMin != null).toList();

    final streak = shortStreak(full, sleepGoalH: sleepGoalH);
    if (streak >= 2) {
      final last = full.reversed.take(streak).toList().reversed.map((d) => hm(d.sleepMin!)).join(', ');
      out.add('Short sleep $streak nights in a row (under ${sleepGoalH.toStringAsFixed(0)}h): $last.');
    }
    if (nights.length >= 3) {
      final avg = nights.map((d) => d.sleepMin!).reduce((a, b) => a + b) / nights.length;
      out.add('Average phone-down sleep over ${nights.length} nights: ${hm(avg.round())}.');
      final starts = nights.map((d) => _minutesAfter18(d.sleepStart!)).toList();
      final spread = starts.reduce(max) - starts.reduce(min);
      if (spread >= 120) out.add('Bedtime moves around by ${hm(spread)} across the week (${nights.map((d) => clock(d.sleepStart)).join(', ')}).');
    }
    final last = full.last;
    if (last.nightMin >= 30) out.add('Used the phone ${last.nightMin} min between 00:00 and 05:00 last night.');
    if (last.nightWakes >= 3) out.add('The screen came on ${last.nightWakes} times between 00:00 and 06:00 last night.');
    final nightHeavy = full.where((d) => d.nightMin >= 30).length;
    if (nightHeavy >= 3) out.add('Late-night phone use on $nightHeavy of the last ${full.length} nights.');

    final days7 = full.where((d) => d.screenMin > 0).toList();
    if (days7.length >= 3) {
      final avg = days7.map((d) => d.screenMin).reduce((a, b) => a + b) / days7.length;
      out.add('Average screen time ${hm(avg.round())} a day; ${(days7.map((d) => d.pickups).reduce((a, b) => a + b) / days7.length).round()} pickups a day.');
      final cats = <String, int>{};
      for (final d in days7) {
        d.categories.forEach((k, v) => cats[k] = (cats[k] ?? 0) + v);
      }
      final top = (cats.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(3);
      if (top.isNotEmpty) out.add('Most time goes to ${top.map((e) => '${e.key} ${hm((e.value / days7.length).round())}/day').join(', ')}.');
    }
    if (last.firstPickup != null && last.sleepEnd != null && last.firstPickup!.difference(last.sleepEnd!).inMinutes <= 2) {
      out.add('Picked up the phone right on waking (${clock(last.firstPickup)}).');
    }
    return out;
  }

  /// Nights in a row, ending last night, with less phone-down sleep than the goal (complete days only).
  static int shortStreak(List<DaySignals> days, {double sleepGoalH = 7}) {
    var streak = 0;
    for (final d in days.where((d) => d.complete).toList().reversed) {
      if (d.sleepMin == null || d.sleepMin! >= sleepGoalH * 60) break;
      streak++;
    }
    return streak;
  }

  static int _minutesAfter18(DateTime t) => ((t.hour - 18 + 24) % 24) * 60 + t.minute;
}
