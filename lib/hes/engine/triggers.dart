/// WHAT A POPUP OR A JOB CAN WAIT FOR, besides a time. The same kinds are fired by HesTriggers in HesPlaces.kt.
class Trigger {
  static const kinds = {
    'arrive': 'when you get to',
    'leave': 'when you leave',
    'charge_on': 'when you plug the phone in',
    'charge_off': 'when you take it off charge',
    'headphones_on': 'when your headphones connect',
    'headphones_off': 'when your headphones disconnect',
  };

  static bool needsPlace(String kind) => kind == 'arrive' || kind == 'leave';

  /// Reads `{"kind":"arrive","place":"school"}` as the brain or an add-on wrote it. [place] finds a known place.
  /// Null when there is none; throws [ArgumentError] with a plain reason when it cannot work.
  static Map<String, dynamic>? parse(Object? raw, ({String id, String name})? Function(String name) place) {
    if (raw is! Map) return null;
    final kind = '${raw['kind'] ?? raw['on'] ?? ''}'.trim().toLowerCase();
    if (kind.isEmpty) return null;
    if (!kinds.containsKey(kind)) throw ArgumentError('I cannot wait for "$kind". I can wait for: ${kinds.keys.join(', ')}.');
    if (!needsPlace(kind)) return {'kind': kind};
    final name = '${raw['placeName'] ?? raw['place'] ?? ''}'.trim();
    final p = place('${raw['place'] ?? ''}'.trim()) ?? place(name);
    if (p == null) throw ArgumentError(name.isEmpty ? 'Which place?' : 'I do not know where "$name" is yet. Say "this is $name" when you are there, or "save $name" and I look it up.');
    return {'kind': kind, 'place': p.id, 'placeName': p.name};
  }

  static String label(Object? w) => w is Map ? '${kinds['${w['kind']}'] ?? 'later'}${w['placeName'] == null ? '' : ' ${w['placeName']}'}' : '';
}
