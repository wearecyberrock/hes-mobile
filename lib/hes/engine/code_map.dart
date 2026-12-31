/// HES's own code in one small text file (`assets/code_map.txt`, made by `dart run tool/code_map.dart`), so HES, HES
/// desktop and any agent can find the right file without reading the whole code.
class CodeMap {
  /// One line a file: path, what it is for, its main names.
  static String make(Map<String, String> files) {
    final b = StringBuffer('# HES mobile code map. One line a file: path | what it is for | main names. Made by tool/code_map.dart.\n');
    for (final p in files.keys.toList()..sort()) {
      final s = files[p]!;
      b.writeln('$p | ${about(s)} | ${names(s).join(', ')}');
    }
    return b.toString();
  }

  static String about(String s) {
    final cls = RegExp(r'^(?:class|abstract class|object|extension|enum|sealed class|mixin|final class)\b', multiLine: true).firstMatch(s)?.start ?? s.length;
    final head = s.substring(0, cls);
    final doc = [for (final m in RegExp(r'^\s*(?:///|\*(?!/)|/\*\*)\s?(.*)$', multiLine: true).allMatches(head)) m.group(1)!.replaceAll('*/', '').trim().replaceFirst(RegExp(r'^\* '), '')].where((x) => x.isNotEmpty).join(' ');
    final first = doc.isEmpty ? '' : doc.split(RegExp(r'(?<=[.!?])\s')).first;
    return (first.length > 150 ? '${first.substring(0, 149)}…' : first).replaceAll('|', '/');
  }

  static List<String> names(String s) => {
        for (final m in RegExp(r'^(?:abstract |sealed |final |data |internal )*(?:class|object|enum|extension|mixin)\s+(?!private)([A-Z]\w*)', multiLine: true).allMatches(s)) m.group(1)!,
      }.take(8).toList();

  /// The lines about [query], best first. The whole map when nothing was asked.
  static String find(String map, String query, {int limit = 12}) {
    final w = query.toLowerCase().split(RegExp(r'[^a-z0-9_]+')).where((x) => x.length > 2).toSet();
    final lines = map.split('\n').where((l) => l.isNotEmpty && !l.startsWith('#')).toList();
    if (w.isEmpty) return lines.join('\n');
    final hit = [for (final l in lines) (w.where((x) => l.toLowerCase().contains(x)).length, l)].where((x) => x.$1 > 0).toList()..sort((a, b) => b.$1.compareTo(a.$1));
    return hit.isEmpty ? 'Nothing in my code map about "$query".' : hit.take(limit).map((x) => x.$2).join('\n');
  }
}
