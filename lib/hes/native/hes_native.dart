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

  // ── Popups (HesAlerts.kt) ──
  /// Adds or replaces a popup ([spec] from `AlertSpec.clean`). Returns its next time in ms (0 = waits for a watched
  /// app), or throws with Android's reason.
  static Future<int> alertSet(Map<String, dynamic> spec) async {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) throw Exception('popups need the Android app');
    try {
      return ((await _ch.invokeMethod<num>('alertSet', {'spec': jsonEncode(spec)})) ?? 0).toInt();
    } on MissingPluginException {
      throw Exception('popups need the Android app');
    } on PlatformException catch (e) {
      throw Exception(e.message ?? e.code);
    }
  }

  static Future<void> alertCancel(String id) => _call('alertCancel', {'id': id});
  static Future<String?> alertList() => _call<String>('alertList');
  static Future<bool> alertBump(String id, String why) async => await _call<bool>('alertBump', {'id': id, 'why': why}) ?? false;
  static Future<void> alertShowNow(String id, {String why = ''}) => _call('alertShowNow', {'id': id, 'why': why});
  static Future<void> alertReset(String id) => _call('alertReset', {'id': id});
  static Future<void> alertRespond(String id, {required String button, required String as, int min = 10}) =>
      _call('alertRespond', {'id': id, 'button': button, 'as': as, 'min': min});
  static Future<String?> alertDrain() => _call<String>('alertDrain');
  static Future<String?> alertShowing() => _call<String>('alertShowing');
  static Future<bool> alertOverlayOn() async => await _call<bool>('alertOverlayOn') ?? false;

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

  // ── Undo window ──
  static Future<void> undoShow(int id, String title, String text, int seconds) =>
      _call('undoShow', {'id': id, 'title': title, 'text': text, 'seconds': seconds});
  static Future<bool> undoTaken(int id) async => await _call<bool>('undoTaken', {'id': id}) ?? false;
  static Future<void> undoDismiss(int id) => _call('undoDismiss', {'id': id});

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

  static bool get _android => defaultTargetPlatform == TargetPlatform.android && !kIsWeb;

  static Map<String, dynamic>? _obj(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map ? j.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _list(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    } catch (_) {
      return const [];
    }
  }

  // ── Texting ──
  /// Sends an SMS straight away. Null when it went, else why not ("SMS permission is off"...).
  /// Raw PCM (s16le mono) → Ogg/Opus voice note. Null when it worked, else what went wrong.
  static Future<String?> encodeVoiceNote(String pcmPath, String outPath, {int rate = 24000}) async {
    if (!_android) return 'Voice notes are made on Android only.';
    try {
      return await _ch.invokeMethod<String>('encodeVoiceNote', {'pcm': pcmPath, 'out': outPath, 'rate': rate});
    } catch (e) {
      return '$e';
    }
  }

  /// Hands a file to [package] (or the share sheet). [jid] opens that WhatsApp chat directly. Null when it opened.
  static Future<String?> shareFile(String path, String mime, {String? package, String? jid, String? text}) async {
    if (!_android) return 'Sharing files works on Android only.';
    try {
      return await _ch.invokeMethod<String>('shareFile', {'path': path, 'mime': mime, 'package': package, 'jid': jid, 'text': text});
    } catch (e) {
      return '$e';
    }
  }

  static Future<String?> sendSms(String to, String text) async {
    if (!_android) return 'Texting works on Android only.';
    final r = await _call<String>('sendSms', {'to': to, 'text': text});
    return r == 'sent' ? null : (r ?? 'SMS is not available on this phone.');
  }

  // ── Senses (HesSensors.kt) ──
  /// One reading of everything the phone senses (about a second). Null off Android.
  static Future<Map<String, dynamic>?> sensors({int ms = 1200}) async => _obj(await _call<String>('sensorSnapshot', {'ms': ms}));

  /// Every hardware sensor on the phone.
  static Future<List<Map<String, dynamic>>> sensorList() async => _list(await _call<String>('sensorList'));

  /// The Website Shield's verdict for [url] ({reason: adult|site, match}), or null when it may load. Off Android: null.
  static Future<Map<String, dynamic>?> webCheck(String url, {required bool adult, List<String> sites = const []}) async {
    final m = await _call<Map>('webCheck', {'url': url, 'adult': adult, 'sites': sites});
    return m?.cast<String, dynamic>();
  }

  /// A fresh location fix (up to 20 s), or the last known one. Null without the Location permission.
  static Future<Map<String, dynamic>?> currentLocation() async => _obj(await _call<String>('currentLocation'));

  // ── Notifications (HesNotificationListener.kt) ──
  static Future<bool> notificationAccessOn() async => await _call<bool>('notificationAccessOn') ?? false;
  static Future<void> openNotificationAccess() => _call('openNotificationAccess');

  /// The newest [limit] notifications, oldest first: {key, pkg, app, at, title, text, sender, group, canReply}.
  static Future<List<Map<String, dynamic>>> notifications({int limit = 100}) async => _list(await _call<String>('recentNotifications', {'limit': limit}));

  /// Messages waiting for an AI auto-reply (rules with mode "ai").
  static Future<List<Map<String, dynamic>>> drainReplyQueue() async => _list(await _call<String>('drainReplyQueue'));

  /// Answers a notification through its own Reply button. Null when sent, else why not.
  static Future<String?> replyNotification(String key, String text) async {
    if (!_android) return 'Replies work on Android only.';
    final r = await _call<String>('replyNotification', {'key': key, 'text': text});
    return r == 'sent' ? null : (r ?? 'Reply is not available.');
  }

  static Future<void> pushAutoReply(Map<String, dynamic> config) => _call('pushAutoReply', {'config': jsonEncode(config)});

  // ── Security (HesSecurity.kt) ──
  static Future<void> pushSecurity(Map<String, dynamic> config) => _call('pushSecurity', {'config': jsonEncode(config)});
  static Future<List<Map<String, dynamic>>> drainSecurityReports() async => _list(await _call<String>('drainSecurityReports'));
  static Future<bool> adminOn() async => await _call<bool>('adminOn') ?? false;
  static Future<void> requestAdmin() => _call('requestAdmin');
  static Future<bool> lockNow() async => await _call<bool>('lockNow') ?? false;
  static Future<void> theftAlarm(bool on, {int seconds = 90}) => _call('theftAlarm', {'on': on, 'seconds': seconds});
}
