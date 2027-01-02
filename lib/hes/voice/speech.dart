import 'dart:convert';

/// Turning an answer into something to say, piece by piece. Pure.
class Speech {
  static final _emoji = RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}]', unicode: true);

  /// The words of [text] without what only eyes need: code, links, markdown, emoji. Lines become sentences.
  static String clean(String text, {int most = 1500}) {
    final lines = text
        .replaceAll(RegExp(r'```[\s\S]*?(?:```|$)'), ' The code is on your screen. ')
        .replaceAllMapped(RegExp(r'\[([^\]]+)\]\(https?://[^)]*\)'), (m) => m[1]!)
        .replaceAll(RegExp(r'https?://\S+'), 'a link')
        .replaceAll(_emoji, ' ')
        .split('\n')
        .map((l) => l.replaceFirst(RegExp(r'^\s*(?:[-•*]|\d+[.)])\s+'), '').replaceAll(RegExp(r'[\[\]*_#>`|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => RegExp(r'[^\W_]', unicode: true).hasMatch(l) || RegExp(r'[^\x00-\x7f]').hasMatch(l))
        .toList();
    final b = StringBuffer();
    for (final (i, l) in lines.indexed) {
      b.write(l);
      if (i < lines.length - 1) b.write(RegExp(r'[.!?:;,…]$').hasMatch(l) ? ' ' : '. ');
    }
    final t = b.toString();
    if (t.length <= most) return t;
    final cut = t.substring(0, most), end = cut.lastIndexOf(RegExp(r'[.!?] '));
    return '${end > most ~/ 2 ? cut.substring(0, end + 1) : '$cut…'} The rest is on your screen.';
  }

  static final _end = RegExp(r'''(?<=[.!?…])["')\]]*\s+(?=\S)''');
  static final _short = RegExp(r'(?:\b(?:mr|mrs|ms|dr|st|vs|etc|e\.g|i\.e|no|a\.m|p\.m)|\b[A-Z]|\d)\.$', caseSensitive: false);

  /// Whole sentences, "Dr. Brown" and "3. " not cut.
  static List<String> sentences(String t) {
    final out = <String>[];
    for (final s in t.split(_end)) {
      if (out.isNotEmpty && _short.hasMatch(out.last)) {
        out.last = '${out.last} $s';
      } else if (s.trim().isNotEmpty) {
        out.add(s.trim());
      }
    }
    return out;
  }

  /// Pieces to make into sound one after the other: a short first one, so the voice starts at once, then longer ones.
  static List<String> parts(String t) {
    final out = <String>[];
    for (final s in sentences(t)) {
      final room = out.length == 1 ? 90 : 240;
      if (out.length > 1 && out.last.length + s.length < room || out.length == 1 && out.last.length < 12) {
        out.last = '${out.last} $s';
      } else {
        out.add(s);
      }
    }
    return out;
  }
}

/// Reads the "reply" out of an answer while it is still being written.
class ReplyStream {
  final _raw = StringBuffer();

  void add(String delta) => _raw.write(delta);

  static final _reply = RegExp(r'"reply"\s*:\s*"'), _looks = RegExp(r'"type"\s*:\s*"read"');

  /// What can be shown and said so far. Empty while it is not known yet, or when HES is only looking something up.
  String get text {
    final t = _raw.toString().trimLeft();
    if (t.isEmpty) return '';
    if (!t.startsWith('{') && !t.startsWith('`')) {
      final code = t.indexOf(RegExp(r'\{\s*(?:"|$)|```')); // plain words, maybe with the JSON after them
      return code < 0 ? t : '';
    }
    final m = _reply.firstMatch(t);
    if (m == null) return '';
    final head = t.substring(0, m.start);
    if (_looks.hasMatch(head)) return '';
    var end = m.end;
    while (end < t.length && t[end] != '"') {
      end += t[end] == r'\' ? 2 : 1;
    }
    final closed = end < t.length;
    // The actions come first. When they do not, wait for them: it may be a look-up, with a better answer after it.
    if (!head.contains('"actions"') && !(closed && t.trimRight().endsWith('}') && !_looks.hasMatch(t.substring(end)))) return '';
    var s = t.substring(m.end, end > t.length ? t.length : end);
    s = s.replaceFirst(RegExp(r'\\(?:u[0-9a-fA-F]{0,3})?$'), ''); // half an escape
    try {
      return jsonDecode('"${s.replaceAll('\n', r'\n')}"') as String;
    } catch (_) {
      return '';
    }
  }
}

/// Hands out the sentences of a growing answer, each one once.
class SentenceFeed {
  final void Function(String sentence) say;
  SentenceFeed(this.say);
  String _seen = '';
  int _said = 0;

  bool get started => _said > 0;

  /// [sofar] is the whole answer up to now.
  void feed(String sofar) {
    if (!sofar.startsWith(_seen)) _said = 0; // another answer took its place
    _seen = sofar;
    final rest = sofar.substring(_said.clamp(0, sofar.length));
    // A line break or a full stop with something behind it ends a sentence.
    final ends = RegExp(r'''[.!?…]["')\]]*\s+(?=\S)|\n+(?=\S)''').allMatches(rest).where((m) => m[0]!.contains('\n') || !Speech._short.hasMatch(rest.substring(0, m.start + 1))).toList();
    if (ends.isEmpty || rest.lastIndexOf('```') > ends.last.end) return;
    final done = rest.substring(0, ends.last.end);
    if ('```'.allMatches(done).length.isOdd) return;
    _said += done.length;
    say(done);
  }

  /// The answer is complete: what was not said yet.
  void finish(String whole) {
    if (!whole.startsWith(_seen.substring(0, _said.clamp(0, _seen.length)))) _said = started ? whole.length : 0;
    final rest = whole.substring(_said.clamp(0, whole.length));
    _said = whole.length;
    _seen = whole;
    if (rest.trim().isNotEmpty) say(rest);
  }
}
