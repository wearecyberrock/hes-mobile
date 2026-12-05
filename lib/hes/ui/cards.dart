import 'dart:math';

import 'package:flutter/material.dart';

import 'hes_ui.dart';

/// Draws what the brain sends in "cards": `food`, `workout`, or the free-form `panel`. The AI decides the content;
/// these templates only decide how it looks. Every field is optional and a malformed card degrades, never throws.
class HesCard extends StatelessWidget {
  final Map<String, dynamic> card;
  const HesCard(this.card, {super.key});

  static String _s(Object? v) => v == null ? '' : '$v';
  static num? _n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}'.replaceAll(RegExp(r'[^0-9.\-]'), ''));
  static List _l(Object? v) => v is List ? v : const [];
  static Map<String, dynamic> _m(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
  static String _fmt(num? v) => v == null ? '—' : (v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1));

  static Color accentOf(String? name) => switch (name) {
        'gold' => Hes.gold,
        'red' => Hes.red,
        'green' => Hes.green,
        'purple' => Hes.purple,
        _ => Hes.sys,
      };

  @override
  Widget build(BuildContext context) {
    try {
      final body = switch (_s(card['template'])) {
        'food' => _food(_m(card['data'])),
        'workout' => _workout(_m(card['data'])),
        _ => _panel(card['sections'] is List ? card : {...card, ..._m(card['data'])}),
      };
      final accent = switch (_s(card['template'])) {
        'food' => Hes.green,
        'workout' => Hes.red,
        _ => accentOf(_s(card['accent'])),
      };
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: SysPanel(
          accent: accent,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_s(card['title']).isNotEmpty) Text(_s(card['title']).toUpperCase(), style: AssimilisBrand.display(13, color: accent)),
            if (_s(card['subtitle']).isNotEmpty) Text(_s(card['subtitle']), style: AssimilisBrand.label(10, color: AssimilisBrand.muted)),
            const SizedBox(height: 6),
            body,
          ]),
        ),
      );
    } catch (_) {
      return const SizedBox.shrink();
    }
  }

  // ── food ──

  Widget _food(Map<String, dynamic> d) {
    final t = _m(d['total']);
    final items = _l(d['items']).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    final kcal = _n(t['kcal']) ?? items.fold<num>(0, (a, i) => a + (_n(i['kcal']) ?? 0));
    num sum(String k) => _n(t[k]) ?? items.fold<num>(0, (a, i) => a + (_n(i[k]) ?? 0));
    final p = sum('protein'), c = sum('carbs'), f = sum('fat');
    final macroKcal = max(1, p * 4 + c * 4 + f * 9);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(_fmt(kcal), style: AssimilisBrand.display(30, color: Hes.green)),
        const SizedBox(width: 6),
        Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('KCAL', style: AssimilisBrand.label(11, color: AssimilisBrand.muted))),
        const Spacer(),
        if (_s(d['confidence']).isNotEmpty) _Chip('${_s(d['confidence']).toUpperCase()} CONFIDENCE', _s(d['confidence']) == 'high' ? Hes.green : _s(d['confidence']) == 'low' ? Hes.red : Hes.gold),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Row(children: [
          Expanded(flex: max(1, (p * 4 * 100 / macroKcal).round()), child: Container(height: 6, color: Hes.sys)),
          Expanded(flex: max(1, (c * 4 * 100 / macroKcal).round()), child: Container(height: 6, color: Hes.gold)),
          Expanded(flex: max(1, (f * 9 * 100 / macroKcal).round()), child: Container(height: 6, color: Hes.purple)),
        ]),
      ),
      const SizedBox(height: 6),
      Row(children: [
        _Macro('PROTEIN', p, Hes.sys),
        _Macro('CARBS', c, Hes.gold),
        _Macro('FAT', f, Hes.purple),
      ]),
      if (items.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text('PORTIONS', style: AssimilisBrand.label(10, color: AssimilisBrand.faint)),
        for (final i in items)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_s(i['name']), style: AssimilisBrand.body(13)),
                  if (_s(i['portion']).isNotEmpty || i['grams'] != null)
                    Text([_s(i['portion']), if (i['grams'] != null) '${_fmt(_n(i['grams']))} g'].where((x) => x.isNotEmpty).join(' · '),
                        style: AssimilisBrand.label(10, color: AssimilisBrand.muted)),
                ]),
              ),
              Text('${_fmt(_n(i['kcal']))} kcal · ${_fmt(_n(i['protein']))}P', style: AssimilisBrand.label(11, color: AssimilisBrand.text)),
            ]),
          ),
      ],
      if (_s(d['scale']).isNotEmpty) _Line(Icons.straighten, 'Scale: ${_s(d['scale'])}'),
      if (_s(d['sharpen']).isNotEmpty) _Line(Icons.center_focus_strong, _s(d['sharpen'])),
      if (_s(d['fit']).isNotEmpty) _Line(Icons.flag_outlined, _s(d['fit']), Hes.sysSoft),
      if (_s(d['coach']).isNotEmpty) _Line(Icons.bolt, _s(d['coach']), Hes.gold),
    ]);
  }

  // ── workout ──

  Widget _workout(Map<String, dynamic> d) {
    final t = _m(d['total']);
    final ex = _l(d['exercises']).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        _Macro('VOLUME KG', _n(t['volume']), Hes.red),
        _Macro('SETS', _n(t['sets']) ?? ex.fold<num>(0, (a, e) => a + _l(e['sets']).length), Hes.gold),
        _Macro('MIN', _n(t['minutes']), Hes.sys),
      ]),
      for (final e in ex)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(_s(e['name']), style: AssimilisBrand.body(13, w: FontWeight.w600))),
              if (_s(e['best']).isNotEmpty) Text(_s(e['best']), style: AssimilisBrand.label(10, color: Hes.gold)),
            ]),
            const SizedBox(height: 3),
            Wrap(spacing: 4, runSpacing: 4, children: [
              for (final s in _l(e['sets']).whereType<Map>())
                // Gym notation: kg × reps.
                _Chip(s['kg'] == null || _n(s['kg']) == 0 ? '${_fmt(_n(s['reps']))} reps' : '${_fmt(_n(s['kg']))}×${_fmt(_n(s['reps']))}', Hes.sysSoft),
              if (_s(e['distance']).isNotEmpty) _Chip(_s(e['distance']), Hes.sysSoft),
            ]),
          ]),
        ),
      if (_l(d['muscles']).isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(spacing: 4, runSpacing: 4, children: [for (final m in _l(d['muscles'])) _Chip('$m'.toUpperCase(), Hes.red)]),
      ],
      for (final pr in _l(d['prs'])) _Line(Icons.emoji_events_outlined, 'PR: $pr', Hes.gold),
      if (_s(d['next']).isNotEmpty) _Line(Icons.trending_up, 'Next: ${_s(d['next'])}', Hes.green),
    ]);
  }

  // ── panel: the AI's free layout ──

  Widget _panel(Map<String, dynamic> c) {
    final accent = accentOf(_s(c['accent']));
    final out = <Widget>[];
    for (final raw in _l(c['sections']).whereType<Map>()) {
      final s = raw.cast<String, dynamic>();
      final items = _l(s['items']);
      if (_s(s['title']).isNotEmpty) {
        out.add(Padding(padding: const EdgeInsets.only(top: 8, bottom: 2), child: Text(_s(s['title']).toUpperCase(), style: AssimilisBrand.label(10, color: AssimilisBrand.faint))));
      }
      switch (_s(s['kind'])) {
        case 'metrics':
          out.add(Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in items.whereType<Map>()) _Metric(_s(m['label']), _s(m['value']), _s(m['delta']), _s(m['tone'])),
          ]));
        case 'bars':
          final mx = _n(s['max']) ?? items.whereType<Map>().fold<num>(1, (a, m) => max(a, _n(m['value']) ?? 0));
          for (final m in items.whereType<Map>()) {
            final v = (_n(m['value']) ?? 0).toDouble();
            out.add(Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(children: [
                SizedBox(width: 54, child: Text(_s(m['label']), style: AssimilisBrand.label(10, color: AssimilisBrand.muted), overflow: TextOverflow.ellipsis)),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(value: (v / max(1, mx)).clamp(0.0, 1.0), minHeight: 8, color: _tone(_s(m['tone']), accent), backgroundColor: AssimilisBrand.raised),
                  ),
                ),
                SizedBox(width: 52, child: Text(_s(m['text']).isEmpty ? _fmt(v) : _s(m['text']), textAlign: TextAlign.right, style: AssimilisBrand.label(10, color: AssimilisBrand.text))),
              ]),
            ));
          }
        case 'rating':
          for (final m in items.whereType<Map>()) {
            final score = (_n(m['score']) ?? 0).toDouble();
            final mx = (_n(m['max']) ?? 10).toDouble();
            out.add(Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(_s(m['label']), style: AssimilisBrand.body(13))),
                  Text('${_fmt(score)}/${_fmt(mx)}', style: AssimilisBrand.display(13, color: score / mx >= .7 ? Hes.green : score / mx >= .45 ? Hes.gold : Hes.red)),
                ]),
                const SizedBox(height: 3),
                Row(children: [
                  for (var i = 0; i < mx.round().clamp(1, 10); i++)
                    Expanded(child: Container(height: 5, margin: const EdgeInsets.only(right: 2), color: i < score.round() ? accent : AssimilisBrand.raised)),
                ]),
                if (_s(m['note']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(_s(m['note']), style: AssimilisBrand.label(10, color: AssimilisBrand.muted))),
              ]),
            ));
          }
        case 'list':
          for (final i in items) {
            out.add(_Line(Icons.chevron_right, '$i', AssimilisBrand.text));
          }
        case 'steps':
          for (final (n, i) in items.indexed) {
            out.add(Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 18,
                  height: 18,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(border: Border.all(color: accent), borderRadius: BorderRadius.circular(3)),
                  child: Text('${n + 1}', style: AssimilisBrand.label(10, color: accent)),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text('$i', style: AssimilisBrand.body(13))),
              ]),
            ));
          }
        case 'table':
          final cols = _l(s['columns']).map((x) => '$x').toList();
          final rows = _l(s['rows']).whereType<List>().toList();
          out.add(SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 26,
              dataRowMinHeight: 24,
              dataRowMaxHeight: 30,
              columnSpacing: 14,
              horizontalMargin: 0,
              columns: [for (final c in cols) DataColumn(label: Text(c.toUpperCase(), style: AssimilisBrand.label(10, color: AssimilisBrand.faint)))],
              rows: [
                for (final r in rows)
                  DataRow(cells: [for (var i = 0; i < cols.length; i++) DataCell(Text(i < r.length ? '${r[i]}' : '', style: AssimilisBrand.label(11, color: AssimilisBrand.text)))]),
              ],
            ),
          ));
        default:
          final text = _s(s['text']).isNotEmpty ? _s(s['text']) : items.join('\n');
          if (text.isNotEmpty) out.add(Padding(padding: const EdgeInsets.only(top: 4), child: Text(text, style: AssimilisBrand.body(13))));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }

  static Color _tone(String tone, Color fallback) => switch (tone) {
        'good' => Hes.green,
        'bad' => Hes.red,
        'warn' => Hes.gold,
        _ => fallback,
      };
}

class _Macro extends StatelessWidget {
  final String label;
  final num? value;
  final Color color;
  const _Macro(this.label, this.value, this.color);
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(HesCard._fmt(value), style: AssimilisBrand.display(17, color: color)),
          Text(label, style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
        ]),
      );
}

class _Metric extends StatelessWidget {
  final String label, value, delta, tone;
  const _Metric(this.label, this.value, this.delta, this.tone);
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 92),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(color: AssimilisBrand.raised.withValues(alpha: .6), border: Border.all(color: AssimilisBrand.line), borderRadius: BorderRadius.circular(4)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(), style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
          Text(value, style: AssimilisBrand.display(16, color: HesCard._tone(tone, Hes.sys))),
          if (delta.isNotEmpty) Text(delta, style: AssimilisBrand.label(10, color: HesCard._tone(tone, AssimilisBrand.muted))),
        ]),
      );
}

class _Chip extends StatelessWidget {
  final String text;
  final Color color;
  const _Chip(this.text, this.color);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(border: Border.all(color: color.withValues(alpha: .7)), borderRadius: BorderRadius.circular(3)),
        child: Text(text, style: AssimilisBrand.label(9, color: color)),
      );
}

class _Line extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;
  const _Line(this.icon, this.text, [this.color = AssimilisBrand.muted]);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: AssimilisBrand.body(12, color: color))),
        ]),
      );
}
