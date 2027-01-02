/// Times as people say them: "every weekday at 7", "January 15 at 10am", "on the 1st", "in an hour and a half".
/// HES Desktop reads the same words the same way (server/api/world_promises.py there): change both together.
class Said {
  const Said(this.at, this.rest, {this.every = 0, this.days = const [], this.monthDay = 0, this.exact = true, this.span = false});
  final DateTime at;
  final String rest; // the words without the time
  final int every; // minutes; 0 = once
  final List<int> days; // Monday = 1
  final int monthDay;
  final bool exact; // an hour was said, not only a day
  final bool span; // "in 20 minutes", not a time on the clock

  /// "every weekday at 07:00", "tomorrow at 15:00", "on Fri 15 Jan at 10:00".
  String label(DateTime now) {
    final hm = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    if (monthDay > 0) return 'every month on day $monthDay at $hm';
    if (every > 0 && every % 1440 != 0) return every % 60 == 0 ? 'every ${every == 60 ? 'hour' : '${every ~/ 60} hours'}' : 'every $every minutes';
    if (days.isNotEmpty) {
      final s = days.join();
      return 'every ${s == '12345' ? 'weekday' : s == '67' ? 'weekend' : days.map((d) => When.dayNames[d - 1]).join(' and ')} at $hm';
    }
    if (every > 0) return '${every == 1440 ? 'every day' : 'every ${every ~/ 1440} days'} at $hm';
    final n = DateTime.utc(at.year, at.month, at.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final day = switch (n) { 0 => 'today', 1 => 'tomorrow', _ => 'on ${When.dayNames[at.weekday - 1].substring(0, 3)} ${at.day} ${When.monthNames[at.month - 1].substring(0, 3)}${at.year == now.year ? '' : ' ${at.year}'}' };
    return '$day at $hm';
  }
}

class When {
  static const dayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  static const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  static const _parts = {'morning': 9, 'afternoon': 14, 'evening': 18, 'night': 20};
  static const _numbers = {'a': 1, 'an': 1, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'fifteen': 15, 'twenty': 20, 'thirty': 30, 'forty': 40, 'forty-five': 45};
  static const _num = r'(\d{1,4}|an?|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty-five|forty|half an?)';
  static const _day = r'(?:mon|tues?|wed(?:nes)?|thu(?:rs?)?|fri|sat(?:ur)?|sun)(?:day)?s?';
  static const _full = r'(monday|tuesday|wednesday|thursday|friday|saturday|sunday)';
  static const _month = r'(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';
  static const _unit = r'(minutes?|mins?|hours?|hrs?|days?|weeks?|months?)';
  static final _pieces = <String, RegExp>{
    'every_n': _rx('\\bevery\\s+${_num.replaceFirst('|an?|', '|')}\\s*-?\\s*$_unit\\b'),
    'every_unit': _rx(r'\b(?:every|each)\s+(?:single\s+)?(hour|day|weekday|week\s?day|weekend|week|month|morning|afternoon|evening|night|other day)s?\b|\b(daily|weekly|monthly|hourly)\b|\b(?:on\s+)?(weekdays|weekends)\b'),
    'every_day': _rx('\\b(?:every|each|on)\\s+($_day(?:(?:\\s*,\\s*and\\s+|\\s*,\\s*|\\s+and\\s+)$_day)*)\\b'),
    'in': _rx('\\b(?:in|after)\\s+(?:about\\s+)?$_num\\s*$_unit(?:\\s+and\\s+(?:a\\s+(half)|$_num\\s*(minutes?|mins?)))?\\b'),
    'date': _rx('\\b(?:on\\s+|by\\s+)?(?:the\\s+)?(?:$_month\\s+(\\d{1,2})(?:st|nd|rd|th)?|(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?$_month)(?:,?\\s+(20\\d\\d))?\\b'),
    'monthday': _rx(r'\b(?:on|by)\s+the\s+(\d{1,2})(?:st|nd|rd|th)\b'),
    'after_tomorrow': _rx(r'\b(?:the\s+)?day\s+after\s+tomorrow\b'),
    'day': _rx('\\b(?:by\\s+)?(tomorrow|today|tonight)\\b|\\b((?:on|by|this|next)\\s+)?$_full\\b'),
    'next': _rx(r'\bnext\s+(week|month)\b'),
    'words': _rx(r'\b(?:at\s+)?(noon|midday|midnight)\b'),
    'clock': _rx(r'\b(?:at|by|around)\s+(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.?|p\.m\.?)?(?![\w:%])|\b(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.?|p\.m\.?)(?!\w)|\b(\d{1,2}):(\d{2})\b'),
    'part': _rx(r'\b(?:this\s+|in\s+the\s+|at\s+)?(morning|afternoon|evening|night)\b'),
  };
  static RegExp _rx(String s) => RegExp(s, caseSensitive: false);
  static double _count(String? raw) {
    final r = (raw ?? '').toLowerCase();
    return r.startsWith('half') ? 0.5 : double.tryParse(r) ?? (_numbers[r] ?? 0).toDouble();
  }

  static int _dayIndex(String s) => dayNames.indexWhere((d) => d.toLowerCase().startsWith(s.trim().toLowerCase().substring(0, 3)));
  static DateTime _onMonth(int y, int m, int d) {
    final last = DateTime(y, m + 1, 0).day;
    return DateTime(y, m, d < last ? d : last);
  }

  /// "8am and 8pm" is two times: the same words once with each.
  static List<String> each(String text) {
    final m = _rx(r'\b((?:at\s+)?\d{1,2}(?:[:.]\d{2})?\s*(?:am|pm))((?:\s*(?:,|and|&)\s*(?:and\s+)?(?:at\s+)?\d{1,2}(?:[:.]\d{2})?\s*(?:am|pm))+)').firstMatch(text);
    if (m == null) return [text];
    final all = _rx(r'\d{1,2}(?:[:.]\d{2})?\s*(?:am|pm)').allMatches(m[0]!).map((x) => x[0]!);
    return [for (final t in all) text.replaceRange(m.start, m.end, 'at $t')];
  }

  /// The time in [text], or null when none was said.
  static Said? find(String text, DateTime now) {
    final got = <String, RegExpMatch>{};
    var rest = text;
    for (final MapEntry(key: k, value: rx) in _pieces.entries) {
      if (k == 'monthday' && got.containsKey('date') || k == 'day' && got.containsKey('after_tomorrow') || k == 'every_unit' && got.containsKey('every_n')) continue;
      final m = rx.firstMatch(rest);
      if (m == null) continue;
      if (k == 'every_day' && m[0]!.toLowerCase().startsWith('on') && !_rx(r'days\b|,|\sand\s').hasMatch(m[1]!)) continue; // "on Friday" is one Friday
      got[k] = m;
      rest = rest.replaceRange(m.start, m.end, '\x00');
    }
    if (got.isEmpty) return null;
    rest = rest.replaceAll('\x00', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (got['every_n'] case final m?) {
      final u = m[2]!.toLowerCase(), n = _count(m[1]);
      if (u.startsWith('d') || u.startsWith('w')) {
        final min = (n * (u.startsWith('w') ? 7 : 1)).round() * 1440;
        if (min < 1440 || min > 7 * 1440) return null;
        final t = _clock(got, '', true, now) ?? (9, 0);
        var at = DateTime(now.year, now.month, now.day, t.$1, t.$2);
        if (!at.isAfter(now)) at = DateTime(now.year, now.month, now.day + 1, t.$1, t.$2);
        return Said(at, rest, every: min);
      }
      if (u.startsWith('mo')) return null;
      final min = (n * (u.startsWith('h') ? 60 : 1)).round();
      return min < 1 ? null : Said(now.add(Duration(minutes: min)), rest, every: min);
    }
    final into = got['in'];
    var dayOff = 0;
    if (into != null) {
      final u = into[2]!.toLowerCase(), unit = u.startsWith('mi') ? 60 : u.startsWith('h') ? 3600 : u.startsWith('d') ? 86400 : u.startsWith('w') ? 604800 : 2592000;
      final secs = (_count(into[1]) * unit + (into[3] != null ? unit / 2 : 0) + _count(into[4]) * 60).round();
      if (secs <= 0) return null;
      if (unit < 86400 || !got.containsKey('clock')) return Said(now.add(Duration(seconds: secs)), rest, exact: unit < 86400, span: true);
      dayOff = secs ~/ 86400;
    }
    final part = got['part']?[1]?.toLowerCase() ?? '';
    var unit = '';
    if (got['every_unit'] case final m?) {
      unit = (m[1] ?? m[2] ?? m[3])!.toLowerCase();
      unit = const {'daily': 'day', 'weekly': 'week', 'monthly': 'month', 'hourly': 'hour', 'week day': 'weekday', 'weekdays': 'weekday', 'weekends': 'weekend'}[unit] ?? unit;
    }
    final again = unit.isNotEmpty || got.containsKey('every_day');
    final word = got['day']?[1]?.toLowerCase() ?? '';
    final otherDay = again || (got['day'] != null && word != 'today' && word != 'tonight') || got.containsKey('date') || got.containsKey('monthday') || got.containsKey('after_tomorrow') || dayOff > 0;
    final hm = _clock(got, word == 'tonight' ? 'night' : part, again, now, otherDay: otherDay);
    if (hm == null && got.containsKey('clock')) return null;
    final at = hm ?? (_parts[part.isNotEmpty ? part : unit] ?? 9, 0);
    DateTime on(DateTime d) => DateTime(d.year, d.month, d.day, at.$1, at.$2);
    DateTime plus(int n) => DateTime(now.year, now.month, now.day + n);
    final exact = hm != null || part.isNotEmpty || word == 'tonight';
    if (unit == 'hour') return Said(now.add(const Duration(hours: 1)), rest, every: 60);
    if (again) {
      var days = <int>[], month = 0, every = 1440;
      if (got['every_day'] case final m?) {
        days = {for (final x in _rx(_day).allMatches(m[1]!)) _dayIndex(x[0]!) + 1}.toList()..sort();
      } else if (unit == 'weekday') {
        days = [1, 2, 3, 4, 5];
      } else if (unit == 'weekend') {
        days = [6, 7];
      } else if (unit == 'week') {
        days = [got['day']?[3] != null ? _dayIndex(got['day']![3]!) + 1 : now.weekday];
      } else if (unit == 'month') {
        month = int.tryParse(got['monthday']?[1] ?? '') ?? now.day;
      } else if (unit == 'other day') {
        every = 2880;
      }
      for (var k = 0; k < 63; k++) {
        final d = on(plus(k));
        if (d.isAfter(now) && (month > 0 ? d.day == _onMonth(d.year, d.month, month).day : days.isEmpty || days.contains(d.weekday))) {
          return Said(d, rest, every: every, days: days, monthDay: month, exact: exact);
        }
      }
      return null;
    }
    if (got['date'] case final m?) {
      final month = monthNames.indexWhere((x) => x.toLowerCase().startsWith((m[1] ?? m[4])!.toLowerCase().substring(0, 3))) + 1, day = int.parse(m[2] ?? m[3]!);
      if (day < 1 || day > 31) return null;
      var d = on(_onMonth(int.tryParse(m[5] ?? '') ?? now.year, month, day));
      if (m[5] == null && !d.isAfter(now)) d = on(_onMonth(now.year + 1, month, day));
      return Said(d, rest, exact: exact);
    }
    if (got['monthday'] case final m?) {
      final day = int.parse(m[1]!);
      if (day < 1 || day > 31) return null;
      final d = on(_onMonth(now.year, now.month, day));
      return Said(d.isAfter(now) ? d : on(_onMonth(now.year, now.month + 1, day)), rest, exact: exact);
    }
    if (got.containsKey('after_tomorrow')) return Said(on(plus(2)), rest, exact: exact);
    if (dayOff > 0) return Said(on(plus(dayOff)), rest);
    if (got['day'] case final m?) {
      if (word == 'tomorrow') return Said(on(plus(1)), rest, exact: exact);
      if (word.isNotEmpty) {
        final t = exact ? at : (17, 0);
        var d = DateTime(now.year, now.month, now.day, t.$1, t.$2);
        if (word == 'tonight' && hm == null) d = DateTime(now.year, now.month, now.day, 20);
        if (t == (0, 0)) d = plus(1);
        return Said(d.isAfter(now) ? d : now.add(const Duration(minutes: 30)), rest, exact: exact);
      }
      var ahead = (_dayIndex(m[3]!) + 1 - now.weekday) % 7;
      if (ahead == 0 && ((m[2] ?? '').trim().toLowerCase() == 'next' || !on(now).isAfter(now) || hm == null)) ahead = 7;
      return Said(on(plus(ahead)), rest, exact: exact);
    }
    if (got['next'] case final m?) return Said(on(m[1]!.toLowerCase() == 'week' ? plus(7) : _onMonth(now.year, now.month + 1, now.day)), rest, exact: exact);
    if (hm != null || (got['part']?[0] ?? '').toLowerCase().startsWith('this')) return Said(on(now).isAfter(now) ? on(now) : on(plus(1)), rest);
    return null;
  }

  /// The hour a person means. "at 5" after lunch is 17:00; "every day at 6" is the morning; nobody means the middle of the night.
  static (int, int)? _clock(Map<String, RegExpMatch> got, String part, bool again, DateTime now, {bool otherDay = false}) {
    if (got['words'] case final m?) return m[1]!.toLowerCase() == 'midnight' ? (0, 0) : (12, 0);
    final m = got['clock'];
    if (m == null) return null;
    final raw = m[1] ?? m[4] ?? m[7]!;
    var h = int.parse(raw);
    final min = int.tryParse(m[2] ?? m[5] ?? m[8] ?? '0') ?? 0, ap = (m[3] ?? m[6] ?? '').toLowerCase().replaceAll('.', '');
    if (h > 23 || min > 59) return null;
    if (ap.isNotEmpty) return h > 12 ? (h, min) : (h % 12 + (ap == 'pm' ? 12 : 0), min);
    if (h > 12 || h == 0 || raw.startsWith('0')) return (h, min);
    h %= 12;
    if (part == 'morning') return (h, min);
    if (part.isNotEmpty) return (h + 12, min);
    if (again || otherDay) return (h < (again ? 6 : 7) ? h + 12 : h, min);
    for (final x in [h, h + 12]) {
      if ((x >= 6 || now.hour < 5) && (x > now.hour || (x == now.hour && min > now.minute))) return (x, min);
    }
    return (h < 7 ? h + 12 : h, min);
  }
}
