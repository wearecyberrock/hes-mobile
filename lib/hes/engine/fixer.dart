/// THE FIXER's memory: what went wrong on the phone and what worked instead, so the same wall is hit once.
/// `state.ext['fixer']`, newest last, at most [max].
class Fixer {
  final Map<String, dynamic> ext;
  Fixer(this.ext);
  static const max = 80;

  List<Map<String, dynamic>> get all => [for (final x in (ext['fixer'] is List ? ext['fixer'] as List : const [])) if (x is Map) x.cast<String, dynamic>()];

  static final _stop = {'the', 'and', 'for', 'with', 'that', 'this', 'from', 'then', 'open', 'find', 'send', 'please', 'into', 'your', 'have'};
  static Set<String> words(String t) => t.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.length > 2 && !_stop.contains(w)).toSet();

  static String _cut(String t, [int n = 220]) => t.replaceAll(RegExp(r'\s+'), ' ').trim().let((x) => x.length > n ? x.substring(0, n) : x);

  /// Keeps one lesson. The same app and trouble again only counts up.
  void learn({required String goal, required String app, required String trouble, String worked = '', required int now}) {
    if (trouble.trim().isEmpty) return;
    final l = all, t = words(trouble);
    final i = l.indexWhere((x) => x['app'] == app && t.isNotEmpty && words('${x['trouble']}').intersection(t).length / t.length > 0.7);
    if (i >= 0) {
      l[i] = {...l[i], 'n': ((l[i]['n'] as num?)?.toInt() ?? 1) + 1, 'at': now, if (worked.isNotEmpty) 'worked': _cut(worked)};
      l.add(l.removeAt(i));
    } else {
      l.add({'goal': _cut(goal, 140), 'app': app, 'trouble': _cut(trouble), 'worked': _cut(worked), 'n': 1, 'at': now});
    }
    ext['fixer'] = l.length > max ? l.sublist(l.length - max) : l;
  }

  void forget(int index) {
    final l = all;
    if (index >= 0 && index < l.length) ext['fixer'] = l..removeAt(index);
  }

  /// The lessons that fit this job, for the phone agent.
  String hints(String goal, {int limit = 4}) {
    final g = words(goal);
    final scored = [
      for (final x in all)
        (words('${x['goal']} ${x['app']}').intersection(g).length + ('${x['app']}'.split('.').any((p) => p.length > 3 && goal.toLowerCase().contains(p)) ? 2 : 0), x),
    ].where((x) => x.$1 >= 2).toList()
      ..sort((a, b) => b.$1.compareTo(a.$1));
    if (scored.isEmpty) return '';
    return 'LEARNED BEFORE ON THIS PHONE:\n${scored.take(limit).map((x) => '- ${x.$2['trouble']}${'${x.$2['worked']}'.isEmpty ? ' (no way found yet: try something different first)' : ' → what worked: ${x.$2['worked']}'}').join('\n')}';
  }
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
