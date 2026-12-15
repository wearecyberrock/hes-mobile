import 'models.dart';
import 'overlay_engine.dart';

/// One proactive micro-intervention surfaced by HES's offline Live Context Radar.
class RadarAlert {
  final String id;
  final String title;
  final String message;
  final String severity; // info | warn | urgent
  final HesOverlayRule? overlay;
  const RadarAlert({required this.id, required this.title, required this.message, this.severity = 'info', this.overlay});
}

/// Offline Live Context Radar: lightweight deterministic rules engine checking cheap signals
/// (time of day, open dailies, screen-time, steps, and custom programmable overlays/alarms)
/// to fire timely micro-interventions without burning AI tokens.
class ContextRadar {
  /// Evaluates built-in high-value nudges plus all custom [OverlayEngine] rules due right now.
  static List<RadarAlert> evaluate(
    HesState state, {
    DateTime? now,
    int stepsToday = 0,
    int screenMinutesToday = 0,
    String foregroundPackage = '',
  }) {
    final t = now ?? DateTime.now();
    final alerts = <RadarAlert>[];
    final openDailies = state.quests.where((q) => q.kind == QuestKind.daily && !q.completed).length;

    // 1. Late-night scroll protection (after 23:00 with open dailies)
    if (t.hour >= 23 && openDailies > 0) {
      alerts.add(RadarAlert(
        id: 'radar_late_dailies',
        title: 'LATE-NIGHT MOMENTUM RISK',
        message: '$openDailies daily quest${openDailies == 1 ? '' : 's'} still open past 11 PM. Clear one now or protect sleep.',
        severity: 'warn',
      ));
    }

    // 2. Evening low-movement nudge (after 18:00 with < 2,500 steps when step sensor reported > 0)
    if (t.hour >= 18 && stepsToday > 0 && stepsToday < 2500) {
      alerts.add(RadarAlert(
        id: 'radar_low_steps',
        title: 'VIT CHECK · LOW MOVEMENT',
        message: 'Only $stepsToday steps recorded today. A quick 15-minute walk protects Vitality and sleep quality.',
        severity: 'info',
      ));
    }

    // 3. Heavy screen-time warning (> 180 min today)
    if (screenMinutesToday >= 180 && openDailies > 0) {
      alerts.add(RadarAlert(
        id: 'radar_screen_time',
        title: 'DSC WARNING · SCREEN TIME',
        message: '${screenMinutesToday}m on screen today while $openDailies dailies remain open. Consider engaging Focus Shield.',
        severity: 'urgent',
      ));
    }

    // 4. Custom user/AI programmable Overlay & Smart Alarm rules
    final metrics = overlayMetricsFromState(state, stepsToday: stepsToday, screenMinutesToday: screenMinutesToday);
    final due = OverlayEngine(state.ext).dueNow(t, metrics: metrics, foregroundPackage: foregroundPackage);
    for (final rule in due) {
      alerts.add(RadarAlert(
        id: 'overlay_${rule.id}',
        title: rule.name.toUpperCase(),
        message: rule.description.isEmpty ? 'Scheduled HES rule "${rule.name}" triggered.' : rule.description,
        severity: rule.mode == 'game_lock' ? 'urgent' : 'warn',
        overlay: rule,
      ));
    }
    return alerts;
  }
}
