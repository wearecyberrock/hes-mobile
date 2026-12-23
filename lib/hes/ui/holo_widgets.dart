import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'hes_ui.dart';

/// Custom holographic 240-degree radial arc gauge with tick marks, ambient glow, and live animated sweep.
class HoloArcGauge extends StatelessWidget {
  final double progress; // 0..1
  final String valueText;
  final String label;
  final String? subLabel;
  final Color color;
  final double size;

  const HoloArcGauge({
    super.key,
    required this.progress,
    required this.valueText,
    required this.label,
    this.subLabel,
    this.color = Hes.sys,
    this.size = 122,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: progress.clamp(0.0, 1.0)),
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        builder: (_, anim, __) => CustomPaint(
          painter: _ArcGaugePainter(progress: anim, color: color),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                valueText,
                style: AssimilisBrand.display(size * 0.19, color: AssimilisBrand.text)
                    .copyWith(shadows: [Shadow(color: color.withValues(alpha: 0.75), blurRadius: 12)]),
              ),
              const SizedBox(height: 2),
              Text(label.toUpperCase(), style: AssimilisBrand.label(8.5, color: color, w: FontWeight.w700)),
              if (subLabel != null && subLabel!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(subLabel!, style: AssimilisBrand.label(7.5, color: AssimilisBrand.muted)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ArcGaugePainter extends CustomPainter {
  final double progress;
  final Color color;
  _ArcGaugePainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 10;
    const startAngle = 150 * math.pi / 180;
    const sweepTotal = 240 * math.pi / 180;

    // Outer micro-ticks
    final tickPaint = Paint()
      ..color = color.withValues(alpha: 0.22)
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    const ticks = 24;
    for (var i = 0; i <= ticks; i++) {
      final a = startAngle + (sweepTotal * i / ticks);
      final isMajor = i % 6 == 0;
      final r1 = r + (isMajor ? 6.5 : 4.0);
      final r2 = r + 1.5;
      tickPaint.color = (i / ticks) <= progress ? color.withValues(alpha: isMajor ? 0.9 : 0.45) : color.withValues(alpha: 0.16);
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * r2,
        c + Offset(math.cos(a), math.sin(a)) * r1,
        tickPaint,
      );
    }

    // Track arc
    final track = Paint()
      ..color = const Color(0xFF2B1F45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCircle(center: c, radius: r - 3), startAngle, sweepTotal, false, track);

    if (progress > 0.005) {
      final sweep = sweepTotal * progress;
      // Soft bloom under active arc
      final glow = Paint()
        ..color = color.withValues(alpha: 0.32)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 12
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      canvas.drawArc(Rect.fromCircle(center: c, radius: r - 3), startAngle, sweep, false, glow);

      // Active arc gradient
      final active = Paint()
        ..shader = SweepGradient(
          startAngle: startAngle,
          endAngle: startAngle + sweepTotal,
          colors: [color.withValues(alpha: 0.65), color, Colors.white],
          stops: const [0.0, 0.85, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: r))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.5
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r - 3), startAngle, sweep, false, active);

      // Leading tip dot
      final tipAngle = startAngle + sweep;
      final tip = c + Offset(math.cos(tipAngle), math.sin(tipAngle)) * (r - 3);
      canvas.drawCircle(tip, 3.8, Paint()..color = Colors.white);
    }

    // Inner faint dashed ring
    final inner = Paint()
      ..color = color.withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(c, r - 12, inner);
  }

  @override
  bool shouldRepaint(covariant _ArcGaugePainter old) => old.progress != progress || old.color != color;
}

/// Animated live ECG / heart-rate waveform strip (pulses faster at higher BPM, calm cyber-wave when standby).
class LiveEcgWaveform extends StatefulWidget {
  final double bpm;
  final Color color;
  final double height;
  const LiveEcgWaveform({super.key, required this.bpm, this.color = Hes.red, this.height = 38});

  @override
  State<LiveEcgWaveform> createState() => _LiveEcgWaveformState();
}

class _LiveEcgWaveformState extends State<LiveEcgWaveform> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) => CustomPaint(
          painter: _EcgPainter(phase: _ctrl.value, bpm: widget.bpm, color: widget.color),
        ),
      ),
    );
  }
}

class _EcgPainter extends CustomPainter {
  final double phase;
  final double bpm;
  final Color color;
  _EcgPainter({required this.phase, required this.bpm, required this.color});

  double _sample(double t) {
    // Classic P-QRS-T heartbeat spike pattern in [0, 1)
    final x = t % 1.0;
    if (bpm < 25) {
      // Gentle standby biometric wave
      return math.sin(x * math.pi * 2) * 0.14;
    }
    if (x > 0.10 && x < 0.18) return math.sin((x - 0.10) / 0.08 * math.pi) * 0.18;
    if (x >= 0.24 && x < 0.27) return -0.22;
    if (x >= 0.27 && x < 0.31) return 0.95;
    if (x >= 0.31 && x < 0.35) return -0.38;
    if (x >= 0.44 && x < 0.56) return math.sin((x - 0.44) / 0.12 * math.pi) * 0.28;
    return 0.0;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height * 0.55;
    final amp = size.height * 0.42;
    final cycles = bpm >= 25 ? (bpm / 45.0).clamp(1.6, 3.8) : 1.5;

    // Baseline
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      Paint()..color = color.withValues(alpha: 0.12)..strokeWidth = 1,
    );

    final path = Path();
    const steps = 96;
    for (var i = 0; i <= steps; i++) {
      final u = i / steps;
      final x = u * size.width;
      final y = mid - _sample(u * cycles - phase) * amp;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.32)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          colors: [color.withValues(alpha: 0.1), color, Colors.white],
          stops: const [0.0, 0.82, 1.0],
        ).createShader(Offset.zero & size)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(covariant _EcgPainter old) => old.phase != phase || old.bpm != bpm || old.color != color;
}

/// Holographic status pill with subtle glow dot.
class HoloPill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool pulsing;

  const HoloPill(
    this.text, {
    super.key,
    this.color = Hes.sys,
    this.icon,
    this.onTap,
    this.pulsing = false,
  });

  @override
  Widget build(BuildContext context) {
    final body = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0.06)]),
        border: Border.all(color: color.withValues(alpha: 0.65), width: 1),
        borderRadius: BorderRadius.circular(4),
        boxShadow: [BoxShadow(color: color.withValues(alpha: pulsing ? 0.32 : 0.14), blurRadius: pulsing ? 12 : 6)],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
        ] else ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color, boxShadow: [BoxShadow(color: color, blurRadius: 6)]),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            text.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AssimilisBrand.label(9.5, color: AssimilisBrand.text, w: FontWeight.w700),
          ),
        ),
      ]),
    );
    return onTap == null ? body : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(4), child: body);
  }
}

/// Floating glass-rail holographic bottom navigation dock replacing stock Material 3 NavigationBar.
class HoloNavDock extends StatelessWidget {
  final int index;
  final ValueChanged<int> onSelect;
  final bool bossActive;
  final bool wakeWordOn;
  final int waiting; // in Wahgwan, for the player's yes

  const HoloNavDock({
    super.key,
    required this.index,
    required this.onSelect,
    this.bossActive = false,
    this.wakeWordOn = false,
    this.waiting = 0,
  });

  static const _items = [
    (icon: Icons.radar, label: 'STATUS'),
    (icon: Icons.bolt, label: 'QUESTS'),
    (icon: Icons.blur_circular, label: 'CORE'),
    (icon: Icons.forum_outlined, label: 'WAHGWAN'),
    (icon: Icons.hub_outlined, label: 'SYSTEM'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xF0171026), Color(0xFF0A0712)],
        ),
        border: Border(top: BorderSide(color: Hes.sys.withValues(alpha: 0.32), width: 1)),
        boxShadow: [BoxShadow(color: Hes.sys.withValues(alpha: 0.12), blurRadius: 20, offset: const Offset(0, -4))],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(children: [
            for (var i = 0; i < _items.length; i++)
              Expanded(
                child: InkWell(
                  onTap: () => onSelect(i),
                  splashColor: Hes.sys.withValues(alpha: 0.15),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      height: 2.5,
                      width: index == i ? 34 : 0,
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: i == 2 && wakeWordOn ? Hes.green : (i == 1 && bossActive ? Hes.red : Hes.sys),
                        boxShadow: [
                          BoxShadow(
                            color: (i == 2 && wakeWordOn ? Hes.green : Hes.sys).withValues(alpha: 0.8),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                    ),
                    Stack(clipBehavior: Clip.none, children: [
                      Icon(
                        _items[i].icon,
                        size: i == 2 ? 23 : 20,
                        color: index == i ? Hes.sysSoft : AssimilisBrand.muted,
                      ),
                      if (i == 3 && waiting > 0)
                        Positioned(
                          right: -9,
                          top: -5,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                            decoration: BoxDecoration(color: Hes.gold, borderRadius: BorderRadius.circular(8)),
                            child: Text('$waiting', style: AssimilisBrand.body(9.5, color: Colors.black, w: FontWeight.w700)),
                          ),
                        ),
                      if (i == 1 && bossActive)
                        Positioned(
                          right: -4,
                          top: -2,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(shape: BoxShape.circle, color: Hes.red),
                          ),
                        ),
                      if (i == 2 && wakeWordOn)
                        Positioned(
                          right: -4,
                          top: -2,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(shape: BoxShape.circle, color: Hes.green),
                          ),
                        ),
                    ]),
                    const SizedBox(height: 3),
                    Text(
                      _items[i].label,
                      style: AssimilisBrand.label(
                        8.5,
                        color: index == i ? Hes.sysSoft : AssimilisBrand.muted,
                        w: index == i ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
