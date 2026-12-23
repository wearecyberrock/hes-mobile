import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../hub/brand.dart';
import '../../hub/hud.dart';
import '../engine/engine.dart';
import '../engine/models.dart';

export '../../hub/brand.dart';
export '../../hub/hud.dart';

/// The HES [ SYSTEM ] look: the Assimilis graphite panels with the violet of HES on the desktop.
class Hes {
  static const sys = Color(0xFFA06BF2); // HES violet, as on the desktop
  static const sysSoft = Color(0xFFCDB2FB);
  static const gold = Color(0xFFFFB300);
  static const red = Color(0xFFEF4444);
  static const green = Color(0xFF34D399);
  static const purple = AssimilisBrand.violet;
  static const bg = Color(0xFF0E0A18);
  static const blue = Color(0xFF38BDF8);

  static Color statColor(StatId s) => switch (s) {
        StatId.VIT => const Color(0xFF34D399),
        StatId.STR => const Color(0xFFEF4444),
        StatId.INT => const Color(0xFF38BDF8),
        StatId.WIS => const Color(0xFFA78BFA),
        StatId.CHA => const Color(0xFFF472B6),
        StatId.DSC => const Color(0xFFFFB300),
      };

  static Color kindColor(QuestKind k) => switch (k) {
        QuestKind.daily => sys,
        QuestKind.urgent => red,
        QuestKind.boss => const Color(0xFFFF7043),
        QuestKind.recovery => red,
        QuestKind.dungeon => blue,
        QuestKind.side => green,
        QuestKind.hidden => gold,
      };

  static Color noticeColor(NoticeLevel l) => switch (l) {
        NoticeLevel.info => sys,
        NoticeLevel.gold => gold,
        NoticeLevel.urgent => red,
      };

  static ThemeData theme() {
    final t = AssimilisBrand.theme();
    return t.copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: t.colorScheme.copyWith(primary: sys, secondary: gold),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: sys),
      inputDecorationTheme: t.inputDecorationTheme.copyWith(
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: sys)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: sys.withValues(alpha: 0.18),
          foregroundColor: sysSoft,
          side: const BorderSide(color: sys),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
          textStyle: AssimilisBrand.label(12, color: sysSoft),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: sysSoft,
          side: const BorderSide(color: AssimilisBrand.line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: sysSoft)),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? sys : AssimilisBrand.muted),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? sys.withValues(alpha: 0.35) : AssimilisBrand.raised),
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStateProperty.all(sys)),
      listTileTheme: const ListTileThemeData(iconColor: sysSoft, textColor: AssimilisBrand.text),
    );
  }

  static void toast(String msg) {
    if (msg.isEmpty) return;
    final ctx = Get.context;
    final bottomInset = ctx == null ? 16.0 : (MediaQuery.of(ctx).viewPadding.bottom + 12.0);
    Get.rawSnackbar(
      messageText: Text(msg, style: AssimilisBrand.body(13)),
      backgroundColor: AssimilisBrand.raised,
      borderColor: sys,
      borderWidth: 1,
      margin: EdgeInsets.fromLTRB(12, 12, 12, bottomInset),
      duration: const Duration(seconds: 3),
    );
  }
}

/// Page scaffold for HES sub-screens.
class HesPage extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget body;
  final List<Widget>? actions;
  final Widget? fab;
  const HesPage({super.key, required this.title, this.subtitle, required this.body, this.actions, this.fab});

  @override
  Widget build(BuildContext context) => Theme(
        data: Hes.theme(),
        child: Scaffold(
          backgroundColor: Hes.bg,
          floatingActionButton: fab,
          appBar: AppBar(
            backgroundColor: Hes.bg,
            centerTitle: true,
            title: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('[ ${title.toUpperCase()} ]',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AssimilisBrand.display(15, color: Hes.sysSoft).copyWith(shadows: [const Shadow(color: Hes.sys, blurRadius: 12)])),
              if (subtitle != null)
                Text(subtitle!, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(9.5)),
            ]),
            actions: actions,
          ),
          body: Stack(children: [
            const Positioned.fill(child: CustomPaint(painter: SysGrid())),
            Positioned.fill(child: SafeArea(top: false, child: body)),
          ]),
        ),
      );
}

class SysGrid extends CustomPainter {
  const SysGrid();
  @override
  void paint(Canvas c, Size s) {
    // Subtle top-center holographic aura + lower-right violet nebula
    final aura1 = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.0, -0.85),
        radius: 0.95,
        colors: [Hes.sys.withValues(alpha: 0.11), Colors.transparent],
      ).createShader(Offset.zero & s);
    c.drawRect(Offset.zero & s, aura1);

    final aura2 = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.9, 0.85),
        radius: 0.85,
        colors: [Hes.purple.withValues(alpha: 0.08), Colors.transparent],
      ).createShader(Offset.zero & s);
    c.drawRect(Offset.zero & s, aura2);

    final p = Paint()..color = Hes.sys.withValues(alpha: 0.032);
    final dot = Paint()..color = Hes.sys.withValues(alpha: 0.095);
    const step = 36.0;
    for (var x = 0.0; x < s.width; x += step) {
      c.drawLine(Offset(x, 0), Offset(x, s.height), p);
    }
    for (var y = 0.0; y < s.height; y += step) {
      c.drawLine(Offset(0, y), Offset(s.width, y), p);
    }
    for (var x = step; x < s.width; x += step * 2) {
      for (var y = step; y < s.height; y += step * 2) {
        c.drawCircle(Offset(x, y), 1.1, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A [ SYSTEM ] window: violet-bracketed panel.
class SysPanel extends StatelessWidget {
  final Widget child;
  final String? title;
  final Widget? trailing;
  final Color accent;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  const SysPanel({super.key, required this.child, this.title, this.trailing, this.accent = Hes.sys, this.onTap, this.padding = const EdgeInsets.all(14)});
  @override
  Widget build(BuildContext context) =>
      HudPanel(accent: accent, title: title, trailing: trailing, onTap: onTap, padding: padding, child: child);
}

class SysHeader extends StatelessWidget {
  final String text;
  final Color color;
  final Widget? trailing;
  const SysHeader(this.text, {super.key, this.color = Hes.sys, this.trailing});
  @override
  Widget build(BuildContext context) => HudHeader(text, color: color, trailing: trailing);
}

/// Locked by Fog of War: shown instead of a feature until its day.
class FogLock extends StatelessWidget {
  final String name;
  final int days;
  const FogLock(this.name, this.days, {super.key});
  @override
  Widget build(BuildContext context) => SysPanel(
        accent: AssimilisBrand.faint,
        child: Row(children: [
          const Icon(Icons.lock_outline, color: AssimilisBrand.faint, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text('$name unlocks in $days day${days == 1 ? '' : 's'}. Keep your streak to unlock it sooner.', style: AssimilisBrand.label(11))),
        ]),
      );
}

/// The graph the VPS Core draws: quests are promises, brains, the three agents, recent events as memory, skills,
/// addons as tools, stats as records, meals on the canvas, shields as system objects, Assimilis as external.
Map<String, dynamic> coreGraph(HesState s, {String brain = 'auto', bool assimilis = false}) {
  final open = s.quests.where((q) => !q.completed).take(14);
  final e = HesEngine(s);
  final lv = e.level;
  final daily = e.todaysDailies;
  return {
    // Read by the HUD Core (assets/core/hes-hud.js).
    'hud': {
      'level': lv.level,
      'rank': e.rank,
      'xp': lv.next == 0 ? 0 : lv.xp / lv.next,
      'stats': {for (final st in StatId.values) st.name: s.stats[st] ?? 10},
      'quests': daily.length,
      'questsDone': daily.where((q) => q.completed).length,
      'streak': s.streak,
      'brain': brain,
    },
    'rings': {
      'promises': [
        for (final q in open) {'id': 'q:${q.id}', 'label': q.title, 'sub': q.kind.name, 'status': q.kind == QuestKind.urgent ? 'urgent' : 'open'},
      ],
      'brains': [
        {'id': 'brain:active', 'label': brain.toUpperCase()},
        {'id': 'brain:core', 'label': 'System Core (local)'},
        if (assimilis) {'id': 'brain:assimilis', 'label': 'Assimilis'},
      ],
      'agents': const [
        {'id': 'agent:phone', 'label': 'Phone Control'},
        {'id': 'agent:guard', 'label': 'Focus Shield'},
        {'id': 'agent:search', 'label': 'Search'},
      ],
      'memory': [for (final e in s.events.reversed.take(18)) {'id': 'ev:${e.id}', 'label': e.summary, 'sub': e.kind}],
      'skills': [for (final k in s.skills) {'id': 'sk:${k.id}', 'label': k.name}],
      'tools': [for (final a in s.addons.take(10)) {'id': 'ad:${a['id']}', 'label': '${a['name']}'}],
      'records': [for (final st in StatId.values) {'id': 'st:${st.name}', 'label': '${st.name} ${(s.stats[st] ?? 10).toStringAsFixed(1)}'}],
      'canvas': [for (final m in s.meals.reversed.take(8)) {'id': 'ml:${m.id}', 'label': '${m.label} (${m.calories} kcal)'}],
      'server': [for (final r in s.guardRules.where((r) => r.enabled)) {'id': 'gr:${r.id}', 'label': r.label}],
      'external': [
        {'id': 'ext:sync', 'label': assimilis ? 'Assimilis linked' : 'Standalone'},
      ],
    },
    'links': [
      for (final q in open.take(8)) {'from': 'q:${q.id}', 'to': 'st:${q.stat.name}'},
    ],
    'memories': [
      {'store': 'events', 'label': 'Events', 'count': s.events.length},
      {'store': 'facts', 'label': 'Facts', 'count': s.facts.length},
      {'store': 'meals', 'label': 'Meals', 'count': s.meals.length},
    ],
  };
}

String hm(int h, int m) => '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
