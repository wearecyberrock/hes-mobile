/// WHAT A POPUP OR A JOB CAN WAIT FOR, besides a time, and the extra rules that must hold at that moment.
/// The same kinds and rules are checked by HesTriggers and TriggerRules in HesPlaces.kt.
class Trigger {
  static const kinds = {
    'arrive': 'when you get to',
    'leave': 'when you leave',
    'charge_on': 'when you plug the phone in',
    'charge_off': 'when you take it off charge',
    'headphones_on': 'when your headphones connect',
    'headphones_off': 'when your headphones disconnect',
    'battery_low': 'when the battery is low',
    'message': 'when a message comes',
    'event': 'before something in your calendar',
    'slipping': 'when you start slipping',
    'wake': 'when you wake up',
  };

  static bool needsPlace(String kind) => kind == 'arrive' || kind == 'leave';

  /// Reads `{"kind":"arrive","place":"school","if":{"between":"12:00-18:00"}}` as the brain or an add-on wrote it.
  /// [place] finds a known place. Null when there is none; throws [ArgumentError] with a plain reason when it cannot work.
  static Map<String, dynamic>? parse(Object? raw, ({String id, String name})? Function(String name) place) {
    if (raw is! Map) return null;
    final kind = '${raw['kind'] ?? raw['on'] ?? ''}'.trim().toLowerCase();
    if (kind.isEmpty) return null;
    if (!kinds.containsKey(kind)) throw ArgumentError('I cannot wait for "$kind". I can wait for: ${kinds.keys.join(', ')}.');
    ({String id, String name}) known(Object? p, String other) {
      final q = '${p ?? ''}'.trim(), name = other.isEmpty ? q : other;
      return place(q) ??
          place(name) ??
          (throw ArgumentError(name.isEmpty ? 'Which place?' : 'I do not know where "$name" is yet. Say "this is $name" when you are there, or "save $name" and I look it up.'));
    }

    String words(String k) {
      final t = '${raw[k] ?? ''}'.trim().toLowerCase();
      return t.length > 60 ? t.substring(0, 60) : t;
    }

    final out = <String, dynamic>{'kind': kind};
    if (needsPlace(kind)) {
      final p = known(raw['place'], '${raw['placeName'] ?? ''}'.trim());
      out.addAll({'place': p.id, 'placeName': p.name});
    }
    if (kind == 'message') {
      for (final k in const ['from', 'has', 'app']) {
        if (words(k).isNotEmpty) out[k] = words(k);
      }
      if (out.length == 1) throw ArgumentError('A message from who, or with which word in it?');
    }
    if (kind == 'event') {
      if (words('has').isNotEmpty) out['has'] = words('has');
      out['before'] = ((raw['before'] as num?)?.toInt() ?? 15).clamp(1, 720);
    }
    final rules = _rules(raw['if'], known);
    if (rules.isNotEmpty) out['if'] = rules;
    return out;
  }

  static Map<String, dynamic> _rules(Object? raw, ({String id, String name}) Function(Object? p, String other) known) {
    if (raw is! Map) return const {};
    final out = <String, dynamic>{};
    final b = RegExp(r'^\s*(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})\s*$').firstMatch('${raw['between'] ?? ''}');
    if (b != null) {
      int m(int i) => (int.parse(b.group(i)!) * 60 + int.parse(b.group(i + 1)!)).clamp(0, 1439);
      out.addAll({'from': m(1), 'to': m(3)});
    } else if (raw['between'] != null) {
      throw ArgumentError('Write the hours like 08:00-17:30.');
    } else if (raw['from'] is num && raw['to'] is num) {
      out.addAll({'from': (raw['from'] as num).toInt(), 'to': (raw['to'] as num).toInt()}); // already read once
    }
    final days = [for (final d in (raw['days'] is List ? raw['days'] as List : const [])) if (d is num && d >= 1 && d <= 7) d.toInt()];
    if (days.isNotEmpty) out['days'] = days;
    if ('${raw['at'] ?? ''}'.trim().isNotEmpty) {
      final p = known(raw['at'], '${raw['atName'] ?? ''}'.trim());
      out.addAll({'at': p.id, 'atName': p.name});
    }
    for (final k in const ['charging', 'headphones']) {
      if (raw[k] is bool) out[k] = raw[k];
    }
    return out;
  }

  static String _hm(int m) => '${'${m ~/ 60}'.padLeft(2, '0')}:${'${m % 60}'.padLeft(2, '0')}';
  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static String label(Object? w) {
    if (w is! Map) return '';
    final r = w['if'] is Map ? w['if'] as Map : const {};
    final base = switch (w['kind']) {
      'message' => 'when ${w['from'] == null ? 'a message comes' : '${w['from']} writes'}${w['app'] == null ? '' : ' on ${w['app']}'}${w['has'] == null ? '' : ' about "${w['has']}"'}',
      'event' => '${w['before'] ?? 15} min before ${w['has'] == null ? 'anything in your calendar' : '"${w['has']}"'}',
      final k => '${kinds['$k'] ?? 'later'}${w['placeName'] == null ? '' : ' ${w['placeName']}'}',
    };
    return [
      base,
      if (r['from'] is num && r['to'] is num) 'between ${_hm((r['from'] as num).toInt())} and ${_hm((r['to'] as num).toInt())}',
      if (r['days'] is List) 'on ${(r['days'] as List).map((d) => _days[(d as num).toInt() - 1]).join(', ')}',
      if (r['atName'] != null) 'while at ${r['atName']}',
      if (r['charging'] is bool) r['charging'] == true ? 'while charging' : 'while not charging',
      if (r['headphones'] is bool) r['headphones'] == true ? 'with headphones on' : 'without headphones',
    ].join(', ');
  }
}
