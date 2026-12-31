/// ONE MANAGER FOR POPUPS HES STARTS BY ITSELF. Reminders, alarms and jobs the player set are theirs and always show.
/// Everything HES decides to say on its own (slipping, comeback, patterns, trips, add-on tips) passes here first:
/// quiet hours, a daily limit, a gap between two, and it learns which kinds the player keeps closing.
class Nudges {
  final Map<String, dynamic> ext;
  Nudges(this.ext);

  Map<String, dynamic> get _c {
    final c = ext['nudges'];
    if (c is Map<String, dynamic>) return c;
    return ext['nudges'] = c is Map ? c.cast<String, dynamic>() : <String, dynamic>{};
  }

  bool get quietOn => _c['quiet'] != false;
  set quietOn(bool v) => _c['quiet'] = v;
  int get from => (_c['from'] as num?)?.toInt() ?? 22 * 60 + 30;
  int get to => (_c['to'] as num?)?.toInt() ?? 6 * 60 + 30;
  void setQuiet(int from, int to) {
    _c['from'] = from.clamp(0, 1439);
    _c['to'] = to.clamp(0, 1439);
  }

  int get perDay => (_c['perDay'] as num?)?.toInt() ?? 6;
  set perDay(int v) => _c['perDay'] = v.clamp(0, 30);
  int get gapMin => (_c['gap'] as num?)?.toInt() ?? 45;
  set gapMin(int v) => _c['gap'] = v.clamp(5, 600);

  bool quiet(DateTime now) {
    if (!quietOn || from == to) return false;
    final m = now.hour * 60 + now.minute;
    return from < to ? m >= from && m < to : m >= from || m < to;
  }

  List<Map> get _log => (_c['log'] is List ? _c['log'] as List : const []).whereType<Map>().toList();

  /// Whether HES may speak up about [kind] now; else why not. [urgent] skips the limit and the gap, never quiet hours.
  /// When the quiet hours that hold now are over.
  DateTime quietEnds(DateTime now) {
    final m = now.hour * 60 + now.minute;
    return DateTime(now.year, now.month, now.day + (m >= to ? 1 : 0), to ~/ 60, to % 60);
  }

  String? refuse(String kind, DateTime now, {bool urgent = false}) {
    if (quiet(now)) return 'quiet hours';
    if (muted.contains(kind)) return 'turned off';
    if (urgent) return null;
    final day = '${now.year}-${now.month}-${now.day}', today = _log.where((x) => x['day'] == day).toList();
    if (today.length >= perDay) return 'the limit for today is reached';
    final last = _log.isEmpty ? 0 : (_log.last['at'] as num).toInt();
    if (now.millisecondsSinceEpoch - last < gapMin * 60000) return 'too soon after the last one';
    // Closed again and again: HES asks for that kind less often, but never drops it without being told.
    final c = closedInARow(kind);
    if (c >= 3) {
      final lastOf = _log.where((x) => x['kind'] == kind).lastOrNull;
      final days = c >= 6 ? 7 : 2;
      if (lastOf != null && now.millisecondsSinceEpoch - (lastOf['at'] as num) < days * 86400000) return 'they keep closing it';
    }
    return null;
  }

  void shown(String kind, DateTime now) {
    final l = [..._log, {'kind': kind, 'at': now.millisecondsSinceEpoch, 'day': '${now.year}-${now.month}-${now.day}'}];
    _c['log'] = l.length > 120 ? l.sublist(l.length - 120) : l;
  }

  /// What they did with the last one of [kind]: [used] = tapped it or did it, false = closed it.
  void answered(String kind, {required bool used}) {
    final l = _log;
    for (final x in l.reversed) {
      if (x['kind'] == kind && x['used'] == null) {
        x['used'] = used;
        break;
      }
    }
    _c['log'] = l;
  }

  int closedInARow(String kind) {
    var n = 0;
    for (final x in _log.reversed.where((x) => x['kind'] == kind)) {
      if (x['used'] == null) continue;
      if (x['used'] == true) break;
      n++;
    }
    return n;
  }

  Set<String> get muted => {for (final k in (_c['muted'] is List ? _c['muted'] as List : const [])) '$k'};
  void mute(String kind, bool on) {
    final m = muted;
    on ? m.add(kind) : m.remove(kind);
    _c['muted'] = m.toList();
  }

  int todayCount(DateTime now) => _log.where((x) => x['day'] == '${now.year}-${now.month}-${now.day}').length;
}
