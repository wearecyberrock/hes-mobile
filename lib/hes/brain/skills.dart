import 'package:flutter/services.dart';

/// A skill is a plain-text playbook in `assets/skills/*.md`: a role, the steps to think through, the action to log and
/// the card to show. The brain gets the skills that fit the message, so HES grows by adding a file, not code.
class BrainSkill {
  final String name;
  final String when;
  final List<String> triggers;
  final bool photo;
  final String body;
  const BrainSkill(this.name, this.when, this.triggers, this.photo, this.body);

  static const files = [
    'food_scan',
    'workout',
    'looksmax_scan',
    'sleep_coach',
    'life_review',
    'forge_addon',
    'build_app',
    'phone_control',
    'social_media',
    'chat_objects',
    'diagram',
    'hes_self',
    'document_read',
    'script_builder',
    'overlay_forge',
  ];

  /// The playbooks the Core taught itself (the "skill" action) or the player wrote, kept in `state.ext['skills']`.
  static List<BrainSkill> custom(Map<String, dynamic> ext) => [
        for (final k in (ext['skills'] as List? ?? const []))
          if (k is Map && '${k['name'] ?? ''}'.isNotEmpty)
            BrainSkill('${k['name']}', '${k['when'] ?? ''}', [for (final t in (k['triggers'] as List? ?? const [])) '$t'.toLowerCase()], false, '${k['body'] ?? ''}'),
      ];

  /// Adds or replaces a custom skill. Returns a line for the chat.
  static String saveCustom(Map<String, dynamic> ext, Map<String, dynamic> args) {
    final name = '${args['name'] ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    if (name.isEmpty) return 'A skill needs a name.';
    final old = [for (final k in (ext['skills'] as List? ?? const [])) if (k is Map && k['name'] == name) Map<String, dynamic>.from(k)].firstOrNull;
    final list = [for (final k in (ext['skills'] as List? ?? const [])) if (k is Map && k['name'] != name) Map<String, dynamic>.from(k)];
    if (args['remove'] == true) {
      ext['skills'] = list;
      return 'Skill /$name removed.';
    }
    final body = '${args['body'] ?? ''}'.trim();
    if (body.isEmpty) return 'Skill /$name needs a playbook (body).';
    // Every change keeps the version before it (the last [keepVersions]), so any change can be undone.
    final history = [
      if (old != null && old['body'] != null) {'body': old['body'], 'when': old['when'] ?? '', 'triggers': old['triggers'] ?? const [], 'at': old['at'], if (old['by'] != null) 'by': old['by']},
      for (final h in (old?['history'] as List? ?? const [])) if (h is Map) Map<String, dynamic>.from(h),
    ].take(keepVersions).toList();
    final triggers = args['triggers'] is List ? args['triggers'] as List : (old?['triggers'] as List? ?? const []);
    list.add({
      'name': name,
      'when': '${args['when'] ?? old?['when'] ?? ''}'.trim(),
      'triggers': [for (final t in triggers) if ('$t'.trim().isNotEmpty) '$t'.trim().toLowerCase()].take(12).toList(),
      'body': body.length > 4000 ? body.substring(0, 4000) : body,
      'at': DateTime.now().millisecondsSinceEpoch,
      if (args['by'] != null) 'by': '${args['by']}',
      if (history.isNotEmpty) 'history': history,
    });
    while (list.length > 40) {
      list.removeAt(0);
    }
    ext['skills'] = list;
    return old == null ? 'New skill learned: /$name.' : 'Skill /$name updated (the old version is kept).';
  }

  static const keepVersions = 6;

  /// One of the owner's own skills by name ("/gym_coach", "gym coach"), or null.
  static Map<String, dynamic>? customByName(Map<String, dynamic> ext, String name) {
    final n = name.trim().toLowerCase().replaceFirst(RegExp(r'^/'), '').replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    for (final k in (ext['skills'] as List? ?? const [])) {
      if (k is Map && k['name'] == n) return k.cast<String, dynamic>();
    }
    return null;
  }

  /// Puts a skill back to an older version ([index] into its history; 0 = the one before). The current one is kept.
  static String rollbackCustom(Map<String, dynamic> ext, String name, [int index = 0]) {
    final k = customByName(ext, name);
    final h = (k?['history'] as List?)?.whereType<Map>().toList() ?? const [];
    if (k == null) return 'No skill called /$name.';
    if (index < 0 || index >= h.length) return '/${k['name']} has no older version.';
    final back = h[index];
    final r = saveCustom(ext, {'name': k['name'], 'body': back['body'], 'when': back['when'], 'triggers': back['triggers'], if (back['by'] != null) 'by': back['by']});
    // The restored version should not also stay in the history list as a duplicate of itself.
    final now = customByName(ext, '${k['name']}')!;
    final hs = (now['history'] as List).whereType<Map>().toList();
    if (index + 1 < hs.length && hs[index + 1]['body'] == back['body']) hs.removeAt(index + 1);
    now['history'] = hs;
    return r.startsWith('Skill') ? '/${k['name']} is back to the older version.' : r;
  }

  /// Each installed addon brings its own playbook: its words route messages to it ("had a coke" → Sugar Tracker).
  static List<BrainSkill> fromAddons(List<Map<String, dynamic>> addons) => [
        for (final a in addons)
          if ((a['log_words'] as List?)?.isNotEmpty ?? false)
            BrainSkill(
              'addon: ${a['name']}',
              'log into the ${a['name']} addon',
              ((a['log_words'] as List).map((w) => '$w'.toLowerCase())).toList(),
              false,
              'This message may belong in the installed addon "${a['name']}". Log it with {"type":"track","addon":"${a['name']}","values":{...}} '
              'using its fields: ${((a['fields'] as List?) ?? const []).whereType<Map>().map((f) => '${f['key']} (${f['kind']}${f['unit'] == null ? '' : ', ${f['unit']}'})').join(', ')}. '
              'Estimate a value when the player does not give one, and say it was an estimate.\n${a['skill'] ?? ''}',
            ),
      ];

  /// Parses `---\nname: ...\nwhen: ...\ntriggers: a, b\nphoto: true\n---\nbody`.
  static BrainSkill parse(String text) {
    final m = RegExp(r'^---\s*\n([\s\S]*?)\n---\s*\n?([\s\S]*)$').firstMatch(text.trim());
    final head = <String, String>{};
    for (final line in (m?.group(1) ?? '').split('\n')) {
      final i = line.indexOf(':');
      if (i > 0) head[line.substring(0, i).trim()] = line.substring(i + 1).trim();
    }
    return BrainSkill(
      head['name'] ?? 'skill',
      head['when'] ?? '',
      (head['triggers'] ?? '').split(',').map((t) => t.trim().toLowerCase()).where((t) => t.isNotEmpty).toList(),
      head['photo'] == 'true',
      (m?.group(2) ?? text).trim(),
    );
  }

  static List<BrainSkill>? _cache;
  static Future<List<BrainSkill>> load([AssetBundle? bundle]) async {
    if (_cache != null) return _cache!;
    final b = bundle ?? rootBundle;
    final out = <BrainSkill>[];
    for (final f in files) {
      try {
        out.add(parse(await b.loadString('assets/skills/$f.md')));
      } catch (_) {}
    }
    return _cache = out;
  }

  static bool _has(String lower, String w) => RegExp('(^|[^a-z0-9])${RegExp.escape(w)}([^a-z0-9]|\$)').hasMatch(lower);

  int hits(String text) {
    final t = text.toLowerCase();
    return triggers.where((w) => _has(t, w)).length;
  }

  bool matches(String text) => hits(text) > 0;

  /// The skills for this message: those whose words appear (most hits first, at most 2). A photo brings the photo
  /// skills that match the words, or all photo skills when the words do not say what the photo is.
  static List<BrainSkill> pick(List<BrainSkill> all, String input, {bool photo = false}) {
    final named = all.where((s) => s.matches(input)).toList()..sort((a, b) => b.hits(input).compareTo(a.hits(input)));
    if (photo) {
      final photoNamed = named.where((s) => s.photo).toList();
      return photoNamed.isNotEmpty ? photoNamed.take(2).toList() : all.where((s) => s.photo).toList();
    }
    return named.take(2).toList();
  }

  /// The prompt section: the chosen skills in full, an index of the others, and how to draw cards.
  static String section(List<BrainSkill> all, List<BrainSkill> chosen) {
    if (all.isEmpty) return '';
    final b = StringBuffer('\nSKILLS (playbooks; follow a skill fully when it fits):\n');
    for (final s in all.where((s) => !chosen.contains(s))) {
      b.writeln('- ${s.name}: ${s.when}');
    }
    for (final s in chosen) {
      b
        ..writeln('\n### SKILL ${s.name}')
        ..writeln(s.body);
    }
    if (chosen.isNotEmpty) b.writeln(cardSpec);
    return b.toString();
  }

  /// How the AI presents results. The app draws these; any field may be left out.
  static const cardSpec = '''
CARDS: add "cards": [ ... ] to your JSON to show results on screen (the reply stays short and spoken).
Templates: "food" and "workout" (shapes in the skills), "diagram" (boxes and arrows: SKILL diagram), "object" (a live chart, table or card you write in HTML: SKILL chat_objects) and "panel", for anything else:
{"template":"panel","title":"...","subtitle":"...","accent":"blue|gold|red|green|purple","sections":[
 {"kind":"metrics","items":[{"label":"Avg sleep","value":"6h10","delta":"-40m","tone":"bad|good|neutral"}]},
 {"kind":"bars","title":"...","max":540,"items":[{"label":"Mon","value":410,"text":"6h50"}]},
 {"kind":"rating","items":[{"label":"Skin","score":6,"max":10,"note":"..."}]},
 {"kind":"list","title":"...","items":["..."]},
 {"kind":"steps","title":"...","items":["first do this","then this"]},
 {"kind":"table","columns":["a","b"],"rows":[["1","2"]]},
 {"kind":"text","text":"..."}]}''';
}
