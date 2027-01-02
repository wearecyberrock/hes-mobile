import 'dart:convert';

/// HES POPUPS: reminders and alerts that HES, the Core or an add-on sets, shown at a set time even while HES is
/// closed, and harder to ignore each time they are ignored.
///
/// This file checks a popup design (from the brain's `alert` action, an add-on's `hesAlert(...)`, or the Popups
/// screen) into the exact JSON the Android side runs (`HesAlerts.kt` + `AlertLadder.kt`):
///
/// ```
/// {id, title, body?, tag?, style: banner|card|full, color?, bg?, at (ms) | 0, every (min), after (min),
///  window "HH:MM-HH:MM"?, days [1-7]?, until (ms)?, done: ack|day|end,
///  buttons [{id, label, as: done|ignore|snooze|open, min?, log?}], hard {wait s, hold s, type "phrase"},
///  escalate {on, factor, min, max}, voice, vibrate, sound, watch [packages], owner, ownerName, addon?}
/// ```
///
/// Escalation (on by default): every ignore (closed without doing it, timed out, or a watched app opened while it
/// waits) is one level up, to `max`: it comes back sooner (gap × factor^level, never under `min` minutes), looks
/// harder (banner → card → full screen), its buttons wait 5 s longer a level, it vibrates from level 1 and talks
/// from level 2. A "done" button drops it back to level 0.
class AlertSpec {
  AlertSpec._();

  static const styles = ['banner', 'card', 'full'];
  static const buttonKinds = {'done', 'ignore', 'snooze', 'open'};
  static const doneModes = {'ack', 'day', 'end'};
  static const maxAll = 40;
  static const maxPerAddon = 6;
  static const addonMinGap = 5; // minutes: an add-on can never pop up more often than this
  static const colors = {
    'blue': '#4FC3F7',
    'gold': '#FFD54F',
    'red': '#FF5252',
    'green': '#69F0AE',
    'purple': '#B388FF',
    'orange': '#FFAB40',
    'pink': '#FF80AB',
    'white': '#E6F7FF',
  };

  static String _cut(Object? v, int n) {
    final t = '${v ?? ''}'.trim();
    return t.length > n ? t.substring(0, n) : t;
  }

  static String slug(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');

  /// "#RRGGBB", "#AARRGGBB" or a colour name, else null.
  static String? color(Object? v) {
    final t = '${v ?? ''}'.trim().toLowerCase();
    if (colors.containsKey(t)) return colors[t];
    if (RegExp(r'^#([0-9a-f]{6}|[0-9a-f]{8})$').hasMatch(t)) return t.toUpperCase();
    return null;
  }

  static int? _hm(Object? v) {
    final m = RegExp(r'^\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*$', caseSensitive: false).firstMatch('${v ?? ''}');
    if (m == null) return null;
    var h = int.parse(m.group(1)!);
    final mi = int.tryParse(m.group(2) ?? '0') ?? 0;
    final ap = m.group(3)?.toLowerCase();
    if (ap == 'pm' && h < 12) h += 12;
    if (ap == 'am' && h == 12) h = 0;
    if (h > 23 || mi > 59) return null;
    return h * 60 + mi;
  }

  static String _fmt(int minute) => '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

  /// When it first shows, in ms: `at` as ms, an ISO time, or "HH:MM" (the next one); or `in` minutes from now.
  /// 0 = no time of its own (watch-only). Null when nothing says.
  static int? firstAt(Map raw, DateTime now) {
    final inMin = raw['in'] ?? raw['in_minutes'] ?? raw['minutes'];
    if (inMin != null) {
      final m = inMin is num ? inMin.toDouble() : double.tryParse('$inMin');
      if (m != null && m >= 0) return now.add(Duration(seconds: (m * 60).round())).millisecondsSinceEpoch;
    }
    final at = raw['at'] ?? raw['time'];
    if (at == null || '$at'.trim().isEmpty) return null;
    if (at is num) return at <= 0 ? 0 : at.toInt();
    final iso = DateTime.tryParse('$at');
    if (iso != null) return iso.millisecondsSinceEpoch;
    final hm = _hm(at);
    if (hm == null) return null;
    var t = DateTime(now.year, now.month, now.day, hm ~/ 60, hm % 60);
    if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
    return t.millisecondsSinceEpoch;
  }

  static const _dayNames = {'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6, 'sun': 7};

  static List<int> days(Object? v) {
    final list = v is List ? v : (v is String ? v.split(RegExp(r'[,\s]+')) : const []);
    final out = <int>{};
    for (final d in list) {
      final t = '$d'.trim().toLowerCase();
      if (t == 'weekdays') out.addAll([1, 2, 3, 4, 5]);
      if (t == 'weekends') out.addAll([6, 7]);
      final n = int.tryParse(t) ?? _dayNames[t.length >= 3 ? t.substring(0, 3) : t];
      if (n != null && n >= 1 && n <= 7) out.add(n);
    }
    final l = out.toList()..sort();
    return l.length == 7 ? const [] : l;
  }

  /// "08:00-22:00" (or "8am-10pm"), else null.
  static String? window(Object? v) {
    final p = '${v ?? ''}'.split(RegExp(r'\s*(?:-|–|to)\s*'));
    if (p.length != 2) return null;
    final a = _hm(p[0]), b = _hm(p[1]);
    if (a == null || b == null || a == b) return null;
    return '${_fmt(a)}-${_fmt(b)}';
  }

  static final _pkg = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$');

  static List<Map<String, dynamic>> buttons(Object? v, {int snooze = 0}) {
    final out = <Map<String, dynamic>>[];
    final ids = <String>{};
    for (final b in (v is List ? v : const [])) {
      if (out.length >= 3) break;
      final m = b is Map ? b : {'label': b};
      final label = _cut(m['label'] ?? m['text'] ?? m['id'], 24);
      if (label.isEmpty) continue;
      var kind = '${m['as'] ?? m['does'] ?? m['kind'] ?? ''}'.toLowerCase();
      if (!buttonKinds.contains(kind)) {
        final l = label.toLowerCase();
        kind = RegExp(r'snooze|later|\bmin\b|minutes').hasMatch(l)
            ? 'snooze'
            : RegExp(r'^(skip|ignore|no|not now|dismiss)').hasMatch(l)
                ? 'ignore'
                : RegExp(r'^open').hasMatch(l)
                    ? 'open'
                    : 'done';
      }
      var id = slug('${m['id'] ?? label}');
      if (id.isEmpty) id = 'b${out.length}';
      while (ids.contains(id)) {
        id = '$id-${out.length}';
      }
      ids.add(id);
      final btn = <String, dynamic>{'id': id, 'label': label, 'as': kind};
      if (kind == 'snooze') btn['min'] = ((m['min'] ?? m['minutes']) is num ? (m['min'] ?? m['minutes']) as num : 10).toInt().clamp(1, 240);
      final log = m['log'];
      if (log is Map && log.isNotEmpty) {
        btn['log'] = {for (final e in log.entries.take(6)) slug('${e.key}').replaceAll('-', '_'): e.value is num ? e.value : _cut(e.value, 60)};
      }
      out.add(btn);
    }
    if (out.isEmpty) {
      out.add({'id': 'done', 'label': 'DONE', 'as': 'done'});
      if (snooze > 0) out.add({'id': 'snooze', 'label': '$snooze MIN', 'as': 'snooze', 'min': snooze.clamp(1, 240)});
    }
    return out;
  }

  /// Checks a popup design. Throws [ArgumentError] with a plain reason when it cannot be one.
  /// [owner] "hes" or "addon:<id>"; an add-on's popups have their id prefixed with its own, and can never pop up
  /// more often than every [addonMinGap] minutes. [watch] = package names already resolved from app names.
  static Map<String, dynamic> clean(
    Map raw, {
    required DateTime now,
    String owner = 'hes',
    String ownerName = 'HES',
    List<String>? watch,
  }) {
    final fromAddon = owner.startsWith('addon:');
    final title = _cut(raw['title'] ?? raw['name'] ?? raw['text'], 80);
    if (title.isEmpty) throw ArgumentError('A popup needs a title (what it says).');
    final body = _cut(raw['body'] ?? raw['message'] ?? raw['note'], 600);
    var id = slug(_cut(raw['id'] ?? title, 60));
    if (id.isEmpty) id = 'popup-${now.millisecondsSinceEpoch}';
    final prefix = fromAddon ? '${owner.substring(6)}:' : '';
    if (fromAddon && !id.startsWith(prefix)) id = '$prefix$id';

    var every = _minutes(raw['every'] ?? raw['repeat'] ?? raw['every_minutes']);
    // Days of the week mean again and again, also when whoever wrote it forgot to say "every".
    if (every == 0 && raw['days'] != null && raw['when'] is! Map && '${raw['days']}' != '[]' && (raw['days'] is List || raw['days'] is String)) every = 1440;
    final monthDay = ((raw['monthDay'] ?? raw['month_day']) is num ? (raw['monthDay'] ?? raw['month_day']) as num : 0).toInt().clamp(0, 31);
    if (monthDay > 0) every = 1440; // the phone rings it only on that day of the month
    final minGap = fromAddon ? addonMinGap : 1;
    if (every > 0 && every < minGap) every = minGap;
    final pkgs = <String>{
      for (final p in (watch ?? (raw['watch'] is List ? raw['watch'] as List : const [])).map((x) => '$x'.trim()))
        if (_pkg.hasMatch(p)) p,
    }.take(10).toList();
    var at = firstAt(raw, now);
    if (at == null) at = (every > 0 || pkgs.isEmpty) ? now.add(const Duration(seconds: 5)).millisecondsSinceEpoch : 0;
    if (at > 0 && at < now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch) {
      throw ArgumentError('That time has passed.');
    }
    // "Mondays at 9" on a Saturday: "9:00" is the next one, a Sunday. It goes on to Monday at the same hour (the phone went to midnight).
    final onDays = days(raw['days']);
    if (at > 0 && every > 0 && every % 1440 == 0 && monthDay == 0 && onDays.isNotEmpty) {
      var d = DateTime.fromMillisecondsSinceEpoch(at);
      while (!onDays.contains(d.weekday)) {
        d = DateTime(d.year, d.month, d.day + 1, d.hour, d.minute);
      }
      at = d.millisecondsSinceEpoch;
    }
    if (at > now.add(const Duration(days: 366)).millisecondsSinceEpoch) throw ArgumentError('That is more than a year away.');

    final style = styles.contains('${raw['style']}') ? '${raw['style']}' : (raw['full'] == true ? 'full' : 'card');
    final hardRaw = raw['hard'];
    final hard = <String, dynamic>{};
    if (hardRaw == true) {
      hard['wait'] = 10;
      hard['hold'] = 2;
    } else if (hardRaw is Map) {
      final w = (hardRaw['wait'] is num ? hardRaw['wait'] as num : 0).toInt().clamp(0, 120);
      final h = (hardRaw['hold'] is num ? hardRaw['hold'] as num : 0).toInt().clamp(0, 10);
      final t = _cut(hardRaw['type'] ?? hardRaw['phrase'], 60);
      if (w > 0) hard['wait'] = w;
      if (h > 0) hard['hold'] = h;
      if (t.isNotEmpty) hard['type'] = t;
    }
    final escRaw = raw['escalate'];
    final escOn = escRaw is bool ? escRaw : (escRaw is Map ? escRaw['on'] != false : true);
    final esc = <String, dynamic>{
      'on': escOn,
      'factor': ((escRaw is Map && escRaw['factor'] is num) ? (escRaw['factor'] as num).toDouble() : 0.5).clamp(0.1, 1.0),
      'min': ((escRaw is Map && escRaw['min'] is num) ? (escRaw['min'] as num).toInt() : 5).clamp(minGap, 24 * 60),
      'max': ((escRaw is Map && escRaw['max'] is num) ? (escRaw['max'] as num).toInt() : 3).clamp(0, 5),
    };
    final done = doneModes.contains('${raw['done']}') ? '${raw['done']}' : (every > 0 ? 'ack' : 'end');
    var after = raw['after'] == null ? (escOn || hard.isNotEmpty ? 15 : 0) : _minutes(raw['after']);
    if (after > 0 && after < minGap) after = minGap;
    final snooze = _minutes(raw['snooze']);
    final out = <String, dynamic>{
      'id': id,
      'title': title,
      if (body.isNotEmpty) 'body': body,
      'tag': _cut(raw['tag'] ?? (fromAddon ? ownerName : 'REMINDER'), 24).toUpperCase(),
      'style': style,
      'color': color(raw['color'] ?? raw['accent']) ?? (style == 'full' ? colors['red'] : colors['blue']),
      if (color(raw['bg']) != null) 'bg': color(raw['bg']),
      'at': at,
      'every': every,
      'after': after,
      if (window(raw['window'] ?? raw['hours']) != null) 'window': window(raw['window'] ?? raw['hours']),
      if (monthDay > 0) 'monthDay': monthDay else if (days(raw['days']).isNotEmpty) 'days': days(raw['days']),
      if (raw['until'] != null && firstAt({'at': raw['until']}, now) != null) 'until': firstAt({'at': raw['until']}, now),
      'done': done,
      'buttons': buttons(raw['buttons'], snooze: snooze),
      if (hard.isNotEmpty) 'hard': hard,
      'escalate': esc,
      'voice': raw['voice'] == true || raw['speak'] == true,
      'vibrate': raw['vibrate'] != false,
      'sound': raw['sound'] != false,
      if (pkgs.isNotEmpty) 'watch': pkgs,
      'owner': owner,
      'ownerName': _cut(ownerName, 40),
      if (raw['addon'] != null && '${raw['addon']}'.trim().isNotEmpty) 'addon': _cut(raw['addon'], 60),
      'createdAt': now.millisecondsSinceEpoch,
    };
    return out;
  }

  static int _minutes(Object? v) {
    if (v == null) return 0;
    if (v is num) return v.toInt().clamp(0, 7 * 24 * 60);
    final t = '$v'.trim().toLowerCase();
    final m = RegExp(r'^(\d+(?:\.\d+)?)\s*(m|min|mins|minutes?|h|hr|hrs|hours?|d|days?)?$').firstMatch(t);
    if (m == null) {
      return switch (t) { 'hourly' => 60, 'daily' => 1440, _ => 0 };
    }
    final n = double.parse(m.group(1)!);
    final u = m.group(2) ?? 'm';
    final mins = u.startsWith('h') ? n * 60 : (u.startsWith('d') ? n * 1440 : n);
    return mins.round().clamp(0, 7 * 24 * 60);
  }

  /// Native list JSON → maps (bad JSON → empty).
  static List<Map<String, dynamic>> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    } catch (_) {
      return const [];
    }
  }

  static Map<String, dynamic> stateOf(Map a) => (a['state'] as Map?)?.cast<String, dynamic>() ?? const {};

  /// One line per popup, for the brain and the Popups screen.
  static String line(Map a, {DateTime? now}) {
    final st = stateOf(a);
    final next = (st['next'] as num?)?.toInt() ?? 0;
    final when = st['ended'] == true
        ? 'finished'
        : next > 0
            ? 'next ${_when(DateTime.fromMillisecondsSinceEpoch(next), now ?? DateTime.now())}'
            : (a['watch'] != null ? 'waits for a watched app' : 'not scheduled');
    final every = (a['every'] as num?)?.toInt() ?? 0;
    return '${a['id']}: "${a['title']}" (${a['style']}, ${every > 0 ? 'every ${_dur(every)}' : 'once'}'
        '${a['window'] != null ? ' ${a['window']}' : ''}; level ${st['level'] ?? 0}, ignored ${st['ignored'] ?? 0}×; $when'
        '${a['watch'] != null ? '; watches ${(a['watch'] as List).join(', ')}' : ''}; by ${a['ownerName'] ?? a['owner']})';
  }

  static String _dur(int m) => m % 1440 == 0 ? '${m ~/ 1440} d' : (m % 60 == 0 ? '${m ~/ 60} h' : '$m min');

  static String _when(DateTime t, DateTime now) {
    final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final d = DateTime(t.year, t.month, t.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    return d == 0 ? 'today $hm' : (d == 1 ? 'tomorrow $hm' : '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} $hm');
  }

  /// What the owner did, from the native event queue, as a short sentence.
  static String eventLine(Map ev) {
    final t = '"${ev['title']}"';
    final lv = (ev['level'] as num?)?.toInt() ?? 0;
    return switch ('${ev['kind']}') {
      'done' => 'Done: $t${'${ev['detail']}'.isNotEmpty && ev['detail'] != 'done' ? ' (${ev['detail']})' : ''}',
      'snooze' => 'Snoozed: $t',
      'ignored' => 'Ignored: $t (${ev['detail']}) → level $lv',
      'wrong' => 'Caught: $t (${ev['detail']}) → level $lv',
      'shown' => 'Shown: $t (level $lv)',
      _ => '${ev['kind']}: $t',
    };
  }
}
