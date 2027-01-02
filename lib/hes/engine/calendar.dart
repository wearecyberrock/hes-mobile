import 'alerts.dart';
import 'jobs.dart';
import 'models.dart';
import 'plan.dart';

/// One thing on the calendar, wherever it lives: the phone's calendar, the plan, an alarm, a reminder, a job, or
/// something already done.
class CalItem {
  final String kind; // event | plan | alarm | reminder | job | done
  final String title, id, note;
  final DateTime start;
  final DateTime? end;
  final bool allDay, waits;
  const CalItem(this.kind, this.title, this.start, {this.end, this.id = '', this.note = '', this.allDay = false, this.waits = false});

  DateTime get until => end == null || !end!.isAfter(start) ? start.add(const Duration(minutes: 30)) : end!;
}

/// The calendar as HES sees it: everything with a time, on one page.
class HesCalendar {
  final HesState s;
  final Plan plan;
  final List<Map<String, dynamic>> popups;

  /// The phone calendar's own events ({id, title, start, end, allDay}).
  final List<Map<String, dynamic>> events;
  HesCalendar(this.s, this.plan, {this.popups = const [], this.events = const []});

  static DateTime day(DateTime t) => DateTime(t.year, t.month, t.day);

  /// Everything on [date], all-day things first, then by time.
  List<CalItem> on(DateTime date, {bool planBlocks = true, DateTime? now}) {
    final d = day(date), next = DateTime(d.year, d.month, d.day + 1), today = day(now ?? DateTime.now());
    DateTime ms(Object? v) => DateTime.fromMillisecondsSinceEpoch((v as num?)?.toInt() ?? 0);
    bool here(DateTime a, DateTime b) => a.isBefore(next) && b.isAfter(d);
    final out = <CalItem>[
      for (final e in events)
        if (e['allDay'] == true
            // Android keeps all-day events at midnight UTC: the date is what counts, not the hour here.
            ? _utcDay(ms(e['start'])).isBefore(next) && _utcDay(ms(e['end'])).isAfter(d)
            : here(ms(e['start']), ms(e['end']).isAfter(ms(e['start'])) ? ms(e['end']) : ms(e['start']).add(const Duration(minutes: 1))))
          CalItem('event', '${e['title'] ?? 'Event'}', e['allDay'] == true ? d : ms(e['start']), end: ms(e['end']), id: '${e['id'] ?? ''}', allDay: e['allDay'] == true, note: '${e['where'] ?? ''}'),
      if (planBlocks && plan.on)
        for (final b in plan.day(d.weekday, d == today ? plan.mode : plan.modeOn(d)))
          if (b.from != null)
            CalItem('plan', plan.titleOf(b, d.weekday), DateTime(d.year, d.month, d.day, b.from! ~/ 60, b.from! % 60),
                end: b.to == null ? null : DateTime(d.year, d.month, d.day + (b.to! <= b.from! ? 1 : 0), b.to! ~/ 60, b.to! % 60), id: b.id),
      if (!d.isBefore(today))
        for (final a in s.alarms)
          if (a.enabled && !(plan.on && plan.alarmIds.contains(a.id)) && (a.weekdays.isEmpty ? _sameDay(a.nextFire(now ?? DateTime.now()), d) : a.weekdays.contains(d.weekday)))
            CalItem('alarm', a.label, DateTime(d.year, d.month, d.day, a.hour, a.minute), id: a.id),
      for (final p in popups)
        if (_popupAt(p, d) case final at?) CalItem('reminder', '${p['title']}', at, id: '${p['id']}', note: '${p['ownerName'] ?? ''}'),
      for (final j in Jobs(s.ext).all)
        if (j.open || j.status == 'done' || j.status == 'failed' || j.status == 'missed')
          if (_jobAt(j, d) case final at?) CalItem('job', j.title, at, id: j.id, note: j.status, waits: j.status == 'needs_ok'),
      if (!d.isAfter(today))
        for (final e in s.events)
          if (const {'quest', 'activity', 'meal', 'gym', 'study', 'log'}.contains(e.kind) && here(ms(e.at), ms(e.at + 1))) CalItem('done', e.summary, ms(e.at), id: e.id),
    ];
    return out..sort((a, b) => a.allDay != b.allDay ? (a.allDay ? -1 : 1) : a.start.compareTo(b.start));
  }

  static DateTime _utcDay(DateTime t) {
    final u = t.toUtc();
    return DateTime(u.year, u.month, u.day);
  }

  static bool _sameDay(DateTime? a, DateTime b) => a != null && day(a) == b;

  /// When a reminder shows on [d]: its next time, or the first time of a repeating one that day.
  static DateTime? _popupAt(Map<String, dynamic> p, DateTime d) {
    final st = AlertSpec.stateOf(p);
    if (st['ended'] == true) return null;
    final next = (st['next'] as num?)?.toInt() ?? 0;
    if (next == 0) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(next);
    if (day(at) == d) return at;
    final every = (p['every'] as num?)?.toInt() ?? 0;
    if (every == 0 || every % 1440 != 0 || !d.isAfter(at)) return every > 0 && every < 1440 && d.isAfter(at) && _dayOk(p, d) ? DateTime(d.year, d.month, d.day, _windowFrom(p) ~/ 60, _windowFrom(p) % 60) : null;
    // Its own hour, also while an ignored one is trying again a little later.
    final own = (p['at'] as num?)?.toInt() ?? 0, clock = own > 0 ? DateTime.fromMillisecondsSinceEpoch(own) : at;
    final month = (p['monthDay'] as num?)?.toInt() ?? 0, last = DateTime(d.year, d.month + 1, 0).day;
    final ok = month > 0 ? d.day == (month < last ? month : last) : _dayOk(p, d) && (p['days'] is List && (p['days'] as List).isNotEmpty || DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(clock.year, clock.month, clock.day)).inDays % (every ~/ 1440) == 0);
    return ok ? DateTime(d.year, d.month, d.day, clock.hour, clock.minute) : null;
  }

  static bool _dayOk(Map p, DateTime d) => p['days'] is! List || (p['days'] as List).isEmpty || (p['days'] as List).contains(d.weekday);
  static int _windowFrom(Map p) {
    final m = RegExp(r'^(\d{2}):(\d{2})').firstMatch('${p['window'] ?? ''}');
    return m == null ? 8 * 60 : int.parse(m[1]!) * 60 + int.parse(m[2]!);
  }

  static DateTime? _jobAt(Job j, DateTime d) {
    final at = DateTime.fromMillisecondsSinceEpoch(j.at);
    if (day(at) == d) return at;
    return j.open && j.days.contains(d.weekday) && d.isAfter(at) ? DateTime(d.year, d.month, d.day, at.hour, at.minute) : null;
  }

  /// How full a day is (0 to 1), for the month and year pages: hours with an event, reminder or job, plan left out.
  double load(DateTime d) {
    final items = on(d, planBlocks: false).where((x) => x.kind != 'done' && x.kind != 'alarm');
    var min = 0;
    for (final x in items) {
      min += x.allDay ? 120 : x.until.difference(x.start).inMinutes.clamp(30, 480);
    }
    return (min / 480).clamp(0, 1).toDouble();
  }

  /// Puts things that overlap side by side: for each item its lane and how many lanes its group needs.
  static List<({CalItem item, int lane, int lanes})> lanes(List<CalItem> items) {
    final l = items.where((x) => !x.allDay).toList()..sort((a, b) => a.start.compareTo(b.start));
    final out = <({CalItem item, int lane, int lanes})>[];
    var group = <(CalItem, int)>[];
    var ends = <DateTime>[];
    void close() {
      for (final (x, n) in group) {
        out.add((item: x, lane: n, lanes: ends.length));
      }
      group = [];
      ends = [];
    }

    for (final x in l) {
      if (ends.isNotEmpty && ends.every((e) => !e.isAfter(x.start))) close();
      var n = ends.indexWhere((e) => !e.isAfter(x.start));
      if (n < 0) {
        n = ends.length;
        ends.add(x.until);
      } else {
        ends[n] = x.until;
      }
      group.add((x, n));
    }
    close();
    return out;
  }

  /// The weeks shown for a month, Monday first.
  static List<DateTime> monthGrid(DateTime m) {
    final first = DateTime(m.year, m.month), start = DateTime(m.year, m.month, 1 - (first.weekday - 1));
    final days = DateTime(m.year, m.month + 1, 0).day + first.weekday - 1;
    return [for (var i = 0; i < (days / 7).ceil() * 7; i++) DateTime(start.year, start.month, start.day + i)];
  }

  /// Free gaps of [minutes] or more between [from] and [to] o'clock on [d] ("when am I free tomorrow?").
  List<(DateTime, DateTime)> free(DateTime d, {int minutes = 60, int from = 8, int to = 22, DateTime? now}) {
    var at = DateTime(d.year, d.month, d.day, from);
    final end = DateTime(d.year, d.month, d.day, to), out = <(DateTime, DateTime)>[];
    final n = now ?? DateTime.now();
    if (n.isAfter(at)) at = n;
    for (final x in on(d, now: now).where((x) => !x.allDay && x.kind != 'done' && x.kind != 'alarm' && x.kind != 'reminder')) {
      if (x.start.difference(at).inMinutes >= minutes && x.start.isBefore(end)) out.add((at, x.start));
      if (x.until.isAfter(at)) at = x.until;
    }
    if (end.difference(at).inMinutes >= minutes) out.add((at, end));
    return out;
  }

  String brief(DateTime now) {
    String t(DateTime x) => Plan.hm(x.hour * 60 + x.minute);
    String line(DateTime d, String name) {
      final l = on(d, now: now).where((x) => x.kind != 'done' && x.kind != 'plan').take(12).toList();
      return l.isEmpty ? '' : '$name: ${l.map((x) => '${x.allDay ? 'all day' : t(x.start)} ${x.title} (${x.kind})').join('; ')}';
    }

    return [line(now, 'CALENDAR TODAY'), line(DateTime(now.year, now.month, now.day + 1), 'TOMORROW')].where((x) => x.isNotEmpty).join('\n');
  }
}
