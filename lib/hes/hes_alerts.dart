import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import '../hub/brand.dart';
import '../links/hermes_link.dart';

/// Manhwa-style [ SYSTEM ] alerts and native Android full-screen/high-priority
/// notifications for HES quests, alarms, and penalties.
class HesAlerts {
  HesAlerts._();
  static final HesAlerts instance = HesAlerts._();

  final _n = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  final _seenIds = <String>{};

  static const _systemChannel = AndroidNotificationDetails(
    'hes_system_alerts',
    'HES System Alerts',
    channelDescription: 'Urgent HES quests, alarms, and penalty warnings',
    importance: Importance.max,
    priority: Priority.max,
    category: AndroidNotificationCategory.alarm,
    fullScreenIntent: true,
    enableVibration: true,
    playSound: true,
  );

  Future<void> init() async {
    if (_ready) return;
    await _n.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    );
    _ready = true;
  }

  /// Fire an immediate Manhwa-style Android notification (with fullScreenIntent for alarms).
  Future<void> notify({
    required String title,
    required String body,
    bool alarm = false,
    int id = 9001,
  }) async {
    await init();
    await _n.show(
      id,
      '[ SYSTEM ] $title',
      body,
      NotificationDetails(
        android: alarm
            ? _systemChannel
            : const AndroidNotificationDetails(
                'hes_system_pings',
                'HES Pings',
                channelDescription: 'HES daily quest reminders and updates',
                importance: Importance.high,
                priority: Priority.high,
              ),
      ),
    );
  }

  /// Poll `/v1/hes/pings` from the connected Hermes VPS/Desktop and trigger
  /// native alerts + optional in-app Manhwa System popup for unacknowledged items.
  Future<List<Map<String, dynamic>>> syncPings({BuildContext? context}) async {
    final hermes = HermesLink.instance;
    if (!await hermes.configured) return const [];
    try {
      final base = await hermes.url;
      final r = await http
          .get(Uri.parse('$base/v1/hes/pings'), headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      if (r.statusCode >= 400) return const [];
      final d = jsonDecode(r.body);
      final list = List<Map<String, dynamic>>.from(
        (d is Map ? d['pings'] : d) ?? const [],
      );
      for (final p in list) {
        final pid = '${p['id'] ?? p['at'] ?? p['text']}';
        if (!_seenIds.add(pid)) continue;
        final isAlarm = p['alarm'] == true || p['kind'] == 'penalty';
        final text = '${p['text'] ?? 'You have an active HES directive.'}';
        await notify(
          title: isAlarm ? 'URGENT DIRECTIVE' : 'QUEST NOTICE',
          body: text,
          alarm: isAlarm,
          id: pid.hashCode.abs() % 100000 + 10000,
        );
        if (context != null && context.mounted) {
          await HesSystemPopup.show(
            context,
            tag: isAlarm ? 'PENALTY WARNING' : 'SYSTEM NOTICE',
            title: isAlarm ? 'URGENT DIRECTIVE' : 'QUEST UPDATE',
            body: text,
            alarm: isAlarm,
            pingId: p['id']?.toString(),
          );
        }
      }
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// Acknowledge an alarm/ping back to the VPS so it stops escalating to email.
  Future<void> ack(String pingId) async {
    final hermes = HermesLink.instance;
    if (!await hermes.configured) return;
    try {
      final base = await hermes.url;
      await http
          .post(
            Uri.parse('$base/v1/hes/ack'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'id': pingId}),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }
}

/// Solo-Leveling / Manhwa-inspired `[ SYSTEM ]` popup window.
class HesSystemPopup extends StatelessWidget {
  final String tag;
  final String title;
  final String body;
  final bool alarm;
  final String? pingId;

  const HesSystemPopup({
    super.key,
    required this.tag,
    required this.title,
    required this.body,
    this.alarm = false,
    this.pingId,
  });

  static Future<void> show(
    BuildContext context, {
    required String tag,
    required String title,
    required String body,
    bool alarm = false,
    String? pingId,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: !alarm,
      builder: (_) => HesSystemPopup(
        tag: tag,
        title: title,
        body: body,
        alarm: alarm,
        pingId: pingId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = alarm ? AssimilisBrand.red : AssimilisBrand.violetSoft;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xF00B0E18),
          border: Border.all(color: accent, width: 1.5),
          boxShadow: [
            BoxShadow(color: accent.withValues(alpha: 0.45), blurRadius: 28, spreadRadius: 2),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(alarm ? Icons.warning_amber_rounded : Icons.bolt_rounded, color: accent, size: 18),
                const SizedBox(width: 8),
                Text('[ $tag ]', style: AssimilisBrand.label(11, color: accent)),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              title.toUpperCase(),
              style: AssimilisBrand.display(18, color: AssimilisBrand.text, w: FontWeight.w800)
                  .copyWith(letterSpacing: 1.5),
            ),
            const SizedBox(height: 10),
            Container(height: 1, color: accent.withValues(alpha: 0.35)),
            const SizedBox(height: 12),
            Text(body, style: AssimilisBrand.body(14, color: AssimilisBrand.text)),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: accent.withValues(alpha: 0.22),
                foregroundColor: AssimilisBrand.text,
                side: BorderSide(color: accent),
                shape: const RoundedRectangleBorder(),
              ),
              onPressed: () async {
                if (pingId != null) await HesAlerts.instance.ack(pingId!);
                if (context.mounted) Navigator.of(context).pop();
              },
              child: Text(alarm ? 'ACCEPT / ACKNOWLEDGE' : 'ACKNOWLEDGE',
                  style: AssimilisBrand.label(12, color: AssimilisBrand.text)),
            ),
          ],
        ),
      ),
    );
  }
}
