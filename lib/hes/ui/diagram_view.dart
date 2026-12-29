import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../engine/diagram.dart';
import '../voice/hes_voice.dart';
import 'cards.dart';
import 'hes_ui.dart';

/// Where every box and line goes. Boxes sit in rows with room between them; a line runs only in the gaps between rows
/// and down the side margins, so it never crosses a box.
class DiagramLayout {
  static const boxW = 176.0, gapX = 18.0, gapY = 44.0, margin = 30.0, pad = 10.0;
  final DiagramSpec spec;
  final Map<String, Rect> place = {};
  final List<(DiagramArrow, List<Offset>)> lines = [];
  final Map<String, List<(TextPainter, TextPainter?)>> _items = {};
  final Map<String, (TextPainter, TextPainter?)> _heads = {};
  late final Size size;

  DiagramLayout(this.spec, {int across = 3}) {
    final rows = spec.rows(across);
    final widest = rows.fold<int>(1, (a, r) => max(a, r.length));
    final width = margin * 2 + widest * boxW + (widest - 1) * gapX;
    final rowOf = <String, int>{}, tops = <double>[], bottoms = <double>[];
    var y = 12.0;
    for (final (n, r) in rows.indexed) {
      final h = r.fold<double>(0, (a, b) => max(a, _measure(b)));
      var x = (width - r.length * boxW - (r.length - 1) * gapX) / 2;
      for (final b in r) {
        place[b.id] = Rect.fromLTWH(x, y, boxW, h);
        rowOf[b.id] = n;
        x += boxW + gapX;
      }
      tops.add(y);
      bottoms.add(y + h);
      y += h + gapY;
    }
    size = Size(width, y - gapY + 12 + (spec.arrows.any((a) => rowOf[a.to]! <= rowOf[a.from]!) ? 20 : 0));

    var left = 0, right = 0;
    for (final a in spec.arrows) {
      final f = place[a.from]!, t = place[a.to]!, rf = rowOf[a.from]!, rt = rowOf[a.to]!;
      if (rt == rf + 1) {
        final mid = f.bottom + gapY / 2;
        lines.add((a, f.center.dx == t.center.dx ? [f.bottomCenter, t.topCenter] : [f.bottomCenter, Offset(f.center.dx, mid), Offset(t.center.dx, mid), t.topCenter]));
      } else if (rt == rf && (f.left - t.right).abs() <= gapX + 1 || rt == rf && (t.left - f.right).abs() <= gapX + 1) {
        final on = f.top + 20;
        lines.add((a, t.left > f.left ? [Offset(f.right, on), Offset(t.left, on)] : [Offset(f.left, on), Offset(t.right, on)]));
      } else {
        // Further away: out into the gap, down (or up) a margin, and in through the gap above the target.
        final goLeft = f.center.dx + t.center.dx <= width;
        final lane = (goLeft ? left++ : right++) % 4 * 6.0 + 6;
        final x = goLeft ? lane : width - lane, out = bottoms[rf] + 12, into = tops[rt] - 12;
        lines.add((a, [f.bottomCenter, Offset(f.center.dx, out), Offset(x, out), Offset(x, into), Offset(t.center.dx, into), t.topCenter]));
      }
    }
  }

  static TextPainter _text(String s, TextStyle st, double w, {int lines = 2, TextAlign align = TextAlign.left}) =>
      TextPainter(text: TextSpan(text: s, style: st), textDirection: TextDirection.ltr, maxLines: lines, ellipsis: '…', textAlign: align)..layout(maxWidth: w);

  static Color tone(DiagramBox b) => switch (b.tone) { '' => Hes.sysSoft, final t => HesCard.accentOf(t) };

  double _measure(DiagramBox b) {
    const w = boxW - pad * 2;
    final head = (
      _text(b.title, AssimilisBrand.body(13, w: FontWeight.w700), w, lines: 3),
      b.sub.isEmpty ? null : _text(b.sub, AssimilisBrand.label(10, color: tone(b)), w, lines: 3),
    );
    _heads[b.id] = head;
    var h = pad * 2 + head.$1.height + (head.$2 == null ? 0 : head.$2!.height + 3);
    final rows = <(TextPainter, TextPainter?)>[];
    for (final (label, value) in b.items) {
      final v = value.isEmpty ? null : _text(value, AssimilisBrand.label(10, color: tone(b)), 60, lines: 1);
      final l = _text(label, AssimilisBrand.body(11), w - (v == null ? 0 : v.width + 6));
      rows.add((l, v));
      h += l.height + 4;
    }
    _items[b.id] = rows;
    return h + (b.items.isEmpty ? 0 : 8);
  }

  void paint(Canvas c) {
    final line = Paint()
      ..color = AssimilisBrand.muted
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    for (final (_, pts) in lines) {
      final p = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final o in pts.skip(1)) {
        p.lineTo(o.dx, o.dy);
      }
      c.drawPath(p, line);
      final end = pts.last, d = (end - pts[pts.length - 2]).direction;
      c.drawPath(
          Path()
            ..moveTo(end.dx, end.dy)
            ..lineTo(end.dx - 8 * cos(d - .45), end.dy - 8 * sin(d - .45))
            ..lineTo(end.dx - 8 * cos(d + .45), end.dy - 8 * sin(d + .45))
            ..close(),
          Paint()..color = AssimilisBrand.muted);
    }
    for (final b in spec.boxes) {
      final r = place[b.id]!, col = tone(b), rr = RRect.fromRectAndRadius(r, const Radius.circular(6));
      c.drawRRect(rr, Paint()..color = Color.alphaBlend(col.withValues(alpha: .12), AssimilisBrand.panel));
      c.drawRRect(
          rr,
          Paint()
            ..color = col.withValues(alpha: .8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2);
      final (title, sub) = _heads[b.id]!;
      var y = r.top + pad;
      title.paint(c, Offset(r.left + pad, y));
      y += title.height + 3;
      if (sub != null) {
        sub.paint(c, Offset(r.left + pad, y));
        y += sub.height;
      }
      if (b.items.isNotEmpty) {
        y += 4;
        c.drawLine(Offset(r.left + pad, y), Offset(r.right - pad, y), Paint()..color = col.withValues(alpha: .35));
        y += 4;
      }
      for (final (l, v) in _items[b.id]!) {
        l.paint(c, Offset(r.left + pad, y));
        v?.paint(c, Offset(r.right - pad - v.width, y));
        y += l.height + 4;
      }
    }
    // Words on arrows last, on their own patch, so a line never runs through them.
    for (final (a, pts) in lines) {
      if (a.label.isEmpty) continue;
      final t = _text(a.label, AssimilisBrand.label(9, color: AssimilisBrand.text), 110, lines: 1);
      final mid = pts.length > 2 ? (pts[pts.length - 2] + pts.last) / 2 : (pts.first + pts.last) / 2;
      final box = Rect.fromCenter(center: mid, width: t.width + 6, height: t.height + 2);
      c.drawRect(box, Paint()..color = AssimilisBrand.panel);
      t.paint(c, box.topLeft + const Offset(3, 1));
    }
  }
}

class _Draw extends CustomPainter {
  final DiagramLayout l;
  _Draw(this.l);
  @override
  void paint(Canvas canvas, Size size) => l.paint(canvas);
  @override
  bool shouldRepaint(_Draw old) => old.l != l;
}

/// A diagram inside the chat: fitted to the width, and full screen with zoom when tapped.
class DiagramCard extends StatelessWidget {
  final Map<String, dynamic> card;
  const DiagramCard(this.card, {super.key});

  @override
  Widget build(BuildContext context) {
    final spec = DiagramSpec.from(card);
    if (spec == null) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth.isFinite ? box.maxWidth : 320.0;
      final l = DiagramLayout(spec, across: wide > 560 ? 4 : wide > 440 ? 3 : 2);
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: SysPanel(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (spec.title.isNotEmpty) Text(spec.title.toUpperCase(), style: AssimilisBrand.display(12, color: Hes.sysSoft)),
            Semantics(
              label: spec.words,
              button: true,
              child: GestureDetector(
                key: const ValueKey('diagram'),
                onTap: () => Get.to(() => DiagramPage(spec)),
                child: FittedBox(fit: BoxFit.fitWidth, child: CustomPaint(size: l.size, painter: _Draw(l))),
              ),
            ),
            Text('Tap to open it big', textAlign: TextAlign.right, style: AssimilisBrand.label(8, color: AssimilisBrand.faint)),
          ]),
        ),
      );
    });
  }
}

class DiagramPage extends StatelessWidget {
  final DiagramSpec spec;
  const DiagramPage(this.spec, {super.key});
  @override
  Widget build(BuildContext context) {
    final l = DiagramLayout(spec);
    return Theme(
      data: Hes.theme(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(spec.title.isEmpty ? 'Diagram' : spec.title),
          actions: [IconButton(tooltip: 'Read aloud', icon: const Icon(Icons.volume_up_outlined), onPressed: () => HesVoice.instance.say(spec.words))],
        ),
        body: LayoutBuilder(builder: (_, box) {
          final fit = min(box.maxWidth / l.size.width, 1.0);
          return InteractiveViewer(
            constrained: false,
            minScale: min(fit, .3),
            maxScale: 4,
            boundaryMargin: const EdgeInsets.all(120),
            transformationController: TransformationController(Matrix4.diagonal3Values(fit, fit, 1)),
            child: CustomPaint(size: l.size, painter: _Draw(l)),
          );
        }),
      ),
    );
  }
}
