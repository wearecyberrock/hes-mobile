import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../assimilis/links/hermes_link.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/plan.dart';
import '../signals/phone_signals.dart';

/// One dated folder of everything HES recorded since the last send. Assimilis (or Drive, or anything) reads it:
///   HES/2026-12-05_210012/
///     README.md         what is in here
///     journal.md        readable summary for agents and Obsidian
///     stats.json        level, rank, stats, streaks (+ the Assimilis 5-branch view)
///     events.jsonl      every log, quest, XP, penalty, guard step since the last snapshot
///     quests.json       open and finished quests
///     meals.csv         meals since the last snapshot
///     screen-time.csv   minutes per app today (Usage Access)
///     plan.json         the player's plan: modes, timetable, skills, gym programme, weekly score
///     timetable.csv     the same timetable as a table to open or print
///     signals.json      the last days from the phone: sleep estimate, night use, pickups, unlocks, app minutes
///     state.json        the full HES state (secrets and private photos excluded)
///     photos/           meal photos, only if you allow it
///     MANIFEST.json     sent last: every file's size and sha256. No manifest = the folder is still arriving.
class HesSnapshot {
  /// Never leaves this phone in a sync (AGENTS.md, Privacy Vault): body, biometrics, test results and where they go.
  static const phoneOnly = {'acts', 'soulBody', 'biometric_raids', 'healthSeen', 'healthAt', 'statTests', 'statLog', 'editUndo', //
    'places', 'placeVisits', 'placeTrips', 'placeTail', 'placeLastSteps', 'placeAsked', 'rooms', //
    'money', 'moneyBudgets', 'moneyRates', 'moneyLearn', 'moneyCur', 'moneyAsked', //
    'people', 'letters', 'lifeAsk', 'agentNotes', 'leave', 'homeApps', 'homeTiles', 'terminalJobs', 'eventFired', 'wakeFired', 'tv', 'buds', 'budsAt', 'myCard', 'laptopNow', 'clients', 'ideas', 'notes', 'deskAsk', 'calls', 'weather', 'weatherTry', 'aloud', 'inboxRead', 'lastPhone'};

  /// The only parts of a day record that are synced. Heart, workouts and watch sleep are not here on purpose.
  static const dayKeys = {'done', 'all', 'first', 'xp', 'missed', 'opened', 'screen', 'night', 'pickups', 'steps', 'pull', 'tomorrow'};

  static Map<String, dynamic> shareableExt(Map<String, dynamic> ext) => {
        for (final x in ext.entries)
          if (x.key == 'days' && x.value is Map)
            'days': {
              for (final d in (x.value as Map).entries)
                if (d.value is Map) '${d.key}': {for (final v in (d.value as Map).entries) if (dayKeys.contains(v.key)) '${v.key}': v.value},
            }
          else if (!phoneOnly.contains(x.key))
            x.key: x.value,
      };

  final String folder; // HES/2026-12-05_210012
  final Map<String, Uint8List> files;
  const HesSnapshot(this.folder, this.files);

  static String stamp(DateTime t) =>
      '${t.year}-${_2(t.month)}-${_2(t.day)}_${_2(t.hour)}${_2(t.minute)}${_2(t.second)}'; // seconds: two sends a minute apart never share a folder
  static String _2(int v) => v.toString().padLeft(2, '0');

  static String _csv(Object? v) {
    final s = '${v ?? ''}';
    return s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  /// Pure: builds the files from state. [since] = epoch ms of the previous snapshot.
  static HesSnapshot build(HesEngine e,
      {required int since, Map<String, int> screenMinutes = const {}, Map<String, String> appLabels = const {}, List<DaySignals> signals = const []}) {
    final s = e.s;
    final now = e.clock.now();
    final folder = 'HES/${stamp(now)}';
    final enc = const JsonEncoder.withIndent('  ');
    final files = <String, Uint8List>{};
    void put(String name, String text) => files[name] = Uint8List.fromList(utf8.encode(text));

    final newEvents = s.events.where((x) => x.at > since).toList().reversed.toList();
    final newMeals = s.meals.where((m) => m.at > since).toList().reversed.toList();
    final lvl = e.level;

    final branches = <String, double>{};
    for (final st in StatId.values) {
      branches[st.assimilisBranch] = (branches[st.assimilisBranch] ?? 0) + (s.stats[st] ?? 0);
    }

    put('stats.json', enc.convert({
      'generatedAt': now.toIso8601String(),
      'player': s.profile.name,
      'class': s.profile.mainClass,
      'subclass': s.profile.subclass,
      'title': s.profile.activeTitle,
      'aim': s.profile.aim,
      'paths': s.profile.paths.map((p) => p.name).toList(),
      'level': lvl.level,
      'xp': lvl.xp,
      'xpNext': lvl.next,
      'xpTotal': s.xpTotal,
      'rank': e.rank,
      'power': e.power,
      'coins': s.coins,
      'ap': s.ap,
      'streak': s.streak,
      'bestStreak': s.bestStreak,
      'momentum': s.momentum,
      'penaltyZone': e.inPenaltyZone,
      'stats': {for (final x in s.stats.entries) x.key.name: x.value},
      'assimilisBranches': branches,
      'today': {...() {
        final m = e.mealsToday();
        return {'calories': m.calories, 'protein': m.protein, 'carbs': m.carbs, 'fat': m.fat};
      }(), 'dailiesCleared': e.dailiesCleared},
    }));

    put('events.jsonl', newEvents.map((x) => jsonEncode(x.toJson())).join('\n') + (newEvents.isEmpty ? '' : '\n'));
    put('quests.json', enc.convert(s.quests.map((q) => q.toJson()).toList()));

    final meals = StringBuffer('time,label,calories,protein,carbs,fat\n');
    for (final m in newMeals) {
      meals.writeln([DateTime.fromMillisecondsSinceEpoch(m.at).toIso8601String(), m.label, m.calories, m.protein, m.carbs, m.fat].map(_csv).join(','));
    }
    put('meals.csv', meals.toString());

    final screen = StringBuffer('package,app,minutes_today,guarded\n');
    final guarded = {for (final r in s.guardRules.where((r) => r.enabled)) r.packageName: r};
    final entries = screenMinutes.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    for (final x in entries) {
      screen.writeln([x.key, appLabels[x.key] ?? guarded[x.key]?.label ?? '', x.value, guarded.containsKey(x.key)].map(_csv).join(','));
    }
    put('screen-time.csv', screen.toString());

    if (signals.isNotEmpty) {
      put('signals.json', enc.convert({
        'note': 'Per date. sleep* = the night ending that date (screen off = phone down, an estimate); the rest = the day from 04:00.',
        'days': signals.map((d) => d.toJson()).toList(),
        'facts': SignalDigest.facts(signals),
      }));
    }

    final plan = Plan(e);
    if (plan.exists) {
      put('plan.json', enc.convert({
        ...plan.shareable(),
        'today': {'mode': plan.modeName(plan.mode), 'theme': plan.theme(plan.weekday)},
        'skillLevels': {for (final k in s.skills) k.name: {'level': k.level, 'next': plan.nextStep(k.id) ?? ''}},
        'score': {for (final c in plan.criteria) c.text: plan.score(plan.week, c.id)},
      }));
      put('timetable.csv', plan.csv());
    }

    // Full state minus anything that must stay on the phone.
    final shareable = s.toJson()
      ..['meals'] = s.meals.map((m) => (m.toJson()..remove('photoPath'))).toList()
      ..['ext'] = shareableExt(s.ext);
    put('state.json', enc.convert(shareable));

    final md = StringBuffer()
      ..writeln('# HES Status — ${s.profile.name}')
      ..writeln()
      ..writeln('*${now.toIso8601String()}* · Level **${lvl.level}** · Rank **${e.rank}** · Power ${e.power} · ${s.coins} coins · streak ${s.streak} (best ${s.bestStreak}) · momentum ${(s.momentum * 100).round()}%${e.inPenaltyZone ? ' · **PENALTY ZONE**' : ''}')
      ..writeln()
      ..writeln('Class: ${s.profile.mainClass}${s.profile.subclass.isEmpty ? '' : ' / ${s.profile.subclass}'} · Paths: ${s.profile.paths.map((p) => p.label).join(', ')}')
      ..writeln()
      ..writeln('## Stats')
      ..writeln(s.stats.entries.map((x) => '- **${x.key.name}** ${x.value.toStringAsFixed(1)} — ${x.key.grounding}').join('\n'))
      ..writeln()
      ..writeln('## Quests')
      ..writeln(s.quests.map((q) => '- [${q.completed ? 'x' : ' '}] (${q.kind.name}) ${q.title} — ${q.progress.toStringAsFixed(0)}/${q.target.toStringAsFixed(0)} ${q.unit}').join('\n'))
      ..writeln()
      ..writeln('## Since last sync (${newEvents.length} events)');
    for (final x in newEvents.reversed.take(60)) {
      md.writeln('- ${DateTime.fromMillisecondsSinceEpoch(x.at).toIso8601String().substring(0, 16)} · ${x.kind} · ${x.summary}${x.xp != 0 ? ' (${x.xp > 0 ? '+' : ''}${x.xp} XP)' : ''}');
    }
    if (plan.on) {
      md
        ..writeln()
        ..writeln('## Plan')
        ..writeln(plan.brief());
    }
    if (entries.isNotEmpty) {
      md
        ..writeln()
        ..writeln('## Screen time today')
        ..writeln(entries.take(10).map((x) => '- ${appLabels[x.key] ?? x.key}: ${x.value} min').join('\n'));
    }
    if (signals.isNotEmpty) {
      md
        ..writeln()
        ..writeln('## Phone signals')
        ..writeln()
        ..writeln(SignalDigest.table(signals, labels: appLabels))
        ..writeln(SignalDigest.facts(signals).map((f) => '- $f').join('\n'));
    }
    if (s.facts.isNotEmpty) {
      md
        ..writeln()
        ..writeln('## Remembered')
        ..writeln(s.facts.map((f) => '- $f').join('\n'));
    }
    put('journal.md', md.toString());

    put('README.md', '''
# HES snapshot ${stamp(now)}

Sent by the HES (Human Efficiency System) Android app. Plain files for any Assimilis agent:

- `journal.md` readable summary · `stats.json` level/rank/stats (+ `assimilisBranches`)
- `events.jsonl` one JSON event per line since the previous snapshot · `quests.json`
- `meals.csv` · `screen-time.csv` · `state.json` full HES state (no secrets, no private photos)
- `plan.json` and `timetable.csv` the player's plan (modes, timetable, skills, gym programme, weekly score), when they have one
- `signals.json` the last days from the phone: sleep estimate, night use, pickups, unlocks, minutes per app and category
- `photos/` meal photos (only when the player allows it)
- `MANIFEST.json` is uploaded last and lists every file with its size and sha256. A folder without it is still
  arriving (or the send broke and will resume): do not act on it yet.
''');
    return HesSnapshot(folder, files);
  }

  /// Adds meal photos the player allowed to share.
  Future<void> addPhotos(HesState s, {required int since}) async {
    if (!s.settings.shareMealPhotos) return;
    for (final m in s.meals.where((m) => m.at > since && m.photoPath != null).take(12)) {
      final f = File(m.photoPath!);
      if (await f.exists()) files['photos/${m.id}.jpg'] = await f.readAsBytes();
    }
  }

  /// Keeps a copy on the phone (`Documents/hes_snapshots/…`) so nothing is lost offline. Returns the folder path.
  Future<String> saveLocally() async {
    final root = Directory('${(await getApplicationDocumentsDirectory()).path}/hes_snapshots/$folder');
    for (final e in files.entries) {
      final f = File('${root.path}/${e.key}');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(e.value);
    }
    return root.path;
  }

  Uint8List zip() {
    final a = Archive();
    for (final e in files.entries) {
      a.addFile(ArchiveFile('$folder/${e.key}', e.value.length, e.value));
    }
    return Uint8List.fromList(ZipEncoder().encode(a));
  }

  /// Pure: the closing file of a send. [storedAs] maps a file to the path Assimilis saved it under.
  static Map<String, dynamic> manifest(String folder, Map<String, Uint8List> files, {Map<String, String> storedAs = const {}}) => {
        'folder': folder,
        'complete': true,
        'sentAt': DateTime.now().toIso8601String(),
        'files': [
          for (final e in files.entries.where((e) => e.key != 'MANIFEST.json'))
            {'name': e.key, 'bytes': e.value.length, 'sha256': sha256.convert(e.value).toString(), if (storedAs[e.key] != null) 'storedAs': storedAs[e.key]},
        ],
      };

  /// Delivers the folder to the Assimilis workspace and ends with MANIFEST.json. With [localPath] (the copy on the
  /// phone) progress is kept in `.progress`, so a send that broke half-way resumes without sending a file twice.
  Future<int> sendToAssimilis({String? localPath}) async {
    final prog = localPath == null ? null : File('$localPath/.progress');
    final done = <String, String>{};
    if (prog != null && await prog.exists()) {
      try {
        done.addAll((jsonDecode(await prog.readAsString()) as Map).map((k, v) => MapEntry('$k', '$v')));
      } catch (_) {}
    }
    Future<void> mark(String name, String storedAs) async {
      done[name] = storedAs;
      await prog?.writeAsString(jsonEncode(done));
    }

    final body = Map.of(files)..remove('MANIFEST.json');
    var n = await HermesLink.instance.uploadToWorkspace(folder, body, skip: done.keys.toSet(), onStored: mark);
    if (!done.containsKey('MANIFEST.json')) {
      final m = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest(folder, body, storedAs: done))));
      n += await HermesLink.instance.uploadToWorkspace(folder, {'MANIFEST.json': m}, onStored: mark);
    }
    return n;
  }

  /// Folders saved on the phone that were never delivered (sent on the next successful sync).
  static Future<List<Directory>> pending() async {
    final root = Directory('${(await getApplicationDocumentsDirectory()).path}/hes_snapshots/HES');
    if (!await root.exists()) return [];
    final dirs = await root.list().where((d) => d is Directory && !File('${d.path}/.sent').existsSync()).cast<Directory>().toList();
    dirs.sort((a, b) => a.path.compareTo(b.path));
    return dirs;
  }

  static Future<HesSnapshot> load(Directory d) async {
    final files = <String, Uint8List>{};
    await for (final f in d.list(recursive: true)) {
      if (f is! File || f.uri.pathSegments.last.startsWith('.')) continue;
      files[f.path.substring(d.path.length + 1)] = await f.readAsBytes();
    }
    return HesSnapshot('HES/${d.path.split('/').last}', files);
  }

  static Future<void> markSent(String localPath) => File('$localPath/.sent').writeAsString(DateTime.now().toIso8601String());
}
