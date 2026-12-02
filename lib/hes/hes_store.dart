import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../links/hermes_link.dart';
import 'hes_engine.dart';

/// HES store: Assimilis V2 is the source of truth when online, with deterministic
/// local replay and a persistent offline queue (`hes_queue.json`) when offline.
class HesStore {
  HesStore._({HermesLink? link, Directory? storageDir, HesData? initialData})
      : _link = link ?? HermesLink.instance,
        _overrideDir = storageDir,
        data = initialData;

  static final HesStore instance = HesStore._();

  @visibleForTesting
  factory HesStore.forTest({
    required HermesLink link,
    required Directory storageDir,
    required HesData data,
  }) =>
      HesStore._(link: link, storageDir: storageDir, initialData: data);

  final HermesLink _link;
  final Directory? _overrideDir;

  // ── Sync state ──────────────────────────────────────────────────────────
  final _queue = <Map<String, dynamic>>[];
  File? _queueFile;
  bool _syncing = false;

  bool needsServerOnboarding = false;
  bool usingServerState = false;
  String? serverTitle;
  List<Map<String, dynamic>>? _serverEvents;
  List<Map<String, dynamic>>? _serverMissions;
  List<Map<String, dynamic>>? _serverModules;
  List<Map<String, dynamic>>? _serverAbilities;
  Map<String, dynamic>? _serverSettings;

  final ValueNotifier<int> pendingQueueCount = ValueNotifier(0);

  int get queuedCount => _queue.length;

  Future<Directory> _dir() async {
    if (_overrideDir != null) {
      await _overrideDir.create(recursive: true);
      return _overrideDir;
    }
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/hes');
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _saveQueue() async {
    pendingQueueCount.value = _queue.length;
    if (_queueFile == null) return;
    await _queueFile!.writeAsString(jsonEncode(_queue));
  }

  Future<void> _loadQueue() async {
    if (_queueFile != null) return;
    final dir = await _dir();
    _queueFile = File('${dir.path}/hes_queue.json');
    if (await _queueFile!.exists()) {
      try {
        final raw = await _queueFile!.readAsString();
        _queue
          ..clear()
          ..addAll(List<Map<String, dynamic>>.from(jsonDecode(raw)));
      } catch (_) {
        _queue.clear();
      }
    }
    pendingQueueCount.value = _queue.length;
  }

  /// Checks whether an event with the same `(module, quantity, at)` already exists on
  /// the server so a retried `log_event` whose earlier HTTP response was lost does not double-log.
  Future<bool> _alreadyOnServer(Map<String, dynamic> ev) async {
    final atNum = (ev['at'] as num?)?.toDouble();
    final mod = ev['module']?.toString();
    final qty = (ev['quantity'] as num?)?.toDouble();
    if (atNum == null || mod == null || qty == null) return false;
    final after = (atNum - 5).floor().clamp(0, 1 << 62);
    try {
      final r = await _link.getAuthenticated('hes/events?after=$after', timeout: const Duration(seconds: 8));
      if (r.statusCode >= 400) return false;
      final body = jsonDecode(r.body);
      final list = (body is Map ? body['events'] : null) as List? ?? const [];
      for (final raw in list) {
        if (raw is! Map) continue;
        final sMod = raw['module']?.toString();
        final sQty = (raw['quantity'] as num?)?.toDouble();
        final sAt = (raw['at'] as num?)?.toDouble();
        if (sMod == mod && sQty != null && (sQty - qty).abs() < 0.001 && sAt != null && (sAt - atNum).abs() <= 2.0) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// Flush any queued offline activity logs to Assimilis V2 (`POST hes/ops`).
  /// Keeps events queued on network/auth/HTTP errors and deduplicates retried entries.
  Future<int> flushQueue() async {
    await _loadQueue();
    if (_syncing || _queue.isEmpty) return 0;
    if (!await _link.configured) return 0;
    _syncing = true;
    var flushed = 0;
    try {
      final toRemove = <Map<String, dynamic>>[];
      for (final ev in List.of(_queue)) {
        if (ev['kind'] != 'log' || ev['module'] == null) {
          toRemove.add(ev);
          continue;
        }
        try {
          if (ev['attempted'] == true && await _alreadyOnServer(ev)) {
            toRemove.add(ev);
            flushed++;
            continue;
          }
          ev['attempted'] = true;
          await _saveQueue();
          final op = {
            'op': 'log_event',
            'module': ev['module'],
            'quantity': ev['quantity'],
            'at': ev['at'],
          };
          final response = await _link.postAuthenticated(
            'hes/ops',
            {'ops': [op]},
            timeout: const Duration(seconds: 12),
          );
          if (response.statusCode < 400) {
            toRemove.add(ev);
            flushed++;
          } else {
            break;
          }
        } catch (_) {
          break;
        }
      }
      _queue.removeWhere(toRemove.contains);
      await _saveQueue();
    } finally {
      _syncing = false;
    }
    return flushed;
  }

  /// Pull profile from Assimilis V2 (`GET hes/profile`).
  /// Sets [needsServerOnboarding] when server replies `409 onboarding_required`.
  Future<HesState?> _pullVpsState() async {
    if (!await _link.configured) {
      usingServerState = false;
      needsServerOnboarding = false;
      return null;
    }
    try {
      final response = await _link.getAuthenticated('hes/profile', timeout: const Duration(seconds: 10));
      if (response.statusCode == 409) {
        needsServerOnboarding = true;
        usingServerState = true;
        return null;
      }
      if (response.statusCode >= 400) {
        usingServerState = false;
        return null;
      }
      needsServerOnboarding = false;
      final decoded = jsonDecode(response.body);
      final p = (decoded is Map ? decoded['profile'] : null);
      if (p is! Map) return null;
      final stats = <String, double>{};
      final caps = <String, double>{};
      final assessed = <String>[];
      for (final b in (p['branches'] as List? ?? const [])) {
        for (final st in ((b as Map)['stats'] as List? ?? const [])) {
          final m = st as Map;
          final id = '${m['id']}';
          stats[id] = ((m['value'] ?? 0) as num).toDouble();
          caps[id] = ((m['cap'] ?? 100) as num).toDouble();
          if (m['assessed'] == true) assessed.add(id);
        }
      }
      final userMap = p['user'] as Map?;
      serverTitle = userMap?['title']?.toString();
      usingServerState = true;
      return HesState.fromJson({
        'stats': stats,
        'caps': caps,
        'assessed': assessed,
        'level': p['level'],
        'xp': p['xp'],
        'xp_next': p['xp_next'],
        'xp_total': p['xp_total'],
        'ap': p['ap'],
        'coins': p['coins'],
        'power_value': p['power'],
        'rank_name': p['rank'],
        'class_name': userMap?['class'],
        'unlocked': [
          for (final a in (p['abilities'] as List? ?? const []))
            if ((a as Map)['unlocked'] == true) '${a['id']}'
        ],
        'xp_log': p['xp_log'] ?? const [],
      });
    } catch (_) {
      usingServerState = false;
      return null;
    }
  }

  // ── Local static data & storage ─────────────────────────────────────────
  static const moduleFiles = [
    'abstain', 'ai_dependency', 'art', 'assignment', 'class_attendance', 'coding', 'combat_training', 'devotion',
    'grooming', 'hobby', 'integrity', 'memory_quiz', 'mood', 'plank', 'purpose_reflection', 'pushups', 'reading',
    'run', 'screen_time', 'self_defence_quiz', 'situps', 'sleep', 'social', 'spelling_quiz', 'squats', 'stretch',
    'study', 'vocabulary', 'wake', 'wealth', 'writing',
  ];
  static const defaultModules = [
    'pushups', 'situps', 'wake', 'study', 'reading', 'sleep', 'class_attendance', 'assignment', 'mood', 'coding',
  ];
  static const rewards = {'daily': (xp: 20, coins: 10), 'weekly': (xp: 100, coins: 50), 'side': (xp: 30, coins: 15)};

  HesData? data;
  Map<String, dynamic> _doc = {};
  File? _file;

  Future<HesData> load() async {
    if (data == null) {
      final tree = jsonDecode(await rootBundle.loadString('assets/hes/tree.json'));
      final index = <String, Map<String, dynamic>>{};
      for (final b in tree['branches']) {
        for (final s in b['stats']) {
          index[s['id']] = {...Map<String, dynamic>.from(s), 'branch': b['id']};
        }
      }
      final classes = jsonDecode(await rootBundle.loadString('assets/hes/classes.json'));
      final abilitiesRaw = jsonDecode(await rootBundle.loadString('assets/hes/abilities.json'));
      final abilities = (abilitiesRaw is List ? abilitiesRaw : (abilitiesRaw['abilities'] as List))
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final modules = <String, Map<String, dynamic>>{};
      for (final f in moduleFiles) {
        final m = Map<String, dynamic>.from(jsonDecode(await rootBundle.loadString('assets/hes/modules/$f.json')));
        modules[m['id']] = m;
      }
      data = HesData(index, List<Map<String, dynamic>>.from(tree['branches']), Map<String, dynamic>.from(classes),
          abilities, modules);
    }
    if (_file == null) {
      final dir = await _dir();
      _file = File('${dir.path}/hes.json');
      if (await _file!.exists()) {
        try {
          _doc = Map<String, dynamic>.from(jsonDecode(await _file!.readAsString()));
        } catch (_) {
          _doc = {};
        }
      }
    }
    await _loadQueue();
    return data!;
  }

  Future<void> _save() async {
    if (_file == null) return;
    await _file!.writeAsString(jsonEncode(_doc));
  }

  bool get onboarded => _doc['baseline'] != null;
  List<Map<String, dynamic>> get events =>
      _serverEvents ?? List<Map<String, dynamic>>.from(_doc['events'] ?? const []);
  List<Map<String, dynamic>> get localEvents => List<Map<String, dynamic>>.from(_doc['events'] ?? const []);
  List<String> get activeModules {
    if (_serverModules != null) {
      return _serverModules!
          .where((m) => m['status'] == 'active' || m['active'] == true)
          .map((m) => '${m['id']}')
          .toList();
    }
    return List<String>.from(_doc['modules'] ?? defaultModules);
  }

  Map<String, dynamic> get settings => _serverSettings ?? Map<String, dynamic>.from(_doc['settings'] ?? const {});

  Future<void> onboard({Map<String, double>? stats, List<String>? modules}) async {
    final d = await load();
    final assessed = d.defaultAssessed();
    _doc['baseline'] = {
      'start': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'assessed': assessed,
      'stats': {for (final s in assessed) s: clampD(stats?[s] ?? 10, 0, 20)},
    };
    _doc['modules'] = modules ?? defaultModules;
    _doc['events'] ??= [];
    await _save();
  }

  Future<void> setModules(List<String> ids) async {
    _doc['modules'] = ids;
    await _save();
  }

  /// Toggle a module's status on V2 (`POST hes/modules/<id> {status}`) and locally.
  Future<void> setModuleStatus(String moduleId, bool enabled) async {
    final active = activeModules.toSet();
    enabled ? active.add(moduleId) : active.remove(moduleId);
    await setModules(active.toList());
    if (await _link.configured) {
      try {
        await _link.postAuthenticated(
          'hes/modules/${Uri.encodeComponent(moduleId)}',
          {'status': enabled ? 'active' : 'paused'},
          timeout: const Duration(seconds: 10),
        );
        await fetchModules();
      } catch (_) {}
    }
  }

  Future<HesState> state() async {
    final d = await load();
    if (!onboarded) await onboard();
    await flushQueue();
    final vps = await _pullVpsState();
    if (vps != null) return vps;
    return replay(d, Map<String, dynamic>.from(_doc['baseline']), localEvents, settings, until: DateTime.now());
  }

  Future<Map<String, dynamic>> _add(Map<String, dynamic> e) async {
    final event = {
      'id': 'ev-${DateTime.now().microsecondsSinceEpoch}',
      'at': DateTime.now().millisecondsSinceEpoch / 1000,
      'status': 'applied',
      'source': 'you',
      ...e,
    };
    final list = localEvents..add(event);
    _doc['events'] = list;
    await _save();
    if (event['kind'] == 'log') {
      _queue.add(Map<String, dynamic>.from(event));
      await _saveQueue();
      unawaited(flushQueue());
    }
    return event;
  }

  /// Log a tracked activity: module id + quantity.
  Future<String> log(String moduleId, double quantity, {String source = 'you', String? note}) async {
    final d = await load();
    final m = d.modules[moduleId];
    if (m == null) return 'No HES module called $moduleId.';
    final before = await state();
    await _add({'kind': 'log', 'module': moduleId, 'quantity': quantity, 'source': source, 'summary': note ?? m['name']});
    await flushQueue();
    final after = await state();
    final unit = m['unit'] ?? '';
    final lvl = after.level > before.level ? ' Level up! You are now level ${after.level}.' : '';
    return 'Logged ${_num(quantity)} ${unit.isEmpty ? '' : '$unit '}of ${m['name']}.$lvl';
  }

  /// Natural-language log.
  /// Online: calls `POST hes/log` (201 immediate or 202 async agent bridge with polling).
  /// Offline: falls back to local regex matching + offline queue.
  Future<String?> quickLog(
    String text, {
    String source = 'you',
    double? atEpoch,
    void Function(String status)? onProgress,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;

    if (await _link.configured) {
      try {
        final body = <String, dynamic>{'text': trimmed, if (atEpoch != null) 'at': atEpoch};
        final r = await _link.postAuthenticated('hes/log', body, timeout: const Duration(seconds: 15));
        if (r.statusCode == 201 || r.statusCode == 200) {
          final decoded = jsonDecode(r.body);
          final res = decoded is Map ? decoded['result'] : null;
          if (res is Map && res['ack'] != null) return '${res['ack']}';
          if (res is Map && res['summary'] != null) return '${res['summary']}';
          return 'Logged on Assimilis V2.';
        }
        if (r.statusCode == 202) {
          final decoded = jsonDecode(r.body);
          final pendingId = (decoded is Map ? decoded['pending'] : null)?.toString();
          if (pendingId != null && pendingId.isNotEmpty) {
            onProgress?.call('Parsing with Assimilis agent...');
            return await _pollPendingLog(pendingId);
          }
          return 'Sent to Assimilis agent.';
        }
      } catch (_) {
        // Fall through to local parser + offline queue when offline.
      }
    }

    final d = await load();
    final lower = trimmed.toLowerCase();
    Map<String, dynamic>? best;
    var bestLen = 0;
    for (final m in d.modules.values) {
      final names = [m['id'], m['name'], ...(m['aliases'] as List? ?? const [])].map((e) => '$e'.toLowerCase());
      for (final a in names) {
        if (a.length > bestLen && RegExp('(^|[^a-z])${RegExp.escape(a)}').hasMatch(lower)) {
          best = m;
          bestLen = a.length;
        }
      }
    }
    if (best == null) return null;
    final n = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(lower);
    var q = n != null ? double.parse(n.group(1)!) : 1.0;
    final kind = best['kind'];
    if ((kind == 'boolean' || kind == 'abstain_streak') &&
        RegExp(r"\b(relapse|failed|slipped|broke|didn't|did not)\b").hasMatch(lower)) {
      q = 0;
    }
    if (lower.contains('hour') && '${best['unit']}'.startsWith('min')) q *= 60;
    return log(best['id'], q, source: source, note: trimmed);
  }

  Future<String> _pollPendingLog(String pendingId) async {
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      try {
        final r = await _link.getAuthenticated('hes/log/${Uri.encodeComponent(pendingId)}',
            timeout: const Duration(seconds: 10));
        if (r.statusCode >= 400) break;
        final decoded = jsonDecode(r.body);
        final p = decoded is Map ? decoded['pending'] : null;
        if (p is Map) {
          final st = '${p['status'] ?? ''}';
          if (st == 'done' || st == 'completed') {
            return '${p['reply'] ?? p['ack'] ?? 'Logged by Assimilis agent.'}';
          }
          if (st == 'error' || st == 'failed') {
            return 'Agent could not log: ${p['error'] ?? 'unknown error'}';
          }
        }
      } catch (_) {
        break;
      }
    }
    return 'Still processing on Assimilis V2 — pull to refresh in a moment.';
  }

  // ── Missions / Quests ───────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> quests() async {
    final d = await load();
    if (await _link.configured) {
      try {
        final r = await _link.getAuthenticated('hes/missions', timeout: const Duration(seconds: 10));
        if (r.statusCode < 400) {
          final decoded = jsonDecode(r.body);
          final raw = decoded is Map ? decoded['missions'] : null;
          if (raw is List) {
            _serverMissions = raw.map((e) => _normalizeMission(Map<String, dynamic>.from(e as Map))).toList();
            return _serverMissions!;
          }
          if (raw is Map) {
            final flat = <Map<String, dynamic>>[];
            for (final group in ['daily', 'weekly', 'side', 'active']) {
              final list = raw[group];
              if (list is List) {
                for (final e in list) {
                  flat.add(_normalizeMission({...Map<String, dynamic>.from(e as Map), 'group': group}));
                }
              }
            }
            if (flat.isNotEmpty) {
              _serverMissions = flat;
              return flat;
            }
          }
        }
      } catch (_) {}
    }

    _serverMissions = null;
    final today = dayOf(DateTime.now());
    final out = <Map<String, dynamic>>[];
    for (final id in activeModules) {
      final m = d.modules[id];
      if (m == null) continue;
      var missions = (m['missions'] as List? ?? const []).where((ms) => ms['type'] == 'daily').toList();
      if (missions.isEmpty && m['goal'] != null) {
        final unit = '${m['unit'] ?? ''}';
        missions = [
          {'type': 'daily', 'key': id, 'title': '${m['name']}: {target}${unit.isEmpty ? '' : ' $unit'}', 'unit': unit}
        ];
      } else if (missions.isEmpty && (m['kind'] == 'boolean' || m['kind'] == 'checkin')) {
        missions = [
          {
            'type': 'daily',
            'key': id,
            'title': m['kind'] == 'checkin' ? 'Check in: ${m['name']}' : '${m['name']} today',
            'unit': '',
          }
        ];
      }
      for (final ms in missions) {
        final target = ((ms['overload']?['default'] ?? m['goal'] ?? 1) as num).toDouble();
        final done = localEvents
            .where((e) =>
                e['status'] == 'applied' &&
                e['module'] == id &&
                dayOf(DateTime.fromMillisecondsSinceEpoch(((e['at'] as num) * 1000).toInt())) == today)
            .fold<double>(0, (a, e) => a + ((e['quantity'] ?? 0) as num).toDouble());
        final key = '${ms['key']}@${today.toIso8601String()}';
        final claimed =
            localEvents.any((e) => e['kind'] == 'mission' && e['data']?['key'] == key && e['status'] == 'applied');
        out.add({
          'module': id,
          'key': key,
          'title': _fill('${ms['title']}', target),
          'target': target,
          'done': done,
          'claimed': claimed,
          'unit': ms['unit'] ?? m['unit'] ?? '',
          'xp': rewards['daily']!.xp,
          'server': false,
        });
      }
    }
    return out;
  }

  Map<String, dynamic> _normalizeMission(Map<String, dynamic> m) {
    final target = ((m['target'] ?? m['goal'] ?? 1) as num).toDouble();
    final progress = ((m['progress'] ?? m['done'] ?? 0) as num).toDouble();
    final status = '${m['status'] ?? ''}';
    final claimed = m['claimed'] == true || status == 'completed' || status == 'done' || status == 'claimed';
    return {
      ...m,
      'id': '${m['id'] ?? m['key'] ?? ''}',
      'key': '${m['key'] ?? m['id'] ?? ''}',
      'title': '${m['title'] ?? m['name'] ?? 'Quest'}',
      'target': target <= 0 ? 1.0 : target,
      'done': claimed ? target : progress,
      'claimed': claimed,
      'unit': '${m['unit'] ?? ''}',
      'xp': ((m['xp'] ?? m['reward_xp'] ?? 20) as num).toInt(),
      'server': true,
    };
  }

  Future<String> claim(Map<String, dynamic> quest) async {
    if (quest['claimed'] == true) return 'Already completed.';
    if (quest['server'] == true && await _link.configured) {
      final mid = '${quest['id'] ?? quest['key']}';
      try {
        final r = await _link.postAuthenticated(
          'hes/missions/${Uri.encodeComponent(mid)}/done',
          const {},
          timeout: const Duration(seconds: 10),
        );
        if (r.statusCode < 400) {
          return 'Quest complete: ${quest['title']}.';
        }
        return 'Server could not complete quest (HTTP ${r.statusCode}).';
      } catch (e) {
        return 'Failed to complete quest: $e';
      }
    }
    if ((quest['done'] as double) < (quest['target'] as double)) {
      return 'Not done yet: ${_num(quest['done'])} of ${_num(quest['target'])}.';
    }
    final r = rewards['daily']!;
    await _add({
      'kind': 'mission',
      'summary': 'Quest: ${quest['title']}',
      'data': {'key': quest['key'], 'xp': r.xp, 'coins': r.coins},
    });
    return 'Quest complete: ${quest['title']}. +${r.xp} XP, +${r.coins} coins.';
  }

  // ── Events & Undo ───────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchEvents({int after = 0}) async {
    if (await _link.configured) {
      try {
        final r = await _link.getAuthenticated('hes/events?after=$after', timeout: const Duration(seconds: 10));
        if (r.statusCode < 400) {
          final decoded = jsonDecode(r.body);
          final list = decoded is Map ? decoded['events'] : null;
          if (list is List) {
            _serverEvents = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
            return _serverEvents!;
          }
        }
      } catch (_) {}
    }
    _serverEvents = null;
    return localEvents;
  }

  Future<String> undo(String eventId) async {
    if (_serverEvents != null && await _link.configured) {
      try {
        final r = await _link.postAuthenticated(
          'hes/events/${Uri.encodeComponent(eventId)}/undo',
          const {},
          timeout: const Duration(seconds: 10),
        );
        if (r.statusCode < 400) {
          await fetchEvents();
          return 'Event undone on server.';
        }
      } catch (_) {}
    }
    final list = localEvents;
    for (final e in list) {
      if (e['id'] == eventId) e['status'] = 'undone';
    }
    _doc['events'] = list;
    await _save();
    return 'Undone.';
  }

  Future<String> confirmEvent(String eventId) async {
    if (!await _link.configured) return 'Offline.';
    final r = await _link.postAuthenticated(
      'hes/events/${Uri.encodeComponent(eventId)}/confirm',
      const {},
      timeout: const Duration(seconds: 10),
    );
    if (r.statusCode < 400) {
      await fetchEvents();
      return 'Confirmed.';
    }
    return 'Could not confirm (HTTP ${r.statusCode}).';
  }

  // ── Modules ─────────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchModules() async {
    final d = await load();
    if (await _link.configured) {
      try {
        final r = await _link.getAuthenticated('hes/modules', timeout: const Duration(seconds: 10));
        if (r.statusCode < 400) {
          final decoded = jsonDecode(r.body);
          final raw = decoded is Map ? decoded['modules'] : null;
          if (raw is List) {
            _serverModules = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
            return _serverModules!;
          }
        }
      } catch (_) {}
    }
    _serverModules = null;
    final active = Set<String>.from(_doc['modules'] ?? defaultModules);
    return d.modules.values
        .map((m) => {...m, 'status': active.contains(m['id']) ? 'active' : 'paused'})
        .toList();
  }

  // ── Abilities & Titles ──────────────────────────────────────────────────
  List<Map<String, dynamic>> get abilityDefs => _serverAbilities ?? data?.abilities ?? const [];

  Future<List<Map<String, dynamic>>> fetchAbilities() async {
    await load();
    if (await _link.configured) {
      try {
        final r = await _link.getAuthenticated('hes/abilities', timeout: const Duration(seconds: 10));
        if (r.statusCode < 400) {
          final decoded = jsonDecode(r.body);
          final raw = decoded is Map ? decoded['abilities'] : null;
          if (raw is List) {
            _serverAbilities = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
            return _serverAbilities!;
          }
        }
      } catch (_) {}
    }
    _serverAbilities = null;
    return data?.abilities ?? const [];
  }

  int _missionCount(String key) => localEvents
      .where((e) => e['kind'] == 'mission' && e['status'] == 'applied')
      .where((e) => '${e['data']?['key'] ?? ''}'.split('@').first == key.split('@').first)
      .length;

  bool meets(Map? req, HesState s) {
    if (req == null || req.isEmpty) return true;
    if (req['level'] is num && s.level < (req['level'] as num)) return false;
    final missions = req['missions'] as Map?;
    if (missions != null) {
      for (final e in missions.entries) {
        if (_missionCount('${e.key}') < (e.value as num)) return false;
      }
    }
    final streaks = req['streak'] as Map?;
    if (streaks != null) {
      for (final e in streaks.entries) {
        final pattern = '${e.key}'.replaceAll('*', '');
        final best = (data?.modules.keys ?? const <String>[])
            .where((m) => m.startsWith(pattern))
            .map((m) => streak(localEvents, m).$2)
            .fold<int>(0, (a, b) => a > b ? a : b);
        if (best < (e.value as num)) return false;
      }
    }
    return true;
  }

  Future<String> unlock(Map<String, dynamic> ability) async {
    final s = await state();
    if (s.unlocked.contains(ability['id'])) return 'Already unlocked.';
    if (await _link.configured) {
      try {
        final r = await _link.postAuthenticated(
          'hes/abilities/${Uri.encodeComponent('${ability['id']}')}/unlock',
          const {},
          timeout: const Duration(seconds: 10),
        );
        if (r.statusCode < 400) {
          return 'Unlocked ${ability['name']}.';
        }
        final decoded = jsonDecode(r.body);
        if (decoded is Map && decoded['error'] != null) return '${decoded['error']}';
        return 'Server refused unlock (HTTP ${r.statusCode}).';
      } catch (e) {
        return 'Unlock failed: $e';
      }
    }
    if (!meets(ability['requires'] as Map?, s)) {
      return 'Not yet: ${ability['requires_text'] ?? 'requirements not met'}.';
    }
    final cost = ((ability['cost_ap'] ?? 1) as num).toInt();
    if (s.ap < cost) return 'You need $cost AP (you have ${s.ap}).';
    await _add({'kind': 'ability', 'summary': 'Ability: ${ability['name']}', 'data': {'ability': ability['id']}});
    return 'Unlocked ${ability['name']}.';
  }

  Future<String> title() async {
    if (usingServerState && serverTitle != null && serverTitle!.isNotEmpty) return serverTitle!;
    final s = await state();
    var t = 'Novice';
    try {
      final raw = jsonDecode(await rootBundle.loadString('assets/hes/abilities.json'));
      for (final x in (raw['titles'] as List? ?? const [])) {
        if (meets(x['requires'] as Map?, s)) t = '${x['name']}';
      }
    } catch (_) {}
    return t;
  }

  // ── Onboarding ──────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> fetchOnboarding() async {
    if (await _link.configured) {
      try {
        final r = await _link.getAuthenticated('hes/onboarding', timeout: const Duration(seconds: 10));
        if (r.statusCode < 400) {
          final decoded = jsonDecode(r.body);
          if (decoded is Map && decoded['questionnaire'] is Map) {
            return Map<String, dynamic>.from(decoded['questionnaire'] as Map);
          }
        }
      } catch (_) {}
    }
    return Map<String, dynamic>.from(jsonDecode(await rootBundle.loadString('assets/hes/questionnaire.json')));
  }

  Future<String> submitOnboarding(Map<String, dynamic> answers, {bool reassess = false}) async {
    if (await _link.configured) {
      final r = await _link.postAuthenticated(
        'hes/onboarding',
        {'answers': answers, if (reassess) 'reassess': true},
        timeout: const Duration(seconds: 15),
      );
      if (r.statusCode < 400) {
        needsServerOnboarding = false;
        return reassess ? 'Stats recalibrated on Assimilis V2.' : 'HES calibration complete.';
      }
      final decoded = jsonDecode(r.body);
      throw Exception(decoded is Map ? '${decoded['error'] ?? 'Onboarding failed'}' : 'Onboarding failed (${r.statusCode})');
    }
    // Offline fallback: map numeric answers (1-5 or 0-20) to starting stats.
    final stats = <String, double>{};
    answers.forEach((k, v) {
      if (v is num) stats[k] = clampD(v <= 5 ? v * 4 : v, 0, 20);
    });
    await onboard(stats: stats);
    return 'Local HES baseline saved.';
  }

  // ── Calendar ────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> fetchCalendar({String? startDate, int days = 7}) async {
    if (!await _link.configured) return null;
    final start = startDate ?? DateTime.now().toIso8601String().substring(0, 10);
    final r = await _link.getAuthenticated('hes/calendar?start=$start&days=$days', timeout: const Duration(seconds: 10));
    if (r.statusCode >= 400) return null;
    final decoded = jsonDecode(r.body);
    final cal = decoded is Map ? decoded['calendar'] : null;
    return cal is Map ? Map<String, dynamic>.from(cal) : null;
  }

  // ── Money / Wealth ──────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> fetchMoney({String? month}) async {
    if (!await _link.configured) return null;
    final m = month ?? DateTime.now().toIso8601String().substring(0, 7);
    final r = await _link.getAuthenticated('hes/money?month=${Uri.encodeComponent(m)}',
        timeout: const Duration(seconds: 10));
    if (r.statusCode >= 400) return null;
    final decoded = jsonDecode(r.body);
    final mon = decoded is Map ? decoded['money'] : null;
    return mon is Map ? Map<String, dynamic>.from(mon) : null;
  }

  Future<String> addMoneyEntry({
    required String direction,
    required double amount,
    String currency = 'JMD',
    String category = '',
    String merchant = '',
    String note = '',
  }) async {
    final body = <String, dynamic>{
      'direction': direction,
      'amount': amount,
      if (currency.isNotEmpty) 'currency': currency,
      if (category.isNotEmpty) 'category': category,
      if (merchant.isNotEmpty) 'merchant': merchant,
      if (note.isNotEmpty) 'note': note,
    };
    final r = await _link.postAuthenticated('hes/money', body, timeout: const Duration(seconds: 12));
    if (r.statusCode >= 400) {
      throw Exception('Could not save entry (HTTP ${r.statusCode}).');
    }
    final decoded = jsonDecode(r.body);
    final ack = (decoded is Map && decoded['result'] is Map) ? decoded['result']['ack'] : null;
    return ack?.toString() ?? 'Entry logged.';
  }

  Future<void> deleteMoneyEntry(String id) async {
    final r = await _link.deleteAuthenticated('hes/money/${Uri.encodeComponent(id)}',
        timeout: const Duration(seconds: 10));
    if (r.statusCode >= 400) {
      throw Exception('Delete failed (HTTP ${r.statusCode}).');
    }
  }

  // ── Settings ────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> fetchSettings() async {
    if (await _link.configured) {
      try {
        final r = await _link.getAuthenticated('hes/settings', timeout: const Duration(seconds: 10));
        if (r.statusCode < 400) {
          final decoded = jsonDecode(r.body);
          final s = decoded is Map ? decoded['settings'] : null;
          if (s is Map) {
            _serverSettings = Map<String, dynamic>.from(s);
            return _serverSettings!;
          }
        }
      } catch (_) {}
    }
    return Map<String, dynamic>.from(_doc['settings'] ?? const {});
  }

  Future<Map<String, dynamic>> saveServerSettings(Map<String, dynamic> patch) async {
    _doc['settings'] = {...Map<String, dynamic>.from(_doc['settings'] ?? const {}), ...patch};
    await _save();
    if (await _link.configured) {
      final r = await _link.postAuthenticated('hes/settings', patch, timeout: const Duration(seconds: 10));
      if (r.statusCode < 400) {
        final decoded = jsonDecode(r.body);
        final s = decoded is Map ? decoded['settings'] : null;
        if (s is Map) {
          _serverSettings = Map<String, dynamic>.from(s);
          return _serverSettings!;
        }
      }
    }
    return Map<String, dynamic>.from(_doc['settings'] ?? const {});
  }

  Future<void> setSetting(String key, Object value) async {
    await saveServerSettings({key: value});
  }

  // ── Reminders / Alerts actions ──────────────────────────────────────────
  Future<String> scheduleReminder({required String text, required String date, required String time}) async {
    final r = await _link.postAuthenticated(
      'hes/ops',
      {
        'ops': [
          {'op': 'checkin', 'text': text, 'date': date, 'at': time}
        ]
      },
      timeout: const Duration(seconds: 10),
    );
    if (r.statusCode >= 400) throw Exception('Could not schedule reminder (HTTP ${r.statusCode}).');
    return 'Reminder scheduled.';
  }

  Future<void> cancelReminder(String reminderId) async {
    await _link.postAuthenticated('hes/reminders/${Uri.encodeComponent(reminderId)}/cancel', const {},
        timeout: const Duration(seconds: 10));
  }

  Future<String> sendTestAlert() async {
    final r = await _link.postAuthenticated('hes/alerts/test', const {}, timeout: const Duration(seconds: 10));
    if (r.statusCode >= 400) throw Exception('Test alert failed (HTTP ${r.statusCode}).');
    return 'Test alert triggered on Assimilis V2.';
  }

  /// Fill quest title placeholders: {target}, {time} (wake time setting), anything else removed.
  String _fill(String title, double target) => title
      .replaceAll('{target}', _num(target))
      .replaceAll('{time}', '${settings['wake_time'] ?? '06:30'}')
      .replaceAll(RegExp(r'{[a-z_]+}'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _num(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
}
