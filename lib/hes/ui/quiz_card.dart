import 'package:flutter/material.dart';

import '../hes_controller.dart';
import 'hes_ui.dart';

/// A quiz in the chat: tap an answer and it is marked at once, with why, without waiting for the brain. At the end the
/// score, and one tap to go over what was missed. What was tapped is kept in the card, so it is still there later.
class QuizCard extends StatefulWidget {
  final Map<String, dynamic> card;
  final void Function(String say) ask;
  const QuizCard(this.card, {super.key, required this.ask});

  /// The questions that can be marked: two to five answers, one of them right (its words, or its place from 0).
  static List<({String q, List<String> choices, String right, String why})> read(Map<String, dynamic> card) {
    final l = card['items'] is List ? card['items'] as List : card['questions'] is List ? card['questions'] as List : const [];
    final out = <({String q, List<String> choices, String right, String why})>[];
    for (final x in l.whereType<Map>().take(20)) {
      final q = '${x['q'] ?? x['question'] ?? ''}'.trim(), raw = x['choices'] ?? x['answers'] ?? x['options'];
      final c = {for (final a in raw is List ? raw : const []) if ('$a'.trim().isNotEmpty) '$a'.trim()}.take(5).toList();
      final r = x['right'] ?? x['answer'] ?? x['correct'];
      final right = r is int ? (r >= 0 && r < c.length ? c[r] : null) : c.where((a) => a.toLowerCase() == '$r'.trim().toLowerCase()).firstOrNull;
      if (q.isEmpty || c.length < 2 || right == null) continue;
      // Models like to put the right one first: sorted by a number that is the same every time it is drawn.
      int place(String a) => '$a$q'.codeUnits.fold(7, (h, u) => (h * 31 + u) & 0xffffff);
      c.sort((a, b) => place(a).compareTo(place(b)));
      out.add((q: q, choices: c, right: right, why: '${x['why'] ?? ''}'.trim()));
    }
    return out;
  }

  /// The quiz in words for the brain, so "I don't know the 2nd one" is understood, and what they tapped.
  static String words(Map<String, dynamic> card) {
    final l = read(card), did = picked(card);
    return [for (final (i, x) in l.indexed) '${i + 1}. ${x.q} (right: ${x.right}${did['$i'] == null ? '' : '; they said: ${did['$i']}'})'].join(' ');
  }

  static Map<String, dynamic> picked(Map<String, dynamic> card) => card['picked'] is Map ? (card['picked'] as Map).cast<String, dynamic>() : {};

  @override
  State<QuizCard> createState() => _QuizCardState();
}

class _QuizCardState extends State<QuizCard> {
  void _pick(int i, String a) {
    setState(() => widget.card['picked'] = {...QuizCard.picked(widget.card), '$i': a});
    HesController.to.changed();
  }

  @override
  Widget build(BuildContext context) {
    final l = QuizCard.read(widget.card), did = QuizCard.picked(widget.card);
    if (l.isEmpty) return const SizedBox.shrink();
    final title = '${widget.card['title'] ?? ''}'.trim(), missed = [for (final (i, x) in l.indexed) if (did['$i'] != null && did['$i'] != x.right) x.q];
    final over = did.length >= l.length;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SysPanel(
        accent: Hes.green,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text((title.isEmpty ? 'Quiz' : title).toUpperCase(), style: AssimilisBrand.display(13, color: Hes.green)),
          for (final (i, x) in l.indexed) ...[
            Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text('${i + 1}. ${x.q}', style: AssimilisBrand.body(14, w: FontWeight.w600))),
            for (final a in x.choices) _choice(i, a, x.right, did['$i'] as String?),
            if (did['$i'] != null && x.why.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(x.why, style: AssimilisBrand.body(13, color: AssimilisBrand.muted))),
          ],
          if (over) ...[
            const SizedBox(height: 12),
            Text('${l.length - missed.length} of ${l.length} right', style: AssimilisBrand.display(18, color: missed.isEmpty ? Hes.green : Hes.gold)),
            Wrap(spacing: 8, children: [
              if (missed.isNotEmpty) TextButton(onPressed: () => widget.ask('Explain the ones I got wrong: ${missed.join(' ')}'), child: const Text('Explain what I missed')),
              TextButton(onPressed: () => widget.ask('Quiz me on ${title.isEmpty ? 'it' : title} again with new questions'), child: const Text('New questions')),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _choice(int i, String a, String right, String? mine) {
    final done = mine != null, good = a == right, c = !done ? Hes.sys : good ? Hes.green : a == mine ? Hes.red : AssimilisBrand.faint;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        onTap: done ? null : () => _pick(i, a),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(border: Border.all(color: c.withValues(alpha: done && !good && a != mine ? 0.3 : 0.8)), borderRadius: BorderRadius.circular(4)),
          child: Row(children: [
            Expanded(child: Text(a, style: AssimilisBrand.body(14, color: done && !good && a != mine ? AssimilisBrand.muted : AssimilisBrand.text))),
            if (done && good) const Icon(Icons.check, size: 18, color: Hes.green, semanticLabel: 'right'),
            if (done && a == mine && !good) const Icon(Icons.close, size: 18, color: Hes.red, semanticLabel: 'wrong'),
          ]),
        ),
      ),
    );
  }
}
