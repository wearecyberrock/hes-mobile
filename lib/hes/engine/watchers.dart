import 'dart:math';

/// Something HES keeps an eye on by itself: a price, a page, a search, or a notification. Tells the player once each
/// time it becomes true. `state.ext['watchers']`.
class Watcher {
  final Map<String, dynamic> m;
  Watcher(this.m);
  String get id => '${m['id']}';
  String get title => '${m['title']}';
  String get kind => '${m['kind']}'; // page | search | notification
  String get url => '${m['url'] ?? ''}';
  String get query => '${m['query'] ?? ''}';
  String get when => '${m['when'] ?? ''}';
  int get every => (m['every'] as num?)?.toInt() ?? 180;
  int get last => (m['last'] as num?)?.toInt() ?? 0;
  bool get on => m['on'] != false;
  bool get hit => m['hit'] == true;
  int get errors => (m['errors'] as num?)?.toInt() ?? 0;
  Map<String, dynamic>? get then => m['then'] is Map ? (m['then'] as Map).cast<String, dynamic>() : null;
}

class Watchers {
  final Map<String, dynamic> ext;
  Watchers(this.ext);
  static const max = 20, minEvery = 30;

  List<Watcher> get all => [for (final x in (ext['watchers'] is List ? ext['watchers'] as List : const [])) if (x is Map) Watcher(x.cast<String, dynamic>())];
  void _save(List<Watcher> l) => ext['watchers'] = [for (final w in l) w.m];

  /// Adds one. [then] is an action for later: only things that stay on the phone run by themselves.
  Watcher add({required String title, String url = '', String query = '', String when = '', String app = '', int every = 180, Map<String, dynamic>? then, required int now}) {
    if (all.length >= max) throw ArgumentError('That is $max things to watch already. Remove one first.');
    final kind = url.isNotEmpty ? 'page' : app.isNotEmpty ? 'notification' : 'search';
    if (kind == 'page' && !(Uri.tryParse(url)?.scheme == 'https')) throw ArgumentError('I can only watch a web page that starts with https.');
    if (kind == 'search' && query.trim().isEmpty) throw ArgumentError('What should I watch? Give me a page, a search or an app.');
    final w = Watcher({
      'id': 'w${now.toRadixString(36)}${Random().nextInt(1296).toRadixString(36)}',
      'title': title.trim().isEmpty ? (query.isEmpty ? url : query) : title.trim(),
      'kind': kind,
      if (url.isNotEmpty) 'url': url,
      if (query.isNotEmpty) 'query': query,
      if (app.isNotEmpty) 'app': app,
      'when': when.trim(),
      'every': max2(every, minEvery),
      'then': ?then,
      'at': now,
    });
    _save([...all, w]);
    return w;
  }

  static int max2(int a, int b) => a > b ? a : b;

  Watcher? find(String q) {
    final t = q.trim().toLowerCase();
    return t.isEmpty ? null : all.where((w) => w.id == q || w.title.toLowerCase().contains(t) || w.query.toLowerCase().contains(t)).firstOrNull;
  }

  void remove(String id) => _save(all.where((w) => w.id != id).toList());
  void change(String id, Map<String, dynamic> by) => _save([for (final w in all) w.id == id ? Watcher({...w.m, ...by}) : w]);

  /// The ones to look at now. Failing ones wait longer each time, up to a day.
  List<Watcher> due(int now) => [
        for (final w in all)
          if (w.on && w.kind != 'notification' && now - w.last >= min(w.every * (1 << min(w.errors, 4)), 1440) * 60000) w,
      ];

  /// A condition that needs no AI: "below 5000", "under $40", "over 100", "contains sold out", "changes". Null = ask a brain.
  static bool? judge(String when, String text, {String before = ''}) {
    final w = when.toLowerCase().trim();
    if (w.isEmpty || RegExp(r'^(it )?(changes?|is new|updates?|anything new)$').hasMatch(w)) return before.isEmpty ? false : before != _print(text);
    final c = RegExp(r'^(?:it )?(?:contains|says|shows|mentions) "?(.+?)"?$').firstMatch(w);
    if (c != null) return text.toLowerCase().contains(c[1]!);
    final n = RegExp(r'^(?:it |the )?(?:price |cost |is |goes |drops |falls |gets |rises )*(below|under|less than|over|above|more than)\s*(?:j\$|us\$|\$|jmd|usd)?\s*([\d,]+(?:\.\d+)?)').firstMatch(w);
    if (n == null) return null;
    final want = double.parse(n[2]!.replaceAll(',', '')), prices = pricesIn(text);
    if (prices.isEmpty) return null;
    return const {'below', 'under', 'less than'}.contains(n[1]) ? prices.first < want : prices.first > want;
  }

  static List<double> pricesIn(String t) => [
        for (final m in RegExp(r'(?:j\$|us\$|\$|jmd|usd|£|€)\s*([\d,]+(?:\.\d{1,2})?)', caseSensitive: false).allMatches(t))
          if (double.tryParse(m[1]!.replaceAll(',', '')) case final v? when v > 0) v,
      ];

  /// What a page says, without the parts that change by themselves.
  static String _print(String t) => t.replaceAll(RegExp(r'\d{1,2}:\d{2}(:\d{2})?|\s+'), ' ').trim().hashCode.toRadixString(36);
  static String fingerprint(String t) => _print(t);

  /// Notes what was seen. True when it has just become true (so the player is told once, not every hour).
  bool saw(String id, bool yes, {required String text, required int now, String note = ''}) {
    final w = all.where((x) => x.id == id).firstOrNull;
    if (w == null) return false;
    final changes = RegExp(r'^$|^(it )?(changes?|is new|updates?|anything new)$').hasMatch(w.when.toLowerCase());
    change(id, {'last': now, 'hit': yes, 'print': _print(text), 'errors': 0, 'note': note.length > 200 ? note.substring(0, 200) : note});
    return yes && (changes || !w.hit);
  }

  void failed(String id, String why, int now) {
    final w = all.where((x) => x.id == id).firstOrNull;
    if (w != null) change(id, {'last': now, 'errors': w.errors + 1, 'note': 'Could not look: $why'});
  }

  String brief() {
    final l = all.where((w) => w.on).toList();
    return l.isEmpty ? '' : 'WATCHING: ${l.map((w) => '${w.title}${w.when.isEmpty ? '' : ' (${w.when})'}').join('; ')}';
  }
}
