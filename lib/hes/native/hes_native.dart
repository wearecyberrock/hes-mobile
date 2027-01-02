import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge to the HES Android side (`HesChannel.kt`): the warning-ladder guard inside the accessibility service,
/// exact alarms, the device calendar, closing apps and the home-screen (launcher) switch.
class HesNative {
  static const _ch = MethodChannel('com.assimilis.hes/system');
  static final StreamController<Map<String, dynamic>> _peerCtrl = StreamController<Map<String, dynamic>>.broadcast();
  static final _shareCtrl = StreamController<Map<String, dynamic>>.broadcast();
  /// near {name, at, paired}, code, offer, progress, done, got {text, files}, error.
  static Stream<Map<String, dynamic>> get shareEvents => _shareCtrl.stream;
  static Stream<Map<String, dynamic>> get peerEvents => _peerCtrl.stream;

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

  /// Calls from Android: `homePressed`, `alarmRinging`, `overlayEvent` (with args), `coreOrbTap`, `coreOrbOcr`, `peerEvent`.
  static void listen(Future<void> Function(String method) onCall, {Future<void> Function(String method, Map<String, dynamic> args)? onEvent}) {
    _ch.setMethodCallHandler((c) async {
      if (c.method == 'peerEvent' && c.arguments is Map) {
        final raw = '${(c.arguments as Map)['json'] ?? ''}';
        if (raw.isNotEmpty) {
          try {
            final dec = jsonDecode(raw);
            if (dec is Map) _peerCtrl.add(dec.cast<String, dynamic>());
          } catch (_) {}
        }
        return null;
      }
      if (c.method == 'shareEvent' && c.arguments is Map) {
        _shareCtrl.add((_plain(c.arguments) as Map).cast<String, dynamic>());
        return null;
      }
      if (onEvent != null && c.arguments is Map) {
        await onEvent(c.method, (_plain(c.arguments) as Map).cast<String, dynamic>());
      }
      return onCall(c.method);
    });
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
          bool askWhy = true,
          List<String> blockedSites = const []}) =>
      _call('pushGuard', {
        'config': jsonEncode({
          'web': {'adult': blockAdultSites, 'sites': blockedSites},
          'rules': rules,
          'askWhy': askWhy,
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
  static Future<void> scheduleAlarm({required String id, required DateTime at, required String label, List<int> weekdays = const [], bool wake = true}) =>
      _call('scheduleAlarm', {'id': id, 'at': at.millisecondsSinceEpoch, 'label': label, 'days': weekdays.join(','), 'wake': wake});

  // ── Scheduled jobs (HesJobs.kt) ──
  /// Something Dart noticed that a popup or a job may wait for: event, slipping, wake.
  static Future<void> fireTrigger(String kind, [Map<String, String> info = const {}]) => _call('fireTrigger', {'kind': kind, 'info': info});
  static Future<void> syncJobs(List<Map<String, dynamic>> jobs) => _call('syncJobs', {'jobs': jsonEncode(jobs)});
  static Future<String?> drainJobs() => _call<String>('drainJobs');
  static Future<void> fireJob(String id) => _call('fireJob', {'id': id});
  static Future<bool> phoneLocked() async => await _call<bool>('phoneLocked') ?? false;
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

  // ── Places (HesPlaces.kt) ──
  static Future<void> placesConfig({required bool on, required List<Map<String, dynamic>> places}) => _call('placesConfig', {'on': on, 'places': jsonEncode(places)});
  static Future<List<Map>> placesDrain() async {
    try {
      final j = jsonDecode(await _call<String>('placesDrain') ?? '[]');
      return [for (final x in (j is List ? j : const [])) if (x is Map) x];
    } catch (_) {
      return const [];
    }
  }

  // ── The vault (HesVault.kt). Values only pass through here for the vault page. ──
  static Future<({bool lock, List<({String id, String name, String kind, List<String> fields})> items})> vaultState() async {
    final r = await _call<Map>('vaultState') ?? const {};
    Object? l;
    try {
      l = jsonDecode('${r['items'] ?? '[]'}');
    } catch (_) {}
    return (lock: r['lock'] == true, items: [for (final x in (l is List ? l : const [])) if (x is Map) (id: '${x['id']}', name: '${x['name']}', kind: '${x['kind']}', fields: [for (final f in (x['fields'] as List? ?? const [])) '$f'])]);
  }

  static Future<String?> vaultPut({String id = '', required String name, required String kind, required Map<String, String> fields}) async => _vaultSaid(await _call<String>('vaultPut', {'item': jsonEncode({'id': id, 'name': name, 'kind': kind, 'fields': fields})}));

  /// No answer is never taken for "done".
  static String? _vaultSaid(String? r) => r == 'ok' ? null : r ?? 'The vault did not answer.';
  static Future<({Map<String, String>? fields, String? why})> vaultShow(String id) async {
    final r = await _call<Map>('vaultShow', {'id': id}) ?? const {};
    return (fields: (r['fields'] as Map?)?.map((k, v) => MapEntry('$k', '$v')), why: r['fields'] == null ? '${r['why'] ?? 'The vault did not answer.'}' : null);
  }

  static Future<String?> vaultRemove(String id) async => _vaultSaid(await _call<String>('vaultRemove', {'id': id}));
  static Future<void> vaultReset() => _call('vaultReset');
  static Future<String?> vaultFill(String id, String field, int x, int y) async => _vaultSaid(await _call<String>('vaultFill', {'id': id, 'field': field, 'x': x, 'y': y}));
  static Future<void> secureScreen(bool on) => _call('secureScreen', {'on': on});

  static Future<void> placesWipe() => _call('placesWipe');
  static Future<Map<String, int>> wifiPrint() async => {for (final e in (await _call<Map>('wifiPrint') ?? const {}).entries) if (e.value is num) '${e.key}': (e.value as num).toInt()};

  /// Null when counting started, else why not.
  static Future<String?> walkStart() => _call<String>('walkStart');
  static Future<int> walkCount() async => await _call<int>('walkCount') ?? 0;
  static Future<Map<String, dynamic>> walkStop() async => (await _call<Map>('walkStop'))?.cast<String, dynamic>() ?? const {};

  /// Opens the Health Connect permission page. Null when it opened, else why not.
  static Future<String?> healthAsk() => _call<String>('healthAsk');

  /// {ok, why?, days: [{date, sleep, steps, heart, workoutMin}], workouts: [{id, name, min, at}]}.
  static Future<Map<String, dynamic>> healthRead({int days = 14}) async => (await _call<Map>('healthRead', {'days': days}))?.cast<String, dynamic>() ?? const {};

  /// The "HES is working" notification with a STOP button (null takes it away). STOP comes back as 'stopTask'.
  static Future<bool> screenLit() async => await _call<bool>('screenLit') ?? true;

  /// The notice that HES is at work (null ends it). [hands]: it is working the screen, so a STOP button floats over every app.
  static Future<void> liveTask(String? title, {String text = '', bool hands = false}) => _call('liveTask', {'title': title, 'text': text, 'hands': hands});

  /// Every event between two times, with its id and whether it repeats.
  static Future<List<Map<String, dynamic>>> calendarRange(DateTime from, DateTime to) async {
    final l = await _call<List>('calendarRange', {'from': from.millisecondsSinceEpoch, 'to': to.millisecondsSinceEpoch});
    return (l ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  /// Moves, renames or deletes one calendar event. Null when done, else why not.
  static Future<String?> changeEvent(String id, {DateTime? start, DateTime? end, String? title, bool delete = false}) async {
    final n = int.tryParse(id);
    if (n == null) return 'That event cannot be changed here.';
    return _call<String>('changeEvent', {'id': n, if (start != null) 'start': start.millisecondsSinceEpoch, if (end != null) 'end': end.millisecondsSinceEpoch, if (title != null) 'title': title, 'delete': delete});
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

  // ── Clipboard image paste & Share-to-HES ──
  /// Reads an image from the Android clipboard and saves it to cache; returns the file path or null.
  static Future<String?> clipboardImage() => _call<String>('clipboardImage');

  /// If HES received a shared image/PDF/text via Android Share sheet: {path, text, mime}. Cleared once read.
  static Future<Map<String, dynamic>?> takeSharedInput() async {
    final m = await _call<Map>('takeSharedInput');
    return m?.cast<String, dynamic>();
  }

  // ── On-device offline OCR (ML Kit) ──
  /// Runs offline ML Kit OCR on an image file path. Returns {ok, text, blocks, width, height, error?}.
  static Future<Map<String, dynamic>> ocrImage(String path) async {
    final m = await _call<Map>('ocrImage', {'path': path});
    return m == null ? const {'ok': false, 'text': '', 'error': 'OCR is available on Android only'} : (_plain(m) as Map<String, dynamic>);
  }

  /// Captures the current screen via AccessibilityService and runs offline ML Kit OCR.
  static Future<Map<String, dynamic>> ocrScreen() async {
    final m = await _call<Map>('ocrScreen');
    return m == null ? const {'ok': false, 'text': '', 'error': 'Screen OCR is available on Android 11+ only'} : (_plain(m) as Map<String, dynamic>);
  }

  // ── Phone settings (silent, vibrate, normal, DND, media volume) ──
  /// Returns null on success, else a plain-English reason.
  static Future<String?> setPhoneSetting(String setting, String value) async {
    if (!_android) return 'Phone settings work on Android only.';
    return _call<String>('setPhoneSetting', {'setting': setting, 'value': value});
  }

  /// Media volume 0 to 100, headphones on, music playing. At once, no sensors. Null off Android.
  static Future<({int volume, bool headphones, bool music})?> speakerLevel() async {
    final m = _android ? await _call<Map>('speakerLevel') : null;
    return m == null ? null : (volume: (m['volume'] as num).toInt(), headphones: m['headphones'] == true, music: m['music'] == true);
  }

  // ── Floating WebView Overlays & Popup-Games (HesWebOverlay.kt) ──
  static Future<bool> overlayPermissionOn() async => await _call<bool>('overlayPermissionOn') ?? false;
  static Future<void> openOverlaySettings() => _call('openOverlaySettings');
  static Future<String?> showWebOverlay({
    required String id,
    required String title,
    required String html,
    bool fullscreen = false,
    bool dismissible = true,
    double heightRatio = 0.55,
    int durationSeconds = 0,
    String mode = 'card',
  }) async {
    if (!_android) return 'Floating overlays work on Android only.';
    return _call<String>('showWebOverlay', {
      'id': id,
      'title': title,
      'html': html,
      'fullscreen': fullscreen,
      'dismissible': dismissible,
      'heightRatio': heightRatio,
      'durationSeconds': durationSeconds,
      'mode': mode,
    });
  }

  static Future<void> syncOverlays(List<Map<String, dynamic>> rules) =>
      _call('syncOverlays', {'rules': jsonEncode(rules)});

  static Future<void> dismissWebOverlay() => _call('dismissWebOverlay');

  // ── Follow-Me Action Recorder (HesActionRecorder.kt) ──
  static Future<bool> startActionRecorder() async => await _call<bool>('startActionRecorder') ?? false;
  static Future<List<Map<String, dynamic>>> peekActionRecorder() async {
    final l = await _call<List>('peekActionRecorder');
    return l == null ? const [] : l.whereType<Map>().map((m) => _plain(m) as Map<String, dynamic>).toList();
  }

  static Future<List<Map<String, dynamic>>> stopActionRecorder() async {
    final l = await _call<List>('stopActionRecorder');
    return l == null ? const [] : l.whereType<Map>().map((m) => _plain(m) as Map<String, dynamic>).toList();
  }

  // ── Floating Core Orb (HesCoreOrb.kt) ──
  static Future<bool> coreOrbOn() async => await _call<bool>('coreOrbOn') ?? false;
  static Future<String?> setCoreOrb(bool on) async {
    if (!_android) return 'Floating Core Orb works on Android only.';
    return _call<String>('setCoreOrb', {'on': on});
  }

  // ── Live Real-Time Sensor & Wearable Telemetry (HesLiveTelemetry.kt) ──
  static Future<bool> startLiveTelemetry() async => await _call<bool>('startLiveTelemetry') ?? false;
  static Future<void> stopLiveTelemetry() => _call('stopLiveTelemetry');
  static Future<Map<String, dynamic>?> readLiveTelemetry() async {
    final m = await _call<Map>('readLiveTelemetry');
    return m == null ? null : (_plain(m) as Map<String, dynamic>);
  }

  // ── Offline "Hey HES" Wake-Word Engine (HesWakeWord.kt) ──
  static Future<bool> wakeWordOn() async => await _call<bool>('wakeWordOn') ?? false;
  /// [always]: also with the screen off and no charger.
  static Future<String?> setWakeWord(bool on, {List<String>? phrases, bool always = false}) async {
    if (!_android) return 'Wake-word listening works on Android only.';
    return _call<String>('setWakeWord', {'on': on, 'always': always, if (phrases != null) 'phrases': phrases});
  }

  static Future<void> pauseWakeWord(bool paused) => _call('pauseWakeWord', {'paused': paused});

  // ── Galaxy Watch / Wear OS Companion & Wrist Haptics (HesWatchBridge.kt) ──
  static Future<bool> watchHaptic({required String pattern, String title = '[ HES WRIST NUDGE ]', String body = ''}) async =>
      await _call<bool>('watchHaptic', {'pattern': pattern, 'title': title, 'body': body}) ?? false;

  static Future<String?> watchSyncTile({
    required int level,
    required String rank,
    required int dailiesDone,
    required int dailiesTotal,
    required int steps,
    required int stepGoal,
    required int bpm,
    String raidTitle = '',
    int raidPct = 0,
    bool showCard = true,
  }) =>
      _call<String>('watchSyncTile', {
        'level': level,
        'rank': rank,
        'dailiesDone': dailiesDone,
        'dailiesTotal': dailiesTotal,
        'steps': steps,
        'stepGoal': stepGoal,
        'bpm': bpm,
        'raidTitle': raidTitle,
        'raidPct': raidPct,
        'showCard': showCard,
      });

  // ── Scoped Focus Shield bypass for active HES user-initiated automation ──
  static Future<void> grantAgentBypass(String packageName, {int durationMs = 120000}) =>
      _call('grantAgentBypass', {'package': packageName, 'durationMs': durationMs});
  static Future<void> revokeAgentBypass([String? packageName]) =>
      _call('revokeAgentBypass', {if (packageName != null) 'package': packageName});

  // ── Wi-Fi MulticastLock for A2A mDNS/NSD discovery ──
  static Future<bool> acquireMulticastLock() async => await _call<bool>('acquireMulticastLock') ?? false;
  static Future<void> releaseMulticastLock() => _call('releaseMulticastLock');

  // ── Self-Debug redacted logcat reader ──
  static Future<String> readLogcat({int lines = 200}) async => await _call<String>('readLogcat', {'lines': lines}) ?? '';

  // ── Floating Orb inline reply display (HesCoreOrb.kt) ──
  /// The floating core has said its answer: it may listen for the next thing, if it is in a talk.
  static Future<void> orbListen() => _call('orbListen');

  static Future<void> orbShowReply(String text, {String status = 'READY'}) =>
      _call('orbShowReply', {'text': text, 'status': status});

  // ── Offline Wi-Fi LAN & Bluetooth P2P Multiplayer Bridge (HesPeerBridge.kt) ──
  static Future<Map<String, dynamic>> peerHost(String game, {String code = ''}) async {
    final raw = await _call<String>('peerHost', {'game': game, 'code': code});
    if (raw == null || raw.isEmpty) return {'ok': false, 'error': 'Multiplayer requires Android.'};
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return {'ok': false, 'error': 'Invalid host response'};
    }
  }

  static Future<Map<String, dynamic>> peerScan() async {
    final raw = await _call<String>('peerScan');
    if (raw == null || raw.isEmpty) return {'ok': false, 'rooms': const []};
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return {'ok': false, 'rooms': const []};
    }
  }

  static Future<Map<String, dynamic>> peerJoin(String target, {int port = 0}) async {
    final raw = await _call<String>('peerJoin', {'target': target, 'port': port});
    if (raw == null || raw.isEmpty) return {'ok': false, 'error': 'Multiplayer requires Android.'};
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return {'ok': false, 'error': 'Invalid join response'};
    }
  }

  static Future<bool> peerSend(Map<String, dynamic> payload) async =>
      await _call<bool>('peerSend', {'json': jsonEncode(payload)}) ?? false;

  static Future<void> peerLeave() => _call('peerLeave');

  // ── Sharing with another HES close by (HesShare.kt) ──
  static Future<Map<String, dynamic>> shareReceive(String name) async {
    final raw = await _call<String>('shareReceive', {'name': name});
    return raw == null ? {'ok': false, 'error': 'Sharing needs the Android app.'} : (jsonDecode(raw) as Map).cast<String, dynamic>();
  }

  static Future<bool> shareVisible() async => await _call<bool>('shareVisible') ?? false;
  static Future<void> shareScan() => _call('shareScan');
  static Future<void> shareSend(String at, String manifest, List<String> paths) => _call('shareSend', {'at': at, 'manifest': manifest, 'paths': paths});
  static Future<void> shareReply(bool yes) => _call('shareReply', {'yes': yes});
  static Future<void> shareStop() => _call('shareStop');
  static Future<String?> apkPath() => _call<String>('apkPath');
  // ── Unwanted calls (HesCallGuard.kt) ──
  static Future<bool> callGuardReady({bool ask = false}) async => await _call<bool>('callGuardReady', {'ask': ask}) ?? false;
  static Future<void> callRules(Map<String, dynamic> r) => _call('callRules', {'rules': jsonEncode(r)});
  static Future<List<Map<String, dynamic>>> callLogBlocked() async => [for (final x in jsonDecode(await _call<String>('callLogBlocked') ?? '[]') as List) (x as Map).cast<String, dynamic>()];
  static Future<bool> earsOn() async => await _call<bool>('earsOn') ?? false;
  static Future<bool> castSettings() async => await _call<bool>('castSettings') ?? false;
}
