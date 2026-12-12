import 'dart:convert';

import '../native/hes_native.dart';

/// What the phone senses, for the Core, the Game Master and addons: one native sample (about a second), cached for a
/// minute, and a short brief in words. Steps per day are also kept in `state.ext['steps']` so addons and the Game
/// Master see a history, not just today.
class HesSenses {
  HesSenses._();
  static final instance = HesSenses._();

  Map<String, dynamic>? _last;
  DateTime _at = DateTime(2000);

  /// The latest reading, at most [maxAge] old. Null off Android.
  Future<Map<String, dynamic>?> read({Duration maxAge = const Duration(minutes: 1)}) async {
    if (_last != null && DateTime.now().difference(_at) < maxAge) return _last;
    final s = await HesNative.sensors();
    if (s != null) {
      _last = s;
      _at = DateTime.now();
    }
    return s ?? _last;
  }

  Map<String, dynamic>? get cached => _last;

  /// Records today's steps into [ext] (`steps: {date: n}`, the last 60 days).
  static void keepSteps(Map<String, dynamic> ext, Map<String, dynamic> s, DateTime now) {
    final n = s['stepsToday'];
    if (n is! num) return;
    final m = (ext['steps'] is Map ? Map<String, dynamic>.from(ext['steps'] as Map) : <String, dynamic>{});
    m[day(now)] = n.toInt();
    final keys = m.keys.toList()..sort();
    while (keys.length > 60) {
      m.remove(keys.removeAt(0));
    }
    ext['steps'] = m;
  }

  static String day(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  /// `{date: {"steps": n}}` for the addon autofill.
  static Map<String, Map<String, num>> stepsByDate(Map<String, dynamic> ext) => {
        if (ext['steps'] is Map)
          for (final e in (ext['steps'] as Map).entries)
            if (e.value is num) '${e.key}': {'steps': e.value as num},
      };

  /// One or two lines in words: "Phone: walking, held upright, facing NE · 6 240 steps today · 71% battery, wifi…".
  static String brief(Map<String, dynamic>? s) {
    if (s == null || s.isEmpty) return '';
    final parts = <String>[];
    final body = [
      if (s['motion'] != null) '${s['motion']}',
      if (s['held'] != null) 'held ${s['held']}',
      if (s['compass'] != null) 'facing ${s['compass']}',
      if (s['near'] == true) 'something close to the screen (pocket or ear)',
    ];
    if (body.isNotEmpty) parts.add(body.join(', '));
    if (s['stepsToday'] != null) parts.add('${s['stepsToday']} steps today');
    if (s['heartRate'] != null) parts.add('heart ${s['heartRate']} bpm');
    if (s['light'] != null) parts.add('${s['light']} light');
    final dev = [
      if (s['battery'] != null) '${s['battery']}% battery${s['charging'] == true ? ' (charging)' : ''}',
      if (s['network'] != null) '${s['network']}',
      if (s['signalBars'] != null) 'signal ${s['signalBars']}/4',
      if (s['headphones'] == true) 'headphones in',
      if (s['musicPlaying'] == true) 'music playing',
      if (s['ringer'] != null && s['ringer'] != 'normal') 'ringer ${s['ringer']}',
      if (s['doNotDisturb'] == true) 'Do Not Disturb on',
    ];
    if (dev.isNotEmpty) parts.add(dev.join(', '));
    final loc = s['location'];
    if (loc is Map && loc['lat'] != null) {
      parts.add('at ${loc['lat']},${loc['lng']} (±${loc['accuracyM']} m, ${loc['ageMin']} min ago${loc['speedKmh'] != null ? ', ${loc['speedKmh']} km/h' : ''})');
    }
    return parts.join(' · ');
  }

  /// Everything, for a "read what: sensors" (the brain sees the raw numbers too).
  static String readout(Map<String, dynamic>? s) {
    if (s == null) return 'SENSORS: not available (HES reads them on Android).';
    final raw = Map<String, dynamic>.of(s)..remove('at');
    return 'SENSORS NOW: ${brief(s)}\nRAW: ${jsonEncode(raw)}';
  }
}
