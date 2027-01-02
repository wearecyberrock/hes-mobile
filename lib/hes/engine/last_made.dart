// What the last answer set (a reminder or an alarm), so that "make it 11" and "cancel that" right after it are about
// that one thing. Without this "cancel that" only stopped the voice, and "make it 11" left the old reminder standing.
import '../brain/when.dart';

class LastMade {
  final String kind; // alert | alarm
  final String id;
  final String title;
  final DateTime? at; // null: it waits for a place, a person or an app
  final Map<String, dynamic> args; // what it was set with
  final DateTime setAt;
  const LastMade({required this.kind, required this.id, required this.title, required this.at, this.args = const {}, required this.setAt});

  static const fresh = Duration(minutes: 10);

  static const _lead = r"^(?:(?:no|nah|ok(?:ay)?|actually|sorry|wait|oh|hmm|hes|please)[,.!]?\s+)*";
  static const _tail = r"(?:\s+(?:instead|please|now|thanks|thank you|for me))*[.!]*$";
  static final _cancel = RegExp('$_lead(?:cancel|delete|remove|forget|scrap|drop)\\s+(?:that|it|this)(?:\\s+(?:one|reminder|alarm))?$_tail', caseSensitive: false);
  static final _move = RegExp('$_lead(?:make|change|move|set|push|switch)\\s+(?:it|that)\\s+(?:to\\s+|for\\s+|at\\s+)?(.+?)$_tail', caseSensitive: false);
  static final _clock = RegExp(r"^(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.?|p\.m\.?)?(?:\s*o'?\s*clock)?$", caseSensitive: false);

  /// What [words] want with this one: 'cancel', the new time, or null when they are about something else.
  Object? wants(String words, DateTime now) {
    final t = words.trim();
    if (now.difference(setAt) > fresh) return null;
    if (_cancel.hasMatch(t)) return 'cancel';
    final was = at, m = _move.firstMatch(t);
    if (was == null || m == null) return null;
    final to = m[1]!.trim(), c = _clock.firstMatch(to);
    if (c != null) {
      var h = int.parse(c[1]!);
      final min = int.parse(c[2] ?? '0'), half = c[3]?.toLowerCase();
      if (h > 23 || min > 59 || (half != null && (h > 12 || h == 0))) return null;
      if (half != null) {
        h = h % 12 + (half.startsWith('p') ? 12 : 0);
      } else if (h >= 1 && h <= 12 && !c[1]!.startsWith('0')) {
        // "make it 11" after 10 in the morning is 11 in the morning; after 11 in the morning "make it 1" is 13:00.
        final a = h % 12, b = a + 12, old = was.hour * 60 + was.minute;
        h = (a * 60 + min - old).abs() <= (b * 60 + min - old).abs() ? a : b;
      }
      return DateTime(was.year, was.month, was.day, h, min);
    }
    final said = When.find(RegExp(r'^\d+\s*(?:m|h|s)', caseSensitive: false).hasMatch(to) ? 'in $to' : to, now);
    if (said == null || said.rest.trim().isNotEmpty || said.every > 0) return null;
    return said.exact ? said.at : DateTime(said.at.year, said.at.month, said.at.day, was.hour, was.minute);
  }
}
