/// HES's memory of its own growth: every build it was updated to, when, and what that build brought. The words come
/// from assets/whats_new.md, which ships inside the app, so this works offline and nothing is guessed.
class SelfUpdates {
  static const key = 'selfUpdates', keep = 60;
  final Map<String, dynamic> ext;
  SelfUpdates(this.ext);

  List<Map<String, dynamic>> get all => [for (final u in (ext[key] is List ? ext[key] as List : const [])) if (u is Map) u.cast<String, dynamic>()];

  /// The sections of whats_new.md, newest first.
  static List<({String title, List<String> notes})> parse(String md) => [
        for (final p in md.replaceAll('\r', '').split(RegExp(r'^## ', multiLine: true)).skip(1))
          (
            title: p.split('\n').first.trim(),
            notes: [for (final l in p.split('\n').skip(1)) if (l.startsWith('- ')) l.substring(2).trim()],
          )
      ];

  /// Called at every start. Remembers a build the first time it runs; null when this build is already known.
  Map<String, dynamic>? saw(int code, String version, String md, DateTime now) {
    final past = all, last = past.lastOrNull;
    if (code <= 0 || last?['code'] == code) return null;
    final sections = parse(md);
    final known = last == null ? 1 : sections.indexWhere((s) => s.title == last['top']);
    // First time, or a note list that no longer has the last one: only the newest section is surely new.
    final fresh = sections.take(known < 0 ? 1 : known);
    final u = {
      'code': code,
      'version': version,
      'at': now.millisecondsSinceEpoch,
      if (last != null) 'from': last['version'],
      'top': sections.firstOrNull?.title ?? last?['top'] ?? '',
      'titles': [for (final s in fresh) s.title],
      'notes': [for (final s in fresh) ...s.notes],
    };
    past.add(u);
    ext[key] = past.length > keep ? past.sublist(past.length - keep) : past;
    return u;
  }

  static String day(Map u) => DateTime.fromMillisecondsSinceEpoch((u['at'] as num?)?.toInt() ?? 0).toString().substring(0, 10);

  static String line(Map u) {
    final notes = [for (final n in (u['notes'] is List ? u['notes'] as List : const [])) '$n'];
    return '${day(u)}: version ${u['version']}${u['from'] == null ? '' : ' (from ${u['from']})'}. ${notes.isEmpty ? 'Fixes only, nothing new to learn.' : notes.join(' ')}';
  }

  /// For the brain. [last] updates, newest first.
  String brief({int last = 1}) {
    final l = all.reversed.take(last).toList();
    if (l.isEmpty) return '';
    return 'MY UPDATES (${all.length} remembered, newest first; answer "what is new in you" and "how have you grown" from these, never from a guess):\n${l.map((u) => '- ${line(u)}').join('\n')}\n';
  }
}
