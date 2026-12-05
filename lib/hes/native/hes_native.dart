import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge to the HES Android side (`HesChannel.kt`): the warning-ladder guard inside the accessibility service,
/// exact alarms, the device calendar, closing apps and the home-screen (launcher) switch.
class HesNative {
  static const _ch = MethodChannel('com.assimilis.hes/system');

  static Future<T?> _call<T>(String m, [Map<String, dynamic>? a]) async {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return null;
    try {
      return await _ch.invokeMethod<T>(m, a);
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('[HES native] $m failed: $e');
      return null;
    }
  }

  /// Calls from Android: `homePressed` (HES is the home screen and Home was pressed), `alarmRinging`.
  static void listen(Future<void> Function(String method) onCall) {
    _ch.setMethodCallHandler((c) async => onCall(c.method));
  }

  // ── Guard ──
  /// Pushes the Focus Shield rules + whether today's dailies are cleared to the native guard.
  static Future<void> pushGuard(
          {required List<Map<String, dynamic>> rules,
          required bool dailiesCleared,
          required Map<String, int> passesUntil,
          required String persona,
          required bool penaltyZone,
          bool blockAdultSites = true,
          List<String> blockedSites = const []}) =>
      _call('pushGuard', {
        'config': jsonEncode({
          'web': {'adult': blockAdultSites, 'sites': blockedSites},
          'rules': rules,
          'dailiesCleared': dailiesCleared,
          'passesUntil': passesUntil,
          'persona': persona,
          'penaltyZone': penaltyZone,
        })
      });

  /// Warnings, closes and lockouts the guard did while HES was in the background.
  static Future<List<Map<String, dynamic>>> drainGuardReports() async {
    final raw = await _call<String>('drainGuardReports');
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Minutes used today per package (from UsageStats; needs Usage Access).
  static Future<Map<String, int>> usageToday() async {
    final m = await _call<Map>('usageToday');
    return m == null ? const {} : m.map((k, v) => MapEntry('$k', (v as num).toInt()));
  }

  /// Sleep estimate, night use, pickups, unlocks and app/category minutes for the last [days] dates (oldest first).
  /// Empty without Usage Access.
  static Future<List<Map<String, dynamic>>> phoneSignals({int days = 7}) async {
    final l = await _call<List>('phoneSignals', {'days': days});
    return l == null ? const [] : l.whereType<Map>().map((m) => _plain(m) as Map<String, dynamic>).toList();
  }

  static Object? _plain(Object? v) => v is Map
      ? {for (final e in v.entries) '${e.key}': _plain(e.value)}
      : v is List
          ? v.map(_plain).toList()
          : v;

  static Future<bool> accessibilityOn() async => await _call<bool>('accessibilityOn') ?? false;
  static Future<bool> usageAccessOn() async => await _call<bool>('usageAccessOn') ?? false;
  static Future<void> openAccessibilitySettings() => _call('openAccessibilitySettings');
  static Future<void> openUsageAccessSettings() => _call('openUsageAccessSettings');
  static Future<void> openWirelessSettings() => _call('openWirelessSettings');
  static Future<void> openBatterySettings() => _call('openBatterySettings');

  /// Sends the app to the background and kills it (needs the accessibility service).
  static Future<bool> closeApp(String packageName) async => await _call<bool>('closeApp', {'package': packageName}) ?? false;

  // ── Alarms ──
  static Future<bool> canExactAlarm() async => await _call<bool>('canExactAlarm') ?? true;
  static Future<void> openExactAlarmSettings() => _call('openExactAlarmSettings');
  static Future<void> scheduleAlarm({required String id, required DateTime at, required String label, List<int> weekdays = const []}) =>
      _call('scheduleAlarm', {'id': id, 'at': at.millisecondsSinceEpoch, 'label': label, 'days': weekdays.join(',')});
  static Future<void> cancelAlarm(String id) => _call('cancelAlarm', {'id': id});

  // ── Assimilis popups while HES is closed (HesPopupWatch.kt) ──
  /// Starts the 15-minute background check with [pairing] (`HesApi.watchJson`), or stops it with null.
  static Future<void> popupWatch(String? pairing) => _call('popupWatch', {'pairing': pairing});

  /// HES showed the popups itself: takes down the notifications the background check raised.
  static Future<void> clearPopupNotes() => _call('clearPopupNotes');
  static Future<void> stopRinging() => _call('stopRinging');

  /// If HES was opened by a ringing alarm: {id, at}. Cleared once read.
  static Future<Map<String, dynamic>?> takeLaunchAlarm() async {
    final m = await _call<Map>('takeLaunchAlarm');
    return m?.cast<String, dynamic>();
  }

  // ── Calendar ──
  static Future<List<Map<String, dynamic>>> calendarEvents({int days = 7}) async {
    final l = await _call<List>('calendarEvents', {'days': days});
    return (l ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  /// Returns null on success, else why it failed.
  static Future<String?> addCalendarEvent({required String title, required DateTime start, required int minutes, String? description}) =>
      _call<String>('addCalendarEvent', {
        'title': title,
        'start': start.millisecondsSinceEpoch,
        'end': start.add(Duration(minutes: minutes)).millisecondsSinceEpoch,
        if (description != null) 'description': description,
      });

  // ── Home screen (launcher) ──
  static Future<bool> homeModeEnabled() async => await _call<bool>('homeModeEnabled') ?? false;
  static Future<void> setHomeMode(bool on) => _call('setHomeMode', {'on': on});
  static Future<bool> isDefaultHome() async => await _call<bool>('isDefaultHome') ?? false;
  static Future<void> openHomePicker() => _call('openHomePicker');
  static Future<bool> launchedAsHome() async => await _call<bool>('launchedAsHome') ?? false;
}
