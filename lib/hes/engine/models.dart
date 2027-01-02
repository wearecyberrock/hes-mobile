import 'dart:convert';

// HES core data model. Plain Dart with JSON round-trips so the whole state is one file on the phone
// (`hes_state.json`) and the same JSON goes into the Assimilis snapshot folder.

enum StatId { VIT, STR, INT, WIS, CHA, DSC }

extension StatInfo on StatId {
  String get label => const {
        StatId.VIT: 'Vitality',
        StatId.STR: 'Strength',
        StatId.INT: 'Intelligence',
        StatId.WIS: 'Wisdom',
        StatId.CHA: 'Charisma',
        StatId.DSC: 'Discipline',
      }[this]!;

  /// What the stat means in real life (shown in the Status Window).
  String get grounding => const {
        StatId.VIT: 'Sleep, food, hydration, body composition',
        StatId.STR: 'Training, calisthenics, physical output',
        StatId.INT: 'Study, coding, deliberate practice',
        StatId.WIS: 'Money, planning, journaling, reflection',
        StatId.CHA: 'Looks, grooming, voice, social reps',
        StatId.DSC: 'Focus, screen-time control, consistency',
      }[this]!;

  /// The Assimilis server groups HES into 5 branches; this is how phone stats map onto them.
  String get assimilisBranch => const {
        StatId.VIT: 'flesh',
        StatId.STR: 'flesh',
        StatId.INT: 'mind',
        StatId.WIS: 'materials',
        StatId.CHA: 'skills',
        StatId.DSC: 'spirit',
      }[this]!;
}

StatId statFrom(Object? v, [StatId fallback = StatId.DSC]) {
  final s = '$v'.toUpperCase().trim();
  for (final id in StatId.values) {
    if (id.name == s) return id;
  }
  return fallback;
}

/// The "maxing" paths the System builds quests around.
enum MaxPath { looksmax, moneymax, personalitymax, physiquemax, mindmax, disciplinemax }

extension MaxPathInfo on MaxPath {
  String get label => const {
        MaxPath.looksmax: 'Looksmaxing',
        MaxPath.moneymax: 'Moneymaxing',
        MaxPath.personalitymax: 'Personalitymaxing',
        MaxPath.physiquemax: 'Physique',
        MaxPath.mindmax: 'Mind & Skills',
        MaxPath.disciplinemax: 'Discipline',
      }[this]!;

  StatId get stat => const {
        MaxPath.looksmax: StatId.CHA,
        MaxPath.moneymax: StatId.WIS,
        MaxPath.personalitymax: StatId.CHA,
        MaxPath.physiquemax: StatId.STR,
        MaxPath.mindmax: StatId.INT,
        MaxPath.disciplinemax: StatId.DSC,
      }[this]!;
}

MaxPath? maxPathFrom(Object? v) {
  for (final p in MaxPath.values) {
    if (p.name == '$v') return p;
  }
  return null;
}

enum QuestKind { daily, urgent, boss, recovery, dungeon, side, hidden }

QuestKind questKindFrom(Object? v) =>
    QuestKind.values.firstWhere((k) => k.name == '$v', orElse: () => QuestKind.side);

class Quest {
  String id;
  String title;
  QuestKind kind;
  StatId stat;
  double target;
  double progress;
  String unit;
  int xp;
  int coins;
  bool completed;

  /// HES day (see [HesClock.dayKey]) a daily belongs to; dailies are reissued every day.
  String? dayKey;
  int? deadlineAt;
  String? penalty;
  String source; // system | ai | user | calendar | guard | alarm
  String? note;

  Quest({
    required this.id,
    required this.title,
    required this.kind,
    required this.stat,
    this.target = 1,
    this.progress = 0,
    this.unit = 'done',
    this.xp = 30,
    this.coins = 15,
    this.completed = false,
    this.dayKey,
    this.deadlineAt,
    this.penalty,
    this.source = 'system',
    this.note,
  });

  double get ratio => target <= 0 ? (completed ? 1 : 0) : (progress / target).clamp(0, 1).toDouble();

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'kind': kind.name,
        'stat': stat.name,
        'target': target,
        'progress': progress,
        'unit': unit,
        'xp': xp,
        'coins': coins,
        'completed': completed,
        if (dayKey != null) 'dayKey': dayKey,
        if (deadlineAt != null) 'deadlineAt': deadlineAt,
        if (penalty != null) 'penalty': penalty,
        'source': source,
        if (note != null) 'note': note,
      };

  factory Quest.fromJson(Map<String, dynamic> j) => Quest(
        id: '${j['id']}',
        title: '${j['title'] ?? 'Quest'}',
        kind: questKindFrom(j['kind']),
        stat: statFrom(j['stat']),
        target: (j['target'] as num?)?.toDouble() ?? 1,
        progress: (j['progress'] as num?)?.toDouble() ?? 0,
        unit: '${j['unit'] ?? 'done'}',
        xp: (j['xp'] as num?)?.toInt() ?? 30,
        coins: (j['coins'] as num?)?.toInt() ?? 15,
        completed: j['completed'] == true,
        dayKey: j['dayKey'] as String?,
        deadlineAt: (j['deadlineAt'] as num?)?.toInt(),
        penalty: j['penalty'] as String?,
        source: '${j['source'] ?? 'system'}',
        note: j['note'] as String?,
      );
}

/// A daily quest the System reissues every HES day.
class DailyTemplate {
  String id;
  String title;
  StatId stat;
  double target;
  String unit;
  int xp;
  int coins;
  bool enabled;

  DailyTemplate({
    required this.id,
    required this.title,
    required this.stat,
    this.target = 1,
    this.unit = 'done',
    this.xp = 30,
    this.coins = 15,
    this.enabled = true,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'stat': stat.name,
        'target': target,
        'unit': unit,
        'xp': xp,
        'coins': coins,
        'enabled': enabled,
      };

  factory DailyTemplate.fromJson(Map<String, dynamic> j) => DailyTemplate(
        id: '${j['id']}',
        title: '${j['title']}',
        stat: statFrom(j['stat']),
        target: (j['target'] as num?)?.toDouble() ?? 1,
        unit: '${j['unit'] ?? 'done'}',
        xp: (j['xp'] as num?)?.toInt() ?? 30,
        coins: (j['coins'] as num?)?.toInt() ?? 15,
        enabled: j['enabled'] != false,
      );
}

class ShopItem {
  String id;
  String name;
  int cost;
  String description;
  int redeemed;
  ShopItem({required this.id, required this.name, required this.cost, this.description = '', this.redeemed = 0});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'cost': cost, 'description': description, 'redeemed': redeemed};
  factory ShopItem.fromJson(Map<String, dynamic> j) => ShopItem(
        id: '${j['id']}',
        name: '${j['name']}',
        cost: (j['cost'] as num?)?.toInt() ?? 100,
        description: '${j['description'] ?? ''}',
        redeemed: (j['redeemed'] as num?)?.toInt() ?? 0,
      );
}

class Skill {
  String id;
  String name;
  StatId stat;
  int level;
  int lastPracticedAt;
  Skill({required this.id, required this.name, required this.stat, this.level = 1, required this.lastPracticedAt});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'stat': stat.name, 'level': level, 'lastPracticedAt': lastPracticedAt};
  factory Skill.fromJson(Map<String, dynamic> j) => Skill(
        id: '${j['id']}',
        name: '${j['name']}',
        stat: statFrom(j['stat']),
        level: (j['level'] as num?)?.toInt() ?? 1,
        lastPracticedAt: (j['lastPracticedAt'] as num?)?.toInt() ?? 0,
      );
}

class HesEvent {
  String id;
  int at;
  String kind; // log | quest | penalty | level | shop | guard | alarm | brain | sync | meal | skill | system
  String summary;
  StatId? stat;
  int xp;
  int coins;
  Map<String, dynamic>? meta;

  HesEvent({
    required this.id,
    required this.at,
    required this.kind,
    required this.summary,
    this.stat,
    this.xp = 0,
    this.coins = 0,
    this.meta,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'at': at,
        'kind': kind,
        'summary': summary,
        if (stat != null) 'stat': stat!.name,
        'xp': xp,
        'coins': coins,
        if (meta != null) 'meta': meta,
      };

  factory HesEvent.fromJson(Map<String, dynamic> j) => HesEvent(
        id: '${j['id']}',
        at: (j['at'] as num?)?.toInt() ?? 0,
        kind: '${j['kind'] ?? 'log'}',
        summary: '${j['summary'] ?? ''}',
        stat: j['stat'] == null ? null : statFrom(j['stat']),
        xp: (j['xp'] as num?)?.toInt() ?? 0,
        coins: (j['coins'] as num?)?.toInt() ?? 0,
        meta: (j['meta'] as Map?)?.cast<String, dynamic>(),
      );
}

class Meal {
  String id;
  int at;
  String label;
  int calories;
  int protein;
  int carbs;
  int fat;
  String? photoPath; // stays on the phone unless the person allows meal photos in the snapshot
  Meal({
    required this.id,
    required this.at,
    required this.label,
    required this.calories,
    this.protein = 0,
    this.carbs = 0,
    this.fat = 0,
    this.photoPath,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'at': at,
        'label': label,
        'calories': calories,
        'protein': protein,
        'carbs': carbs,
        'fat': fat,
        if (photoPath != null) 'photoPath': photoPath,
      };
  factory Meal.fromJson(Map<String, dynamic> j) => Meal(
        id: '${j['id']}',
        at: (j['at'] as num?)?.toInt() ?? 0,
        label: '${j['label'] ?? 'Meal'}',
        calories: (j['calories'] as num?)?.toInt() ?? 0,
        protein: (j['protein'] as num?)?.toInt() ?? 0,
        carbs: (j['carbs'] as num?)?.toInt() ?? 0,
        fat: (j['fat'] as num?)?.toInt() ?? 0,
        photoPath: j['photoPath'] as String?,
      );
}

enum GuardMode { dailyLimit, untilQuestsDone, bedtime, always }

GuardMode guardModeFrom(Object? v) =>
    GuardMode.values.firstWhere((m) => m.name == '$v', orElse: () => GuardMode.dailyLimit);

/// One app the Focus Shield watches. The native guard reads these rules (pushed as JSON).
class GuardRule {
  String id;
  String packageName;
  String label;
  GuardMode mode;
  int dailyLimitMin;
  String bedtimeStart; // HH:mm
  String bedtimeEnd; // HH:mm
  int unlockCost; // coins for a 15-minute pass
  bool enabled;

  /// A Pact is a rule you set while calm: loosening it only takes effect after [pactCooldownMin].
  bool pact;
  int? loosenRequestedAt;
  Map<String, dynamic>? pendingChange;

  /// Closed until this moment (ms), then the rule is what it was before ([was]).
  int? until;
  Map<String, dynamic>? was;

  /// Puts back what the rule was before a timed block. True when something changed.
  bool lapse(int nowMs) {
    if (until == null || nowMs < until!) return false;
    enabled = was?['enabled'] == true;
    mode = guardModeFrom(was?['mode'] ?? mode.name);
    until = was = null;
    return true;
  }

  GuardRule({
    required this.id,
    required this.packageName,
    required this.label,
    this.mode = GuardMode.dailyLimit,
    this.dailyLimitMin = 30,
    this.bedtimeStart = '23:00',
    this.bedtimeEnd = '06:00',
    this.unlockCost = 40,
    this.enabled = true,
    this.pact = false,
    this.loosenRequestedAt,
    this.pendingChange,
    this.until,
    this.was,
  });

  static const pactCooldownMin = 10;

  Map<String, dynamic> toJson() => {
        'id': id,
        'packageName': packageName,
        'label': label,
        'mode': mode.name,
        'dailyLimitMin': dailyLimitMin,
        'bedtimeStart': bedtimeStart,
        'bedtimeEnd': bedtimeEnd,
        'unlockCost': unlockCost,
        'enabled': enabled,
        'pact': pact,
        if (loosenRequestedAt != null) 'loosenRequestedAt': loosenRequestedAt,
        if (pendingChange != null) 'pendingChange': pendingChange,
        if (until != null) 'until': until,
        if (was != null) 'was': was,
      };

  factory GuardRule.fromJson(Map<String, dynamic> j) => GuardRule(
        id: '${j['id']}',
        packageName: '${j['packageName']}',
        label: '${j['label'] ?? j['packageName']}',
        mode: guardModeFrom(j['mode']),
        dailyLimitMin: (j['dailyLimitMin'] as num?)?.toInt() ?? 30,
        bedtimeStart: '${j['bedtimeStart'] ?? '23:00'}',
        bedtimeEnd: '${j['bedtimeEnd'] ?? '06:00'}',
        unlockCost: (j['unlockCost'] as num?)?.toInt() ?? 40,
        enabled: j['enabled'] != false,
        pact: j['pact'] == true,
        loosenRequestedAt: (j['loosenRequestedAt'] as num?)?.toInt(),
        pendingChange: (j['pendingChange'] as Map?)?.cast<String, dynamic>(),
        until: (j['until'] as num?)?.toInt(),
        was: (j['was'] as Map?)?.cast<String, dynamic>(),
      );
}

class HesAlarm {
  String id;
  int hour;
  int minute;
  List<int> weekdays; // 1=Mon … 7=Sun; empty = once
  String label;
  bool wakeQuest; // turning it off counts only after the wake quest is done
  bool enabled;
  HesAlarm({
    required this.id,
    required this.hour,
    required this.minute,
    this.weekdays = const [],
    this.label = 'Wake up',
    this.wakeQuest = true,
    this.enabled = true,
  });

  String get timeLabel => '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  static final _wake = RegExp(r"\b(?:wake|awake|rise|get ?up|morning alarm|out of bed|fajr)\b", caseSensitive: false);

  /// Whether an alarm called [label] is for waking up. Only those run the wake quest and the morning brief:
  /// "Take medicine" at 5 PM is a reminder, however it was made.
  static bool isWake(String label) {
    final t = label.trim();
    return t.isEmpty || t.toLowerCase() == 'alarm' || _wake.hasMatch(t);
  }

  /// Next time this alarm rings after [now].
  DateTime? nextFire(DateTime now) {
    if (!enabled) return null;
    for (var add = 0; add < 8; add++) {
      final d = DateTime(now.year, now.month, now.day + add, hour, minute);
      if (!d.isAfter(now)) continue;
      if (weekdays.isEmpty || weekdays.contains(d.weekday)) return d;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'hour': hour,
        'minute': minute,
        'weekdays': weekdays,
        'label': label,
        'wakeQuest': wakeQuest,
        'enabled': enabled,
      };

  factory HesAlarm.fromJson(Map<String, dynamic> j) => HesAlarm(
        id: '${j['id']}',
        hour: (j['hour'] as num?)?.toInt() ?? 7,
        minute: (j['minute'] as num?)?.toInt() ?? 0,
        weekdays: ((j['weekdays'] as List?) ?? const []).map((e) => (e as num).toInt()).toList(),
        label: '${j['label'] ?? 'Wake up'}',
        wakeQuest: j['wakeQuest'] != false,
        enabled: j['enabled'] != false,
      );
}

class Profile {
  String name;
  String mainClass;
  String subclass;
  List<String> titles;
  String activeTitle;
  List<MaxPath> paths;
  bool onboarded;
  /// Earned milestones, oldest first: {id, title, desc, at, source}. See `Progression`.
  List<Map<String, dynamic>> achievements;
  /// The class evolves with the stats until the player (or the Core, on the player's request) names one.
  bool classAuto;
  /// The player chose the title to wear: newly earned titles are added but not worn.
  bool titlePinned;
  /// Who the player is, in their own words (work, goals, life): what the Core reads to pick a class or title.
  String bio;
  /// What the player aims to be in real life ("doctor"). While the class is automatic it comes from this ([RealClass]).
  String aim;
  Profile({
    this.name = 'Player',
    this.mainClass = 'Unawakened',
    this.subclass = '',
    List<String>? titles,
    this.activeTitle = '',
    List<MaxPath>? paths,
    this.onboarded = false,
    List<Map<String, dynamic>>? achievements,
    this.classAuto = true,
    this.titlePinned = false,
    this.bio = '',
    this.aim = '',
  })  : titles = titles ?? [],
        paths = paths ?? [],
        achievements = achievements ?? [];

  /// A placeholder class the System may replace as the stats grow.
  static bool genericClass(String c) => const {'', 'unawakened', 'awakened', 'player'}.contains(c.trim().toLowerCase());

  Map<String, dynamic> toJson() => {
        'name': name,
        'mainClass': mainClass,
        'subclass': subclass,
        'titles': titles,
        'activeTitle': activeTitle,
        'paths': paths.map((p) => p.name).toList(),
        'onboarded': onboarded,
        'achievements': achievements,
        'classAuto': classAuto,
        'titlePinned': titlePinned,
        if (bio.isNotEmpty) 'bio': bio,
        if (aim.isNotEmpty) 'aim': aim,
      };

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        name: '${j['name'] ?? 'Player'}',
        mainClass: '${j['mainClass'] ?? 'Unawakened'}',
        subclass: '${j['subclass'] ?? ''}',
        titles: ((j['titles'] as List?) ?? const []).map((e) => '$e').toList(),
        activeTitle: '${j['activeTitle'] ?? ''}',
        paths: ((j['paths'] as List?) ?? const []).map(maxPathFrom).whereType<MaxPath>().toList(),
        onboarded: j['onboarded'] == true,
        achievements: ((j['achievements'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList(),
        classAuto: j['classAuto'] is bool ? j['classAuto'] as bool : genericClass('${j['mainClass'] ?? ''}'),
        titlePinned: j['titlePinned'] == true,
        bio: '${j['bio'] ?? ''}',
        aim: '${j['aim'] ?? ''}',
      );
}

enum VoicePersona { solo, constellation, jarvis }

VoicePersona personaFrom(Object? v) =>
    VoicePersona.values.firstWhere((p) => p.name == '$v', orElse: () => VoicePersona.jarvis);

class HesSettings {
  VoicePersona persona;
  bool voiceOn;
  bool fogOfWar; // progressive unlocks; off = everything visible from day one
  int syncEveryHours; // 0 = manual only
  int nightlyBriefHour; // evening debrief
  bool shareMealPhotos;
  bool launcherClassic; // home screen shows a plain app grid instead of the System view
  int caloriesTarget;
  int proteinTarget;
  /// Website shield: the built-in adult list (on by default) and the player's own blocked sites.
  bool blockAdultSites;
  bool gameMaster; // the AI reviews the player every few hours and may act (within limits)
  bool autoUpdate; // check GitHub for a newer HES once a day and offer it
  bool addonAutoInstall; // the System installs the addons it designs; off = it suggests and the player taps INSTALL
  /// Who writes add-ons: "auto" (the brain order), or an agent CLI ("claude", "agy", "gemini", "codex") in HES's
  /// built-in Linux or in Termux.
  String builder;
  List<String> blockedSites;
  /// When the player asked to turn the adult list off; it turns off 24 h later (see [HesEngine.settlePacts]).
  int? adultOffRequestedAt;

  HesSettings({
    this.persona = VoicePersona.jarvis,
    this.voiceOn = true,
    this.fogOfWar = true,
    this.syncEveryHours = 12,
    this.nightlyBriefHour = 21,
    this.shareMealPhotos = false,
    this.launcherClassic = false,
    this.caloriesTarget = 2400,
    this.proteinTarget = 150,
    this.blockAdultSites = true,
    this.gameMaster = true,
    this.autoUpdate = true,
    this.addonAutoInstall = false,
    this.builder = 'auto',
    List<String>? blockedSites,
    this.adultOffRequestedAt,
  }) : blockedSites = blockedSites ?? [];

  Map<String, dynamic> toJson() => {
        'persona': persona.name,
        'voiceOn': voiceOn,
        'fogOfWar': fogOfWar,
        'syncEveryHours': syncEveryHours,
        'nightlyBriefHour': nightlyBriefHour,
        'shareMealPhotos': shareMealPhotos,
        'launcherClassic': launcherClassic,
        'caloriesTarget': caloriesTarget,
        'proteinTarget': proteinTarget,
        'blockAdultSites': blockAdultSites,
        'gameMaster': gameMaster,
        'autoUpdate': autoUpdate,
        'addonAutoInstall': addonAutoInstall,
        if (builder != 'auto') 'builder': builder,
        'blockedSites': blockedSites,
        if (adultOffRequestedAt != null) 'adultOffRequestedAt': adultOffRequestedAt,
      };

  factory HesSettings.fromJson(Map<String, dynamic> j) => HesSettings(
        persona: personaFrom(j['persona']),
        voiceOn: j['voiceOn'] != false,
        fogOfWar: j['fogOfWar'] != false,
        syncEveryHours: (j['syncEveryHours'] as num?)?.toInt() ?? 12,
        nightlyBriefHour: (j['nightlyBriefHour'] as num?)?.toInt() ?? 21,
        shareMealPhotos: j['shareMealPhotos'] == true,
        launcherClassic: j['launcherClassic'] == true,
        caloriesTarget: (j['caloriesTarget'] as num?)?.toInt() ?? 2400,
        proteinTarget: (j['proteinTarget'] as num?)?.toInt() ?? 150,
        blockAdultSites: j['blockAdultSites'] != false,
        gameMaster: j['gameMaster'] != false,
        autoUpdate: j['autoUpdate'] != false,
        addonAutoInstall: j['addonAutoInstall'] == true,
        builder: const {'claude', 'agy', 'gemini', 'codex'}.contains(j['builder']) ? '${j['builder']}' : 'auto',
        blockedSites: ((j['blockedSites'] as List?) ?? const []).map((x) => '$x').toList(),
        adultOffRequestedAt: (j['adultOffRequestedAt'] as num?)?.toInt(),
      );
}

class HesState {
  static const schema = 4;

  Profile profile;
  int xpTotal;
  int coins;
  int ap;
  Map<StatId, double> stats;
  double momentum; // XP multiplier: drops on missed dailies, recovers on clean days
  int streak; // consecutive HES days with every daily cleared
  int bestStreak;
  int createdAt;
  String? lastDayKey; // the HES day dailies were last issued for
  int lastSnapshotAt;
  List<DailyTemplate> dailies;
  List<Quest> quests;
  List<ShopItem> shop;
  List<Skill> skills;
  List<HesEvent> events;
  List<Meal> meals;
  List<GuardRule> guardRules;
  List<HesAlarm> alarms;
  List<Map<String, dynamic>> addons; // AI-forged trackers (rendered by the addon renderer)
  List<String> facts; // things the System was told to remember
  int gmLastRun; // when the Game Master last reviewed the player (epoch ms)
  String apiSentThrough; // HES API telemetry: last finished day sent (app time, unlocks)
  String apiSleepThrough; // HES API telemetry: last night's sleep sent
  int updateCheckedAt; // last GitHub update check (epoch ms)
  int updateNotified; // newest build the player was told about
  List<Map<String, dynamic>> addonSuggestions; // addons the System designed and is waiting to be allowed to install
  HesSettings settings;
  /// Newer subsystems keep their small saved data here (custom skills, auto-reply rules, security options, the step
  /// counter's baseline, addon usage...), so backups carry it without a schema change. Each key belongs to one module.
  Map<String, dynamic> ext;

  HesState({
    required this.profile,
    this.xpTotal = 0,
    this.coins = 0,
    this.ap = 0,
    required this.stats,
    this.momentum = 1.0,
    this.streak = 0,
    this.bestStreak = 0,
    required this.createdAt,
    this.lastDayKey,
    this.lastSnapshotAt = 0,
    required this.dailies,
    required this.quests,
    required this.shop,
    required this.skills,
    required this.events,
    required this.meals,
    required this.guardRules,
    required this.alarms,
    required this.addons,
    List<String>? facts,
    this.gmLastRun = 0,
    this.apiSentThrough = '',
    this.apiSleepThrough = '',
    this.updateCheckedAt = 0,
    this.updateNotified = 0,
    List<Map<String, dynamic>>? addonSuggestions,
    required this.settings,
    Map<String, dynamic>? ext,
  })  : facts = facts ?? [],
        addonSuggestions = addonSuggestions ?? [],
        ext = ext ?? {};

  Map<String, dynamic> toJson() => {
        'schema': schema,
        'profile': profile.toJson(),
        'xpTotal': xpTotal,
        'coins': coins,
        'ap': ap,
        'stats': {for (final e in stats.entries) e.key.name: e.value},
        'momentum': momentum,
        'streak': streak,
        'bestStreak': bestStreak,
        'createdAt': createdAt,
        if (lastDayKey != null) 'lastDayKey': lastDayKey,
        'lastSnapshotAt': lastSnapshotAt,
        'dailies': dailies.map((e) => e.toJson()).toList(),
        'quests': quests.map((e) => e.toJson()).toList(),
        'shop': shop.map((e) => e.toJson()).toList(),
        'skills': skills.map((e) => e.toJson()).toList(),
        'events': events.map((e) => e.toJson()).toList(),
        'meals': meals.map((e) => e.toJson()).toList(),
        'guardRules': guardRules.map((e) => e.toJson()).toList(),
        'alarms': alarms.map((e) => e.toJson()).toList(),
        'addons': addons,
        'facts': facts,
        'gmLastRun': gmLastRun,
        'apiSentThrough': apiSentThrough,
        'apiSleepThrough': apiSleepThrough,
        'updateCheckedAt': updateCheckedAt,
        'updateNotified': updateNotified,
        'addonSuggestions': addonSuggestions,
        'settings': settings.toJson(),
        'ext': ext,
      };

  static List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
      ((raw as List?) ?? const []).whereType<Map>().map((m) => f(m.cast<String, dynamic>())).toList();

  factory HesState.fromJson(Map<String, dynamic> j) {
    final rawStats = (j['stats'] as Map?) ?? const {};
    return HesState(
      profile: Profile.fromJson(((j['profile'] as Map?) ?? const {}).cast<String, dynamic>()),
      xpTotal: (j['xpTotal'] as num?)?.toInt() ?? 0,
      coins: (j['coins'] as num?)?.toInt() ?? 0,
      ap: (j['ap'] as num?)?.toInt() ?? 0,
      stats: {for (final s in StatId.values) s: (rawStats[s.name] as num?)?.toDouble() ?? 10},
      momentum: (j['momentum'] as num?)?.toDouble() ?? 1.0,
      streak: (j['streak'] as num?)?.toInt() ?? 0,
      bestStreak: (j['bestStreak'] as num?)?.toInt() ?? 0,
      createdAt: (j['createdAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      lastDayKey: j['lastDayKey'] as String?,
      lastSnapshotAt: (j['lastSnapshotAt'] as num?)?.toInt() ?? 0,
      dailies: _list(j['dailies'], DailyTemplate.fromJson),
      quests: _list(j['quests'], Quest.fromJson),
      shop: _list(j['shop'], ShopItem.fromJson),
      skills: _list(j['skills'], Skill.fromJson),
      events: _list(j['events'], HesEvent.fromJson),
      meals: _list(j['meals'], Meal.fromJson),
      guardRules: _list(j['guardRules'], GuardRule.fromJson),
      alarms: _list(j['alarms'], HesAlarm.fromJson),
      addons: ((j['addons'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList(),
      facts: ((j['facts'] as List?) ?? const []).map((e) => '$e').toList(),
      gmLastRun: (j['gmLastRun'] as num?)?.toInt() ?? 0,
      apiSentThrough: '${j['apiSentThrough'] ?? ''}',
      apiSleepThrough: '${j['apiSleepThrough'] ?? ''}',
      updateCheckedAt: (j['updateCheckedAt'] as num?)?.toInt() ?? 0,
      updateNotified: (j['updateNotified'] as num?)?.toInt() ?? 0,
      addonSuggestions: [for (final x in (j['addonSuggestions'] as List? ?? const [])) if (x is Map) x.cast<String, dynamic>()],
      settings: HesSettings.fromJson(((j['settings'] as Map?) ?? const {}).cast<String, dynamic>()),
      ext: j['ext'] is Map ? (jsonDecode(jsonEncode(j['ext'])) as Map).cast<String, dynamic>() : null,
    );
  }
}
