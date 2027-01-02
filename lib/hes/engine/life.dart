import 'dart:math';

/// Three things HES keeps for the player besides the plan: the PEOPLE who matter, the DECISIONS they made and what came
/// of them, and LETTERS from past them. All in `state.ext` (people, decisions, letters). Names and birthdays are the
/// player's own data: people and letters never leave the phone in a sync (HesSnapshot.phoneOnly).
class LifeBook {
  final Map<String, dynamic> ext;
  LifeBook(this.ext);

  static const maxPeople = 60, maxDecisions = 300, maxLetters = 60, day = 86400000;

  List<Map<String, dynamic>> _l(String k) => [for (final x in (ext[k] is List ? ext[k] as List : const [])) if (x is Map) x.cast<String, dynamic>()];
  static String _cut(String t, int n) => t.length > n ? t.substring(0, n) : t;
  static int _idSeq = Random().nextInt(1296);
  /// Counts on, so two things written in the same moment never share an id (the second was changed with the first).
  static String newId(String p, int now) => '$p${now.toRadixString(36)}${(_idSeq = (_idSeq + 1) % 1296).toRadixString(36).padLeft(2, '0')}';
  static String _n(String s) => s.toLowerCase().replaceAll(RegExp(r"[^a-z0-9' ]"), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  static const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

  // ── People ──

  List<Map<String, dynamic>> get people => _l('people');

  /// By full name, by who they are ("mom"), or by a first name only one person has.
  Map<String, dynamic>? person(String q) {
    final t = _n(q).replaceFirst(RegExp(r'^my '), ''), l = people;
    if (t.isEmpty) return null;
    final exact = l.where((p) => _n('${p['name']}') == t || p['who'] != null && _n('${p['who']}') == t).toList();
    if (exact.isNotEmpty) return exact.first;
    final first = l.where((p) => _n('${p['name']}').split(' ').first == t.split(' ').first && (t.split(' ').length == 1 || _n('${p['name']}').startsWith(t))).toList();
    return first.length == 1 ? first.single : null;
  }

  /// "12-25", "2001-12-25", "25 December", "Dec 25" → "12-25". Null when it is no date.
  static String? birthday(String raw) {
    final t = raw.trim().toLowerCase();
    var m = RegExp(r'^(?:\d{4}-)?(\d{1,2})-(\d{1,2})$').firstMatch(t);
    int? month = int.tryParse(m?.group(1) ?? ''), d = int.tryParse(m?.group(2) ?? '');
    if (m == null) {
      final i = _months.indexWhere((x) => RegExp('\\b${x.substring(0, 3).toLowerCase()}').hasMatch(t));
      m = RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)?\b').firstMatch(t);
      month = i < 0 ? null : i + 1;
      d = int.tryParse(m?.group(1) ?? '');
    }
    if (month == null || d == null || month < 1 || month > 12 || d < 1 || d > DateTime(2024, month + 1, 0).day) return null;
    return '${'$month'.padLeft(2, '0')}-${'$d'.padLeft(2, '0')}';
  }

  /// Adds someone, or changes what is known. Only the keys given are touched.
  Map<String, dynamic> keep(String name, {String? who, String? born, int? every, String? like, required int now}) {
    if (name.trim().isEmpty) throw ArgumentError('Who?');
    final l = people, had = person(name);
    if (had == null && l.length >= maxPeople) throw ArgumentError('I keep $maxPeople people at most. Take one out first.');
    final b = born == null || born.trim().isEmpty ? null : birthday(born);
    if (born != null && born.trim().isNotEmpty && b == null) throw ArgumentError('I did not understand that birthday. Say it like "12 March".');
    final p = {
      ...?had,
      if (had == null) ...{'id': newId('p', now), 'name': _cut(name.trim(), 60), 'at': now},
      if (who != null && who.trim().isNotEmpty) 'who': _cut(who.trim(), 40),
      'born': ?b,
      if (every != null) 'every': every.clamp(0, 365),
      if (like != null && like.trim().isNotEmpty) 'likes': [...((had?['likes'] as List?) ?? const []), _cut(like.trim(), 120)].take(20).toList(),
    };
    ext['people'] = had == null ? [...l, p] : [for (final x in l) x['id'] == had['id'] ? p : x];
    return p;
  }

  void _set(String key, String id, Map<String, dynamic> by) => ext[key] = [for (final x in _l(key)) x['id'] == id ? {...x, ...by} : x];
  void drop(String key, String id) => ext[key] = _l(key).where((x) => x['id'] != id).toList();

  void note(String id, String t, int now) {
    final p = people.where((x) => x['id'] == id).firstOrNull;
    if (p == null || t.trim().isEmpty) return;
    final l = [...((p['notes'] as List?) ?? const []), {'t': _cut(t.trim(), 240), 'at': now}];
    _set('people', id, {'notes': l.length > 30 ? l.sublist(l.length - 30) : l});
  }

  /// Something the player said they would do for someone.
  void promise(String id, String t, int? by, int now) {
    final p = people.where((x) => x['id'] == id).firstOrNull;
    if (p == null || t.trim().isEmpty) return;
    final open = [for (final x in ((p['promises'] as List?) ?? const [])) if (x is Map) x];
    _set('people', id, {'promises': [...open.skip(max(0, open.length - 19)), {'id': newId('w', now), 't': _cut(t.trim(), 200), 'by': ?by, 'at': now}]});
  }

  void kept(String id, String promise) {
    final p = people.where((x) => x['id'] == id).firstOrNull;
    if (p == null) return;
    _set('people', id, {'promises': [for (final x in ((p['promises'] as List?) ?? const [])) if ((x as Map)['id'] != promise) x]});
  }

  /// They were in touch: a message came from them, HES sent one, or the player said so. True when it is someone kept here.
  bool touch(String name, int at) {
    final p = person(name);
    if (p == null) return false;
    if (at > ((p['last'] as num?) ?? 0)) _set('people', '${p['id']}', {'last': at});
    return true;
  }

  static int daysTo(String born, DateTime now) {
    final m = int.parse(born.substring(0, 2)), d = int.parse(born.substring(3)), today = DateTime.utc(now.year, now.month, now.day);
    DateTime on(int y) => DateTime.utc(y, m, min(d, DateTime.utc(y, m + 1, 0).day)); // 29 February is the 28th in most years
    final next = on(now.year);
    return (next.isBefore(today) ? on(now.year + 1) : next).difference(today).inDays;
  }

  /// Everything about people that needs the player today, most important first.
  List<({String kind, String id, String promise, String title, String body})> due(DateTime now) {
    final ms = now.millisecondsSinceEpoch, out = <({String kind, String id, String promise, String title, String body})>[];
    for (final p in people) {
      final name = '${p['name']}', id = '${p['id']}', likes = ((p['likes'] as List?) ?? const []).join(', ');
      if (p['born'] is String) {
        final n = daysTo('${p['born']}', now);
        if (n == 0) out.insert(0, (kind: 'birthday', id: id, promise: '', title: 'It is $name\'s birthday', body: 'Want to write to them now?'));
        if (n == 5) out.add((kind: 'birthday', id: id, promise: '', title: '$name has a birthday in 5 days', body: likes.isEmpty ? 'Time to think of something small.' : 'They like: $likes.'));
      }
      for (final w in ((p['promises'] as List?) ?? const []).whereType<Map>()) {
        final by = (w['by'] as num?)?.toInt() ?? (w['at'] as num).toInt() + 3 * day;
        if (ms >= by - day) out.add((kind: 'promise', id: id, promise: '${w['id']}', title: 'You told $name you would do something', body: '${w['t']}'));
      }
      final every = (p['every'] as num?)?.toInt() ?? 0, last = (p['last'] as num?)?.toInt() ?? (p['at'] as num).toInt();
      if (every > 0 && ms - last > every * day) out.add((kind: 'quiet', id: id, promise: '', title: '${(ms - last) ~/ day} days without $name', body: 'You wanted to talk at least every $every days. ${_latest(p)}'));
    }
    return out;
  }

  static String _latest(Map p) {
    final n = ((p['notes'] as List?) ?? const []).whereType<Map>().lastOrNull;
    return n == null ? 'A short hello is enough.' : 'Last thing I know: ${n['t']}';
  }

  String about(Map p, DateTime now) => [
        '${p['name']}${p['who'] == null ? '' : ' (${p['who']})'}',
        if (p['born'] is String) 'birthday ${int.parse('${p['born']}'.substring(3))} ${_months[int.parse('${p['born']}'.substring(0, 2)) - 1]}',
        if (p['last'] != null) 'last contact ${max(0, (now.millisecondsSinceEpoch - (p['last'] as num).toInt()) ~/ day)} days ago',
        if (((p['every'] as num?) ?? 0) > 0) 'talk every ${p['every']} days',
        if (((p['likes'] as List?) ?? const []).isNotEmpty) 'likes ${(p['likes'] as List).join(', ')}',
        for (final w in ((p['promises'] as List?) ?? const []).whereType<Map>()) 'PROMISED: ${w['t']}',
        for (final n in ((p['notes'] as List?) ?? const []).whereType<Map>().toList().reversed.take(4)) 'note: ${n['t']}',
      ].join('; ');

  // ── Decisions ──

  List<Map<String, dynamic>> get decisions => _l('decisions');

  Map<String, dynamic> decide(String what, {String why = '', String expect = '', String instead = '', int days = 30, bool private = false, required int now}) {
    if (what.trim().isEmpty) throw ArgumentError('What did you decide?');
    final d = {
      'id': newId('d', now), 'what': _cut(what.trim(), 240), 'why': _cut(why.trim(), 400), 'expect': _cut(expect.trim(), 240), 'instead': _cut(instead.trim(), 240), //
      'at': now, 'back': now + days.clamp(1, 730) * day, if (private) 'private': true,
    }..removeWhere((_, v) => v == '');
    final l = [...decisions, d];
    ext['decisions'] = l.length > maxDecisions ? l.sublist(l.length - maxDecisions) : l;
    return d;
  }

  Map<String, dynamic>? decision(String q) {
    final t = _n(q), l = decisions;
    return l.where((d) => d['id'] == q).firstOrNull ?? (t.isEmpty ? null : l.reversed.where((d) => _n('${d['what']}').contains(t)).firstOrNull);
  }

  void judge(String id, String result, {String lesson = '', required int now}) => _set('decisions', id, {
        if (result == 'later') 'back': now + 14 * day else ...{'result': result == 'yes' ? 'yes' : result == 'no' ? 'no' : 'mixed', 'judged': now},
        if (lesson.trim().isNotEmpty) 'lesson': _cut(lesson.trim(), 240),
      });

  Map<String, dynamic>? checkBack(DateTime now) => decisions.where((d) => d['result'] == null && now.millisecondsSinceEpoch >= (d['back'] as num)).firstOrNull;

  /// How often their own calls were right, once there are enough to say so.
  String get record {
    final l = decisions.where((d) => d['result'] != null).toList();
    if (l.length < 4) return '';
    int n(String r) => l.where((d) => d['result'] == r).length;
    return '${n('yes')} of ${l.length} decisions were right${n('mixed') == 0 ? '' : ', ${n('mixed')} mixed'}.';
  }

  static String decisionLine(Map d) {
    final t = DateTime.fromMillisecondsSinceEpoch((d['at'] as num).toInt());
    return '${t.year}-${'${t.month}'.padLeft(2, '0')}-${'${t.day}'.padLeft(2, '0')}: ${d['what']}${d['why'] == null ? '' : ' BECAUSE ${d['why']}'}${d['instead'] == null ? '' : ' INSTEAD OF ${d['instead']}'}'
        '${d['expect'] == null ? '' : ' EXPECTED ${d['expect']}'}${d['result'] == null ? '' : ' → ${switch (d['result']) { 'yes' => 'was right', 'no' => 'was wrong', _ => 'was mixed' }}'}${d['lesson'] == null ? '' : ' LESSON ${d['lesson']}'}';
  }

  // ── Letters from past them ──

  List<Map<String, dynamic>> get letters => _l('letters');

  /// [when]: a date ("2027-06-01"), "bad_day" or "rank_up".
  Map<String, dynamic> write(String text, String when, {required int now}) {
    final t = text.trim(), d = DateTime.tryParse(when);
    if (t.isEmpty) throw ArgumentError('What should it say?');
    if (d == null && when != 'bad_day' && when != 'rank_up') throw ArgumentError('When should you get it: a date, on a bad day, or when you rank up?');
    if (d != null && d.millisecondsSinceEpoch <= now) throw ArgumentError('That date is already past.');
    final x = {'id': newId('l', now), 'text': _cut(t, 2000), 'when': when, 'at': now}, l = [...letters, x];
    // Opened ones make room first: one that still waits is never lost.
    while (l.length > maxLetters) {
      final i = l.indexWhere((y) => y['opened'] != null);
      if (i < 0) throw ArgumentError('$maxLetters messages are waiting already.');
      l.removeAt(i);
    }
    ext['letters'] = l;
    return x;
  }

  Map<String, dynamic>? letterFor(DateTime now, {bool badDay = false, bool rankUp = false}) => letters.where((x) {
        if (x['opened'] != null) return false;
        final when = '${x['when']}', d = DateTime.tryParse(when);
        // Written today for a bad day is not from the past yet.
        return d != null ? !now.isBefore(d) : now.millisecondsSinceEpoch - (x['at'] as num) > day && (when == 'bad_day' && badDay || when == 'rank_up' && rankUp);
      }).firstOrNull;

  void open(String id, int now) => _set('letters', id, {'opened': now});

  // ── What the brain gets every time ──

  String brief(DateTime now) {
    final d = due(now), last = decisions.reversed.take(4).toList(), lessons = [for (final x in decisions.reversed) if (x['lesson'] != null) '${x['lesson']}'].take(3);
    return [
      if (people.isNotEmpty) 'PEOPLE THEY KEEP: ${people.take(20).map((p) => '${p['name']}${p['who'] == null ? '' : ' (${p['who']})'}').join(', ')}.${d.isEmpty ? '' : ' NOW: ${d.take(3).map((x) => '${x.title}: ${x.body}').join(' | ')}'}',
      if (last.isNotEmpty) 'THEIR LAST DECISIONS: ${last.map(decisionLine).join(' | ')}. $record${lessons.isEmpty ? '' : ' They learned: ${lessons.join(' | ')}.'} When they are about to do the opposite, remind them of their own reason.',
    ].join('\n');
  }
}
