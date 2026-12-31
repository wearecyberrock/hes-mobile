import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:installed_apps/app_info.dart';

import '../brain/actions.dart';
import '../engine/home.dart';
import '../engine/life.dart';
import '../hes_controller.dart';
import 'core_view.dart';
import 'hes_ui.dart';
import 'launcher_view.dart';
import 'life_view.dart';
import 'popups_view.dart';

/// The home page that follows the day (engine/home.dart): a mood, one next thing with one button, what HES did while
/// they were away, the people and apps for this hour, and add-ons that put something here.
class LivingHome extends StatefulWidget {
  final VoidCallback onOpenSystem;
  final Widget clock, dock;
  final bool active;
  const LivingHome({super.key, required this.onOpenSystem, required this.clock, required this.dock, this.active = true});
  @override
  State<LivingHome> createState() => _LivingHomeState();
}

class _LivingHomeState extends State<LivingHome> {
  final _ask = TextEditingController();
  Map<String, AppInfo> _apps = const {};
  double _pull = 0;
  HesController get hes => HesController.to;

  static const _tone = {
    HomeFace.wake: Hes.gold, HomeFace.leaving: Hes.red, HomeFace.train: Hes.green, HomeFace.focus: Hes.sys, //
    HomeFace.bad: Hes.green, HomeFace.slipping: Hes.gold, HomeFace.free: Hes.purple, HomeFace.night: Hes.purple,
  };
  // How much of the height the Core gets: big when nothing is needed, small when there is work to do.
  static const _core = {
    HomeFace.wake: .30, HomeFace.leaving: .20, HomeFace.train: .22, HomeFace.focus: .22, //
    HomeFace.bad: .34, HomeFace.slipping: .26, HomeFace.free: .32, HomeFace.night: .46,
  };

  @override
  void initState() {
    super.initState();
    hes.apps().then((l) {
      if (mounted) setState(() => _apps = {for (final a in l) a.packageName: a});
    });
  }

  @override
  void dispose() {
    _ask.dispose();
    super.dispose();
  }

  void _send() {
    final t = _ask.text.trim();
    if (t.isEmpty) return hes.openCore();
    _ask.clear();
    FocusScope.of(context).unfocus();
    hes.openCore();
    hes.send(t);
  }

  @override
  Widget build(BuildContext context) {
    final h = hes.home, f = h.face, tone = _tone[f]!, next = h.next, away = hes.away, people = h.people, tiles = h.tiles;
    final apps = [for (final p in h.apps()) ?_apps[p]];
    return Stack(children: [
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 900),
            decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(0, -.35), radius: 1.1, colors: [tone.withValues(alpha: f == HomeFace.night ? .05 : .13), Colors.transparent])),
          ),
        ),
      ),
      Column(children: [
        widget.clock,
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollStartNotification) _pull = 0;
                if (n is OverscrollNotification && n.dragDetails != null && n.overscroll > 0) {
                  _pull += n.overscroll;
                  if (_pull > 90) {
                    _pull = double.negativeInfinity; // once for each swipe
                    AppDrawer.open();
                  }
                }
                return false;
              },
              child: ListView(physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()), padding: const EdgeInsets.fromLTRB(16, 0, 16, 10), children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: hes.openCore,
                  child: SizedBox(
                    height: math.max(120, box.maxHeight * _core[f]!),
                    child: CustomPaint(
                      foregroundPainter: _RankRing(hes.e.level.next == 0 ? 0 : hes.e.level.xp / hes.e.level.next, tone),
                      child: IgnorePointer(child: Opacity(opacity: f == HomeFace.night ? .55 : 1, child: CoreView(height: double.infinity, interactive: false, caption: 'HES', active: widget.active))),
                    ),
                  ),
                ),
                Text(h.title, style: AssimilisBrand.display(22, color: tone)),
                const SizedBox(height: 2),
                Text(h.line, style: AssimilisBrand.body(13.5, color: AssimilisBrand.muted)),
                const SizedBox(height: 10),
                _next(next, tone),
                for (final a in h.after)
                  InkWell(
                    onTap: () => hes.homeDo(a),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                      child: Row(children: [
                        const Icon(Icons.check_box_outline_blank, size: 17, color: Hes.sysSoft),
                        const SizedBox(width: 10),
                        Expanded(child: Text(a.title, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13.5))),
                        if (a.why != 'Today') Text(a.why, style: AssimilisBrand.label(9)),
                      ]),
                    ),
                  ),
                if (hes.e.inPenaltyZone) Padding(padding: const EdgeInsets.only(top: 6), child: Text('PENALTY ZONE ACTIVE', style: AssimilisBrand.label(11, color: Hes.red))),
                if (away.isNotEmpty) _away(away),
                if (tiles.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final t in tiles)
                        SizedBox(
                          width: tiles.length == 1 ? double.infinity : (box.maxWidth - 40) / 2,
                          child: SysPanel(
                            padding: const EdgeInsets.all(10),
                            accent: switch (t.accent) { 'gold' => Hes.gold, 'green' => Hes.green, 'red' => Hes.red, 'purple' => Hes.purple, _ => Hes.sys },
                            onTap: () => PopupsView.openAddon(t.id),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(t.name.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(9)),
                              const SizedBox(height: 3),
                              Text(t.text.isEmpty ? 'Open' : t.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13.5, w: FontWeight.w600)),
                            ]),
                          ),
                        ),
                    ]),
                  ),
                if (people.isNotEmpty) _people(people),
                if (apps.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      for (final a in apps)
                        InkWell(
                          onTap: () => AppDrawer.launch(a),
                          child: Column(children: [
                            a.icon == null ? const Icon(Icons.android, size: 40, color: AssimilisBrand.muted) : Image.memory(a.icon!, width: 42, height: 42, gaplessPlayback: true),
                            const SizedBox(height: 4),
                            SizedBox(width: 60, child: Text(a.name, maxLines: 1, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(9))),
                          ]),
                        ),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
          child: Row(children: [
            InkWell(onTap: widget.onOpenSystem, child: RankBadge(hes.e.rank, size: 36)),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _ask,
                onSubmitted: (_) => _send(),
                textInputAction: TextInputAction.send,
                decoration: InputDecoration(isDense: true, hintText: 'Ask HES anything', suffixIcon: IconButton(tooltip: 'Send', icon: const Icon(Icons.arrow_upward, size: 19), onPressed: _send)),
              ),
            ),
            const SizedBox(width: 10),
            Text('${hes.state.streak}', style: AssimilisBrand.display(13, color: Hes.green)),
            const Icon(Icons.local_fire_department, size: 14, color: Hes.green),
          ]),
        ),
        widget.dock,
      ]),
    ]);
  }

  Widget _next(HomeAct a, Color tone) => SysPanel(
        accent: tone,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(a.title, style: AssimilisBrand.body(17, w: FontWeight.w700)),
          if (a.why.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text(a.why, style: AssimilisBrand.body(13, color: AssimilisBrand.muted))),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: FilledButton(style: FilledButton.styleFrom(backgroundColor: tone, foregroundColor: Hes.bg, minimumSize: const Size(0, 46)), onPressed: () => hes.homeDo(a), child: Text(a.button))),
            if (a.kind != 'rest') TextButton(onPressed: () => hes.homeSkip(a), child: const Text('NOT NOW')),
          ]),
        ]),
      );

  Widget _away(List<({String text, String why, String undo})> l) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: SysPanel(
          accent: Hes.sys,
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('WHILE YOU WERE AWAY', style: AssimilisBrand.label(10, color: Hes.sysSoft))),
              TextButton(onPressed: hes.awayRead, child: const Text('GOT IT')),
            ]),
            for (final x in l)
              Row(children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(x.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13)),
                      if (x.why.isNotEmpty) Text(x.why, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(11.5, color: AssimilisBrand.muted)),
                    ]),
                  ),
                ),
                if (x.undo.isNotEmpty) TextButton(onPressed: () => hes.run(BrainAction('team', {'do': 'undo', 'id': x.undo}), player: 'button'), child: const Text('UNDO')),
              ]),
          ]),
        ),
      );

  Widget _people(List<Map<String, dynamic>> l) {
    final now = DateTime.now(), due = {for (final d in hes.life.due(now)) d.id: d.kind};
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(children: [
        for (final p in l)
          Expanded(
            child: InkWell(
              onTap: () => hes.openCore(draft: 'Write to ${p['name']} on WhatsApp: '),
              onLongPress: () => Get.to(() => const LifeView()),
              child: Column(children: [
                CircleAvatar(
                  radius: 21,
                  backgroundColor: due[p['id']] == null ? AssimilisBrand.line : Hes.gold,
                  child: CircleAvatar(radius: 19, backgroundColor: AssimilisBrand.panel, child: Text('${p['name']}'.trim().characters.first.toUpperCase(), style: AssimilisBrand.display(15))),
                ),
                const SizedBox(height: 3),
                Text('${p['name']}'.split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(9)),
                if (p['born'] is String && LifeBook.daysTo('${p['born']}', now) == 0) Text('BIRTHDAY', style: AssimilisBrand.label(8, color: Hes.gold)),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// The level as a thin ring around the Core.
class _RankRing extends CustomPainter {
  final double part;
  final Color color;
  const _RankRing(this.part, this.color);
  @override
  void paint(Canvas c, Size s) {
    final r = math.min(s.width, s.height) / 2 - 3, o = s.center(Offset.zero), rect = Rect.fromCircle(center: o, radius: r);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color.withValues(alpha: .16);
    c.drawCircle(o, r, p);
    c.drawArc(rect, -math.pi / 2, 2 * math.pi * part.clamp(0, 1), false, p..color = color.withValues(alpha: .85)..strokeCap = StrokeCap.round..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(_RankRing o) => o.part != part || o.color != color;
}
