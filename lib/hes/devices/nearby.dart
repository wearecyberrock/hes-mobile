import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../engine/addons.dart';
import '../engine/models.dart';

/// What goes to another HES close by. The vault, places, trips, body photos and private memories have no way in here:
/// only the kinds below exist, each built from the few fields it names.
class Nearby {
  static const kinds = {
    'file': 'Files',
    'addon': 'An add-on',
    'quests': 'My quests',
    'card': 'My contact card',
    'hes': 'HES itself',
  };

  /// What the other phone is shown before it says yes.
  static String manifest(String kind, String from, String title, List<({String name, int size})> files) => jsonEncode({
        'v': 1,
        'kind': kind,
        'from': from,
        'title': title,
        'files': [for (final f in files) {'name': f.name, 'size': f.size}],
      });

  static ({String kind, String from, String title, List<({String name, int size})> files})? read(String text) {
    try {
      final j = jsonDecode(text) as Map;
      final kind = '${j['kind']}', files = [for (final f in j['files'] as List) (name: '${(f as Map)['name']}', size: (f['size'] as num).toInt())];
      if (!kinds.containsKey(kind) || files.isEmpty || files.length > 50) return null;
      String cut(Object? v, int n) => '${v ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim().characters(n);
      return (kind: kind, from: cut(j['from'], 40), title: cut(j['title'], 120), files: files);
    } catch (_) {
      return null;
    }
  }

  static String size(int b) => b < 1024 ? '$b B' : b < 1 << 20 ? '${(b / 1024).round()} KB' : '${(b / (1 << 20)).toStringAsFixed(1)} MB';

  static Future<File> _temp(String name, String text) async {
    final d = Directory('${(await getTemporaryDirectory()).path}/nearby_out')..createSync(recursive: true);
    return File('${d.path}/$name')..writeAsStringSync(text);
  }

  static Future<File> addon(Map<String, dynamic> a) => _temp('addon.json', jsonEncode(Addons.shareable(a)));

  static String questsJson(List<Quest> quests) => jsonEncode({
        'hesQuests': 1,
        'quests': [for (final q in quests.where((q) => !q.completed).take(30)) {'title': q.title, if ((q.note ?? '').isNotEmpty) 'note': q.note}],
      });
  static Future<File> quests(List<Quest> l) => _temp('quests.json', questsJson(l));

  static List<({String title, String note})> readQuests(String text) {
    final j = jsonDecode(text);
    if (j is! Map || j['quests'] is! List) throw const FormatException('Those are not quests.');
    return [
      for (final q in (j['quests'] as List).take(30))
        if (q is Map && '${q['title'] ?? ''}'.trim().isNotEmpty) (title: '${q['title']}'.trim().characters(120), note: '${q['note'] ?? ''}'.trim().characters(400)),
    ];
  }

  /// A normal contact card, so a phone without HES can read it too.
  static String vcard(Map card) {
    String s(Object? v) => '$v'.replaceAll('\\', '\\\\').replaceAll('\n', ' ').replaceAll(';', '\\;').replaceAll(',', '\\,');
    return ['BEGIN:VCARD', 'VERSION:3.0', 'FN:${s(card['name'])}', if ('${card['phone'] ?? ''}'.isNotEmpty) 'TEL;TYPE=CELL:${s(card['phone'])}', if ('${card['email'] ?? ''}'.isNotEmpty) 'EMAIL:${s(card['email'])}', if ('${card['about'] ?? ''}'.isNotEmpty) 'NOTE:${s(card['about'])}', 'END:VCARD', ''].join('\r\n');
  }

  static Map<String, String> readCard(String text) {
    String of(String k) => RegExp('^$k[^:\\r\\n]*:(.*)\$', multiLine: true).firstMatch(text)?.group(1)?.trim().replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!).characters(200) ?? '';
    return {'name': of('FN'), 'phone': of('TEL'), 'email': of('EMAIL'), 'about': of('NOTE')}..removeWhere((_, v) => v.isEmpty);
  }

  static Future<File> card(Map c) => _temp('${'${c['name']}'.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.vcf', vcard(c));
}

extension on String {
  String characters(int n) => length > n ? substring(0, n) : this;
}
