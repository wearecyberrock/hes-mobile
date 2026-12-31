import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../engine/jobs.dart';
import '../engine/places.dart';
import '../engine/plan.dart';
import '../engine/triggers.dart';
import '../hes_controller.dart';
import 'hes_ui.dart';
import 'holo_widgets.dart';

/// PLACES: where the player is, their places and trips, today's path, and the rooms at home.
class PlacesView extends StatefulWidget {
  const PlacesView({super.key});
  @override
  State<PlacesView> createState() => _PlacesViewState();
}

class _PlacesViewState extends State<PlacesView> {
  HesController get hes => HesController.to;
  String said = '';
  bool busy = false;
  DateTime day = DateTime.now();

  Future<void> _do(String type, Map<String, dynamic> args) async {
    if (busy) return;
    setState(() => busy = true);
    final r = await hes.run(BrainAction(type, args), player: 'button').catchError((Object e) => '$e');
    if (mounted) {
      setState(() {
        busy = false;
        said = r ?? '';
      });
    }
  }

  Future<String?> _ask(String title, String hint, {String was = ''}) {
    final c = TextEditingController(text: was);
    return Get.dialog<String>(AlertDialog(
      title: Text(title, style: AssimilisBrand.body(16, w: FontWeight.w700)),
      content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint), onSubmitted: (v) => Get.back(result: v.trim())),
      actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), FilledButton(onPressed: () => Get.back(result: c.text.trim()), child: const Text('OK'))],
    ));
  }

  Future<void> _named(String title, String hint, String type, Map<String, dynamic> Function(String) args) async {
    final v = await _ask(title, hint);
    if (v != null && v.isNotEmpty) await _do(type, args(v));
  }

  static String _t(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return Plan.hm(d.hour * 60 + d.minute);
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Places',
        subtitle: 'STAYS ON THIS PHONE',
        body: Obx(() {
          hes.rev.value;
          final p = hes.places, all = p.all..sort((a, b) => b.minutes.compareTo(a.minutes)), named = all.where((x) => x.named).toList(), un = all.where((x) => !x.named && (x.visits > 1 || x.minutes > 60)).take(4).toList();
          final visits = p.dayOf(day), walking = hes.state.ext['walkNow'] is Map;
          final waits = Jobs(hes.state.ext).upcoming.where((j) => j.when != null).toList();
          String name(String id) => p.byId(id)?.name ?? 'Somewhere';
          final ways = <(Place, Place)>[
            for (final a in named)
              for (final b in named)
                if (a.id != b.id && p.usual(a.id, b.id) != null) (a, b),
          ]..sort((x, y) => p.usual(y.$1.id, y.$2.id)!.times.compareTo(p.usual(x.$1.id, x.$2.id)!.times));
          return ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 40), children: [
            if (!p.on)
              SysPanel(
                accent: Hes.gold,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Let me learn your places', style: AssimilisBrand.body(15, w: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('I learn where you go, how long the way takes, and when to leave. It never leaves this phone.', style: AssimilisBrand.body(13, color: AssimilisBrand.muted)),
                  const SizedBox(height: 10),
                  FilledButton(onPressed: () => _do('place', {'do': 'follow', 'on': true}), child: const Text('START')),
                ]),
              ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(onPressed: busy ? null : () => _do('place', {'do': 'here'}), child: const Text('WHAT IS HERE?')),
              OutlinedButton(onPressed: busy ? null : () => _named('This is…', 'home, school, the gym', 'place', (v) => {'do': 'save', 'name': v}), child: const Text('THIS IS…')),
              OutlinedButton(onPressed: busy ? null : () => _named('Find a place', 'pharmacy in Half Way Tree', 'place', (v) => {'do': 'find', 'query': v}), child: const Text('FIND')),
              OutlinedButton(onPressed: busy ? null : () => _do('place', {'do': 'map'}), child: const Text('SAVE THE MAP')),
            ]),
            if (busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
            if (said.isNotEmpty && !busy) Padding(padding: const EdgeInsets.only(top: 10), child: SysPanel(child: SelectableText(said, style: AssimilisBrand.body(13.5)))),
            if (un.isNotEmpty) const SysHeader('What are these?', color: Hes.gold),
            for (final x in un)
              _row(Icons.help_outline, '${x.visits} visit${x.visits == 1 ? '' : 's'}, ${Places.span(x.minutes)}', '${p.guess(x.id).isEmpty ? 'Last there' : 'Maybe ${p.guess(x.id)}. Last there'} ${Plan.dayNames[DateTime.fromMillisecondsSinceEpoch(x.last).weekday - 1]}',
                  trailing: TextButton(
                      onPressed: () async {
                        final v = await _ask('What is this place?', 'home, school, the gym', was: p.guess(x.id) == 'Home' ? 'Home' : '');
                        if (v != null && v.isNotEmpty) await _do('place', {'do': 'name', 'id': x.id, 'name': v});
                      },
                      child: const Text('NAME'))),
            SysHeader('${day.day}/${day.month}, ${Plan.dayNames[day.weekday - 1]}',
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(tooltip: 'Day before', onPressed: () => setState(() => day = DateTime(day.year, day.month, day.day - 1)), icon: const Icon(Icons.chevron_left)),
                  IconButton(tooltip: 'Day after', onPressed: DateUtils.isSameDay(day, DateTime.now()) ? null : () => setState(() => day = DateTime(day.year, day.month, day.day + 1)), icon: const Icon(Icons.chevron_right)),
                ])),
            if (visits.isEmpty) Text(p.on ? 'Nothing learned for this day yet.' : 'I was not following that day.', style: AssimilisBrand.body(13, color: AssimilisBrand.muted)),
            if (visits.length > 1) SizedBox(height: 150, child: CustomPaint(painter: _Path([for (final v in visits) ?p.byId(v.place)]))),
            for (final v in visits) _row(Icons.place_outlined, name(v.place), '${_t(v.from)} to ${_t(v.to)} · ${Places.span(v.min)}'),
            if (ways.isNotEmpty) const SysHeader('Your ways', color: Hes.green),
            for (final w in ways.take(8)) _row(Icons.route_outlined, '${w.$1.name} → ${w.$2.name}', p.way(w.$1, w.$2).split(': ').last),
            if (named.isNotEmpty) const SysHeader('Your places'),
            for (final x in named)
              _row(Icons.place, x.name, x.visits == 0 ? 'Not visited since you saved it' : '${x.visits} visit${x.visits == 1 ? '' : 's'} · ${Places.span(x.minutes)} in all',
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'name') {
                        final n = await _ask('New name', x.name, was: x.name);
                        if (n != null && n.isNotEmpty) await _do('place', {'do': 'name', 'id': x.id, 'name': n});
                      } else {
                        await _do('place', {'do': v, 'name': x.name, 'to': x.name});
                      }
                    },
                    itemBuilder: (_) => const [PopupMenuItem(value: 'go', child: Text('Take me there')), PopupMenuItem(value: 'time', child: Text('How long from here?')), PopupMenuItem(value: 'name', child: Text('Rename')), PopupMenuItem(value: 'remove', child: Text('Forget'))],
                  )),
            if (waits.isNotEmpty) const SysHeader('Waiting for a moment', color: Hes.purple),
            for (final j in waits)
              _row(Icons.bolt_outlined, j.title, '${Trigger.label(j.when)}${j.always ? ', every time' : ''}${j.status == 'needs_ok' ? ' · needs your yes' : ''}',
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (j.status == 'needs_ok') TextButton(onPressed: () => hes.approveJob(j.id), child: const Text('APPROVE')),
                    IconButton(tooltip: 'Remove', onPressed: () => hes.removeJob(j.id), icon: const Icon(Icons.close, size: 18)),
                  ])),
            const SysHeader('Rooms', color: Hes.sys),
            Text('Walk through the house with me once. I learn the steps, the turns, and which room is which.', style: AssimilisBrand.body(12.5, color: AssimilisBrand.muted)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (!walking)
                OutlinedButton(
                    onPressed: busy
                        ? null
                        : () async {
                            final a = await _ask('Where do we start?', 'front door');
                            if (a == null || a.isEmpty) return;
                            final b = await _ask('Where do we go?', 'my room');
                            if (b != null && b.isNotEmpty) await _do('room', {'do': 'walk', 'from': a, 'to': b});
                          },
                    child: const Text('WALK WITH ME')),
              if (walking) FilledButton(onPressed: busy ? null : () => _do('room', {'do': 'stop'}), child: const Text('I AM HERE')),
              OutlinedButton(onPressed: busy ? null : () => _named('Which room is this?', 'kitchen', 'room', (v) => {'do': 'here', 'name': v}), child: const Text('THIS ROOM IS…')),
              OutlinedButton(onPressed: busy ? null : () => _do('room', {'do': 'where'}), child: const Text('WHICH ROOM AM I IN?')),
            ]),
            for (final pl in named) ..._rooms(Rooms(hes.state.ext, pl.id), pl),
            if (p.on || p.visits.isNotEmpty) ...[
              const SysHeader('Yours to stop', color: Hes.red),
              Wrap(spacing: 8, children: [
                if (p.on) OutlinedButton(onPressed: () => _do('place', {'do': 'follow', 'on': false}), child: const Text('STOP FOLLOWING')),
                OutlinedButton(
                    onPressed: () async {
                      if (!await hes.askYes('Wipe where you have been?', 'All visits, trips and unnamed places go. The places you named stay.', yes: 'WIPE IT')) return;
                      await hes.wipePlaces();
                      if (mounted) setState(() => said = 'Wiped.');
                    },
                    child: const Text('WIPE HISTORY')),
              ]),
            ],
          ]);
        }),
      );

  List<Widget> _rooms(Rooms r, Place pl) => r.names.isEmpty
      ? const []
      : [
          const SizedBox(height: 10),
          SysPanel(
            title: pl.name.toUpperCase(),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 6, children: [for (final n in r.names) HoloPill('$n${r.prints(n).isEmpty ? '' : ' · ${r.prints(n).length}'}', color: Hes.sys)]),
              for (final w in r.walks) Padding(padding: const EdgeInsets.only(top: 6), child: Text(r.way('${w['a']}', '${w['b']}'), style: AssimilisBrand.body(12.5))),
            ]),
          ),
        ];

  Widget _row(IconData icon, String title, String sub, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: SysPanel(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          child: Row(children: [
            Icon(icon, size: 18, color: Hes.sys),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AssimilisBrand.body(13.5, w: FontWeight.w600)),
                Text(sub, style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
              ]),
            ),
            ?trailing,
          ]),
        ),
      );
}

/// The day as a line from stop to stop. No map tiles, so nothing is asked from the internet.
class _Path extends CustomPainter {
  final List<Place> stops;
  _Path(this.stops);
  @override
  void paint(Canvas c, Size s) {
    if (stops.length < 2) return;
    final la = stops.map((p) => p.lat), ln = stops.map((p) => p.lng);
    final minLa = la.reduce(min), minLn = ln.reduce(min), h = max(la.reduce(max) - minLa, 1e-4), w = max(ln.reduce(max) - minLn, 1e-4), k = min((s.width - 80) / w, (s.height - 44) / h);
    Offset at(Place p) => Offset(40 + (s.width - 80 - w * k) / 2 + (p.lng - minLn) * k, s.height - 26 - (p.lat - minLa) * k);
    final line = Paint()
      ..color = Hes.sys.withValues(alpha: .6)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (var i = 1; i < stops.length; i++) {
      c.drawLine(at(stops[i - 1]), at(stops[i]), line);
    }
    final told = <String>{};
    for (final p in stops) {
      c.drawCircle(at(p), 5, Paint()..color = Hes.gold);
      if (!told.add(p.id)) continue;
      final t = TextPainter(text: TextSpan(text: p.name, style: AssimilisBrand.body(10.5, color: AssimilisBrand.text)), textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')..layout(maxWidth: 90);
      t.paint(c, at(p) + Offset(-t.width / 2, 7));
    }
  }

  @override
  bool shouldRepaint(_Path o) => o.stops.length != stops.length || o.stops.lastOrNull?.id != stops.lastOrNull?.id;
}
