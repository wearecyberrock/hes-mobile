import 'dart:math';

import 'models.dart';
import 'plan.dart';

/// One box: a name, a line under it, and rows inside (a word on the left, a value on the right).
class DiagramBox {
  final String id, title, sub, tone;
  final List<(String, String)> items;
  final int? row;
  const DiagramBox(this.id, this.title, {this.sub = '', this.tone = '', this.items = const [], this.row});
}

class DiagramArrow {
  final String from, to, label;
  const DiagramArrow(this.from, this.to, [this.label = '']);
}

/// A diagram as the brain describes it: only what is in it and what leads to what. Where things go is worked out here
/// and in ui/diagram_view.dart, so a model never has to place anything and boxes never overlap.
class DiagramSpec {
  static const maxBoxes = 48, maxArrows = 90, maxItems = 24;
  final String title;
  final List<DiagramBox> boxes;
  final List<DiagramArrow> arrows;
  const DiagramSpec(this.title, this.boxes, this.arrows);

  static String _cut(Object? v, int n) {
    final s = '${v ?? ''}'.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.length > n ? '${s.substring(0, n - 1).trimRight()}…' : s;
  }

  /// From a card: {"boxes":[{"id","title","sub","tone","row","items":["a",["b","12"],{"label","value"}]}],
  /// "arrows":[["a","b","label"],{"from","to","label"}]}, or {"mermaid":"flowchart TD …"}. Null when there is nothing to draw.
  static DiagramSpec? from(Map<String, dynamic> card) {
    final d = card['data'] is Map ? {...card, ...(card['data'] as Map).cast<String, dynamic>()} : card;
    if (d['mermaid'] is String) return mermaid('${d['mermaid']}', title: _cut(d['title'], 80));
    final boxes = <DiagramBox>[];
    for (final (i, b) in (d['boxes'] is List ? d['boxes'] as List : const []).take(maxBoxes).indexed) {
      if (b is! Map) {
        if (_cut(b, 60).isNotEmpty) boxes.add(DiagramBox(_cut(b, 60), _cut(b, 60)));
        continue;
      }
      final id = _cut(b['id'] ?? b['title'] ?? '$i', 60);
      if (boxes.any((x) => x.id == id)) continue;
      boxes.add(DiagramBox(id, _cut(b['title'] ?? b['id'], 60),
          sub: _cut(b['sub'], 90),
          tone: _cut(b['tone'], 12),
          row: b['row'] is num ? (b['row'] as num).toInt().clamp(0, 99) : null,
          items: [
            for (final x in (b['items'] is List ? b['items'] as List : const []).take(maxItems))
              if (x is Map) (_cut(x['label'], 60), _cut(x['value'], 20)) else if (x is List) (_cut(x.firstOrNull, 60), x.length > 1 ? _cut(x[1], 20) : '') else (_cut(x, 80), '')
          ]));
    }
    if (boxes.isEmpty) return null;
    String? idOf(Object? v) => (boxes.where((b) => b.id == _cut(v, 60)).firstOrNull ?? boxes.where((b) => b.title == _cut(v, 60)).firstOrNull)?.id;
    final arrows = <DiagramArrow>[];
    for (final a in (d['arrows'] is List ? d['arrows'] as List : const []).take(maxArrows)) {
      final (f, t, l) = a is Map ? (a['from'], a['to'], a['label']) : a is List && a.length > 1 ? (a[0], a[1], a.length > 2 ? a[2] : '') : (null, null, null);
      final from = idOf(f), to = idOf(t);
      if (from != null && to != null && from != to) arrows.add(DiagramArrow(from, to, _cut(l, 24)));
    }
    return DiagramSpec(_cut(d['title'], 80), boxes, arrows);
  }

  static final _node = RegExp(r'([A-Za-z0-9_.-]*[A-Za-z0-9_])\s*(?:\(\[|\[\[|\[\(|\(\(|\{\{|\[/|[\[({>])\s*"?(.*?)"?\s*(?:\]\)|\]\]|\)\]|\)\)|\}\}|/\]|[\])}])(?=\s*(?:$|[-=.<&;:]))');
  static final _link = RegExp(r'\s*(?:<)?(?:--\s+([^-|>]+?)\s+-->|==\s+([^=|>]+?)\s+==>|-\.\s+(.+?)\s+\.->|(?:-{2,}>|={2,}>|-\.+->|-{3,}|={3,}))\s*(?:\|"?([^|]*?)"?\|)?\s*');

  /// Flowcharts written in Mermaid (what most models write by themselves): boxes, arrows and arrow words.
  static DiagramSpec? mermaid(String src, {String title = ''}) {
    final lines = src.replaceAll('\r', '').split(RegExp(r'[\n;]')).map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('%%')).toList();
    if (lines.isEmpty || !RegExp(r'^(?:flowchart|graph)\b', caseSensitive: false).hasMatch(lines.first)) return null;
    final names = <String, String>{}, arrows = <DiagramArrow>[];
    for (final l in lines.skip(1)) {
      if (RegExp(r'^(?:subgraph|end|style|classDef|class|linkStyle|click|direction)\b').hasMatch(l)) continue;
      // Take the box names out first, so words inside a box are never read as arrows.
      final bare = l.replaceAllMapped(_node, (m) {
        names[m[1]!] = _cut(m[2]!.replaceAll('"', ''), 60);
        return m[1]!;
      });
      var at = 0;
      List<String> left = const [];
      var label = '';
      void side(String part) {
        final now = [for (final p in part.split('&')) if (RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(p.trim().split(':::').first)) p.trim().split(':::').first];
        for (final n in now) {
          names.putIfAbsent(n, () => n);
          for (final f in left) {
            if (f != n && arrows.length < maxArrows) arrows.add(DiagramArrow(f, n, _cut(label, 24)));
          }
        }
        left = now;
      }

      for (final m in _link.allMatches(bare)) {
        if (m.end == m.start) continue;
        side(bare.substring(at, m.start));
        label = m[1] ?? m[2] ?? m[3] ?? m[4] ?? '';
        at = m.end;
      }
      side(bare.substring(at));
    }
    if (names.isEmpty) return null;
    final boxes = [for (final e in names.entries.take(maxBoxes)) DiagramBox(e.key, e.value.isEmpty ? e.key : e.value)];
    final keep = {for (final b in boxes) b.id};
    return DiagramSpec(title, boxes, arrows.where((a) => keep.contains(a.from) && keep.contains(a.to)).toList());
  }

  static final _block = RegExp(r'```mermaid\s*([\s\S]*?)```', caseSensitive: false);

  /// Takes the Mermaid flowcharts out of an answer and gives them back as cards. Anything it cannot draw stays as text.
  static (String, List<Map<String, dynamic>>) lift(String reply) {
    final cards = <Map<String, dynamic>>[];
    final text = reply.replaceAllMapped(_block, (m) {
      if (cards.length >= 4 || mermaid(m[1]!) == null) return m[0]!;
      cards.add({'template': 'diagram', 'title': '', 'mermaid': m[1]!.trim()});
      return '';
    });
    return (text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(), cards);
  }

  /// The rows, top to bottom: a box stands under everything that leads to it. `row` wins when the brain gave one.
  List<List<DiagramBox>> rows(int across) {
    final depth = {for (final b in boxes) b.id: 0};
    final back = _loops();
    // As many rounds as there are boxes always settles a graph without loops.
    for (var i = 0; i < boxes.length; i++) {
      var moved = false;
      for (final a in arrows) {
        if (back.contains(a)) continue;
        if (depth[a.to]! < depth[a.from]! + 1) {
          depth[a.to] = depth[a.from]! + 1;
          moved = true;
        }
      }
      if (!moved) break;
    }
    final by = <int, List<DiagramBox>>{};
    for (final b in boxes) {
      (by[b.row ?? depth[b.id]!] ??= []).add(b);
    }
    return [
      for (final k in by.keys.toList()..sort())
        for (var i = 0; i < by[k]!.length; i += across) by[k]!.sublist(i, min(i + across, by[k]!.length))
    ];
  }

  /// Arrows that go back to a box already on the way: they are drawn, but they do not push boxes down.
  Set<DiagramArrow> _loops() {
    final out = <DiagramArrow>{}, state = <String, int>{};
    final next = <String, List<DiagramArrow>>{};
    for (final a in arrows) {
      (next[a.from] ??= []).add(a);
    }
    void walk(String id) {
      state[id] = 1;
      for (final a in next[id] ?? const <DiagramArrow>[]) {
        if (state[a.to] == 1) {
          out.add(a);
        } else if (state[a.to] == null) {
          walk(a.to);
        }
      }
      state[id] = 2;
    }

    for (final b in boxes) {
      if (state[b.id] == null) walk(b.id);
    }
    return out;
  }

  /// Said out loud or read by a screen reader.
  String get words => '${title.isEmpty ? 'Diagram' : title}. ${[
        for (final b in boxes) '${b.title}${b.sub.isEmpty ? '' : ', ${b.sub}'}${b.items.isEmpty ? '' : ': ${b.items.map((i) => '${i.$1} ${i.$2}'.trim()).join(', ')}'}'
      ].join('. ')}';

  // ── The player's own plan ──

  static final _wants = RegExp(r'\b(?:diagram|map|draw|chart|visual|picture)\b', caseSensitive: false);
  static final _mine = RegExp(r'\b(?:my|whole|the)\b.*\b(?:plan|timetable|skills?|master(?:y|ies))\b', caseSensitive: false);

  /// "show me my whole plan in a diagram", "draw my skills": answered from the plan itself, without a model.
  static bool asksForPlan(String t) => t.length < 90 && _wants.hasMatch(t) && _mine.hasMatch(t) && !RegExp(r'\b(?:for|to|about|of)\s+(?:a|an|how)\b', caseSensitive: false).hasMatch(t);

  /// The plan as cards: the skills by group with their share, and the week with the dates it changes.
  static List<Map<String, dynamic>> plan(Plan p) {
    String share(num v) => v == v.roundToDouble() ? '${v.round()}%' : '${v.toStringAsFixed(1)}%';
    double of(Skill k) => (p.skillPlan(k.id)['share'] as num?)?.toDouble() ?? 0;
    const tones = ['purple', 'gold', 'green', 'blue', 'red'];
    final groups = p.skillGroups.entries.where((g) => g.value.isNotEmpty).toList();
    final out = <Map<String, dynamic>>[];
    if (groups.isNotEmpty) {
      out.add({
        'template': 'diagram',
        'title': 'My skills',
        'boxes': [
          {'id': 'me', 'title': p.s.profile.aim.isEmpty ? 'My plan' : p.s.profile.aim, 'sub': '${p.s.skills.length} skills'},
          for (final (i, g) in groups.indexed)
            {
              'id': 'g$i',
              'title': g.key,
              'sub': [if (g.value.fold<double>(0, (a, k) => a + of(k)) case final t when t > 0) '${t.round()}% of your time'].join(),
              'tone': tones[i % tones.length],
              'items': [for (final k in g.value) [k.name, of(k) > 0 ? share(of(k)) : 'Lv ${k.level}']],
            },
        ],
        'arrows': [for (var i = 0; i < groups.length; i++) ['me', 'g$i']],
      });
    }
    if (p.exists) {
      final seasons = p.seasons;
      out.add({
        'template': 'diagram',
        'title': 'My week and my dates',
        'boxes': [
          {'id': 'now', 'title': '${p.modeName(p.mode)} day', 'sub': 'today', 'tone': 'gold', 'row': 0},
          for (final (i, x) in seasons.indexed) {'id': 's$i', 'title': x.name, 'sub': '${x.from} to ${x.to}', 'tone': 'purple', 'row': 1},
          for (var d = 1; d <= 7; d++)
            {'id': 'd$d', 'title': Plan.dayNames[d - 1], 'sub': p.theme(d).isEmpty ? p.modeName(p.defaultMode(d)) : p.theme(d), 'row': 2, if (d == p.weekday) 'tone': 'gold'},
        ],
        'arrows': [
          if (seasons.isNotEmpty) ['now', 's0'],
          for (var i = 1; i < seasons.length; i++) ['s${i - 1}', 's$i'],
        ],
      });
    }
    return out;
  }
}
