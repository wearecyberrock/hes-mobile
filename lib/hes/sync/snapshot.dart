import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import '../../assimilis/links/hermes_link.dart';
import '../engine/engine.dart';
import '../engine/models.dart';

/// One dated folder of everything HES recorded since the last send. Assimilis (or Drive, or anything) reads it:
///   HES/2026-12-05_2100/
///     README.md         what is in here
///     journal.md        readable summary for agents and Obsidian
///     stats.json        level, rank, stats, streaks (+ the Assimilis 5-branch view)
///     events.jsonl      every log, quest, XP, penalty, guard step since the last snapshot
///     quests.json       open and finished quests
///     meals.csv         meals since the last snapshot
///     screen-time.csv   minutes per app today (Usage Access)
///     state.json        the full HES state (secrets and private photos excluded)
///     photos/           meal photos, only if you allow it
class HesSnapshot {
  final String folder; // HES/2026-12-05_2100
  final Map<String, Uint8List> files;
  const HesSnapshot(this.folder, this.files);

  static String stamp(DateTime t) =>
      '${t.year}-${_2(t.month)}-${_2(t.day)}_${_2(t.hour)}${_2(t.minute)}';
  static String _2(int v) => v.toString().padLeft(2, '0');

  static String _csv(Object? v) {
    final s = '${v ?? ''}';
    return s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  /// Pure: builds the files from state. [since] = epoch ms of the previous snapshot.
  static HesSnapshot build(HesEngine e, {required int since, Map<String, int> screenMinutes = const {}, Map<String, String> appLabels = const {}}) {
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

    // Full state minus anything that must stay on the phone.
    final shareable = s.toJson()
      ..['meals'] = s.meals.map((m) => (m.toJson()..remove('photoPath'))).toList();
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
    if (entries.isNotEmpty) {
      md
        ..writeln()
        ..writeln('## Screen time today')
        ..writeln(entries.take(10).map((x) => '- ${appLabels[x.key] ?? x.key}: ${x.value} min').join('\n'));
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
- `photos/` meal photos (only when the player allows it)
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

  Future<int> sendToAssimilis() => HermesLink.instance.uploadToWorkspace(folder, files);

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
      if (f is! File || f.path.endsWith('/.sent')) continue;
      files[f.path.substring(d.path.length + 1)] = await f.readAsBytes();
    }
    return HesSnapshot('HES/${d.path.split('/').last}', files);
  }

  static Future<void> markSent(String localPath) => File('$localPath/.sent').writeAsString(DateTime.now().toIso8601String());
}
