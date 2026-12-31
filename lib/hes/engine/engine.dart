import 'dart:math';

import 'models.dart';
import 'pulse.dart';
import 'plan.dart';
import 'progression.dart';

/// Injected clock so the rules are testable. HES days start at 04:00 (a late night still counts as "today").
class HesClock {
  const HesClock();
  static const dayBoundaryHour = 4;

  DateTime now() => DateTime.now();

  static String dayKey(DateTime t) {
    final s = t.subtract(const Duration(hours: dayBoundaryHour));
    return '${s.year}-${s.month.toString().padLeft(2, '0')}-${s.day.toString().padLeft(2, '0')}';
  }

  static DateTime dayStart(String key) {
    final p = key.split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2], dayBoundaryHour);
  }
}

class FixedClock extends HesClock {
  DateTime t;
  FixedClock(this.t);
  @override
  DateTime now() => t;
}

/// What the UI and voice should announce after an engine call.
class SystemNotice {
  final String tag;
  final String title;
  final String body;
  final NoticeLevel level;
  const SystemNotice(this.tag, this.title, this.body, [this.level = NoticeLevel.info]);
  @override
  String toString() => '[$tag] $title — $body';
}

enum NoticeLevel { info, gold, urgent }

enum NoticeKind { questDone, levelUp, penalty, recovery, addon, guard, shop, rank, streak }

/// Ranks follow average stat value (E → Monarch).
const rankLadder = <(double, String)>[
  (12, 'E'),
  (22, 'D'),
  (34, 'C'),
  (48, 'B'),
  (62, 'A'),
  (76, 'S'),
  (88, 'SS'),
  (100, 'SSS'),
  (115, 'National'),
];

String gradeFor(double v) {
  for (final (limit, g) in rankLadder) {
    if (v < limit) return g;
  }
  return 'Monarch';
}

int xpToNext(int level) => (100 * pow(max(1, level), 1.45)).round();

({int level, int xp, int next}) levelFromXp(int total) {
  var level = 1;
  var rem = max(0, total);
  while (rem >= xpToNext(level)) {
    rem -= xpToNext(level);
    level++;
  }
  return (level: level, xp: rem, next: xpToNext(level));
}

/// Features that appear as real streaks are earned (Fog of War). Days are counted from first launch.
enum HesFeature { status, quests, core, guard, shop, skills, addons, analytics, launcher }

const featureUnlockDay = {
  HesFeature.status: 0,
  HesFeature.quests: 0,
  HesFeature.core: 0,
  HesFeature.guard: 0,
  HesFeature.shop: 7,
  HesFeature.skills: 7,
  HesFeature.addons: 14,
  HesFeature.analytics: 30,
  HesFeature.launcher: 0,
};

class HesEngine {
  final HesState s;
  final HesClock clock;
  final Random _rnd;
  HesEngine(this.s, {this.clock = const HesClock(), Random? random}) : _rnd = random ?? Random();

  static const dailyStatCap = 1.5;
  static const rustAfter = Duration(days: 21);
  static const maxEvents = 600;

  // ── Derived values ──────────────────────────────────────────────

  ({int level, int xp, int next}) get level => levelFromXp(s.xpTotal);
  double get power => (s.stats.values.fold(0.0, (a, b) => a + b) * 10).round() / 10;
  String get rank => gradeFor(s.stats.values.fold(0.0, (a, b) => a + b) / s.stats.length);
  String get today => HesClock.dayKey(clock.now());
  int get daysSinceStart => clock.now().difference(DateTime.fromMillisecondsSinceEpoch(s.createdAt)).inDays;

  bool unlocked(HesFeature f) => !s.settings.fogOfWar || (f == HesFeature.addons && s.addons.isNotEmpty) || daysSinceStart >= (featureUnlockDay[f] ?? 0) || s.bestStreak >= (featureUnlockDay[f] ?? 0);

  /// Days until a locked feature opens (0 when open).
  int daysUntil(HesFeature f) => unlocked(f) ? 0 : max(0, (featureUnlockDay[f] ?? 0) - daysSinceStart);

  List<Quest> get todaysDailies => s.quests.where((q) => q.kind == QuestKind.daily && q.dayKey == today).toList();
  List<Quest> get openQuests => s.quests.where((q) => !q.completed).toList();
  bool get inPenaltyZone => s.quests.any((q) => q.kind == QuestKind.recovery && !q.completed);
  bool get dailiesCleared => todaysDailies.isNotEmpty && todaysDailies.every((q) => q.completed);

  bool isRusty(Skill k) => clock.now().millisecondsSinceEpoch - k.lastPracticedAt >= rustAfter.inMilliseconds;

  String _id(String p) => '$p-${clock.now().microsecondsSinceEpoch.toRadixString(36)}${_rnd.nextInt(1 << 20).toRadixString(36)}';

  // ── New player ──────────────────────────────────────────────────

  static HesState newPlayer({String name = 'Player', List<MaxPath> paths = const [], HesClock clock = const HesClock()}) {
    final now = clock.now().millisecondsSinceEpoch;
    final state = HesState(
      profile: Profile(name: name, paths: List.of(paths), titles: ['Awakened'], activeTitle: 'Awakened'),
      stats: {for (final s in StatId.values) s: 10},
      createdAt: now,
      dailies: dailiesFor(paths),
      quests: [],
      shop: [
        ShopItem(id: 'shop-pass', name: '15-min App Pass', cost: 40, description: 'Opens one Focus Shield app for 15 minutes.'),
        ShopItem(id: 'shop-gaming', name: '1 Hour Gaming / Anime', cost: 120, description: 'Guilt-free leisure. No decay.'),
        ShopItem(id: 'shop-cheat', name: 'Cheat Meal', cost: 400, description: 'Earned refeed, no penalty.'),
        ShopItem(id: 'shop-gear', name: 'Gear Upgrade', cost: 1500, description: 'Training gear, tech or a wardrobe piece.'),
      ],
      skills: [],
      events: [],
      meals: [],
      guardRules: [
        GuardRule(id: 'rule-tiktok', packageName: 'com.zhiliaoapp.musically', label: 'TikTok', dailyLimitMin: 20),
        GuardRule(id: 'rule-ig', packageName: 'com.instagram.android', label: 'Instagram', dailyLimitMin: 30),
      ],
      alarms: [],
      addons: [],
      settings: HesSettings(),
    );
    final e = HesEngine(state, clock: clock);
    e.event('system', 'The System has awakened. Welcome, ${state.profile.name}.');
    e.rollover();
    return state;
  }

  /// Default daily quests: 3 baseline + one per chosen maxing path (max 5, as the System doc asks).
  static List<DailyTemplate> dailiesFor(List<MaxPath> paths) {
    final out = <DailyTemplate>[
      DailyTemplate(id: 'd-train', title: 'Train: workout or 100 push-ups', stat: StatId.STR, target: 1, unit: 'session', xp: 40, coins: 25),
      DailyTemplate(id: 'd-focus', title: 'Deep work block', stat: StatId.INT, target: 60, unit: 'min', xp: 45, coins: 30),
      DailyTemplate(id: 'd-sleep', title: 'Lights out on time (7.5h sleep)', stat: StatId.VIT, target: 1, unit: 'night', xp: 30, coins: 15),
    ];
    final extra = <MaxPath, DailyTemplate>{
      MaxPath.looksmax: DailyTemplate(id: 'd-looks', title: 'AM/PM skincare + 3L water', stat: StatId.CHA, target: 2, unit: 'check-ins', xp: 25, coins: 15),
      MaxPath.moneymax: DailyTemplate(id: 'd-money', title: 'Log spending + one income action', stat: StatId.WIS, target: 1, unit: 'review', xp: 30, coins: 20),
      MaxPath.personalitymax: DailyTemplate(id: 'd-social', title: 'Social rep: start one real conversation', stat: StatId.CHA, target: 1, unit: 'rep', xp: 35, coins: 20),
      MaxPath.physiquemax: DailyTemplate(id: 'd-protein', title: 'Hit protein target', stat: StatId.VIT, target: 1, unit: 'day', xp: 25, coins: 15),
      MaxPath.mindmax: DailyTemplate(id: 'd-learn', title: 'Learn: 30 min course / reading', stat: StatId.INT, target: 30, unit: 'min', xp: 30, coins: 15),
      MaxPath.disciplinemax: DailyTemplate(id: 'd-screen', title: 'Stay under screen-time limits', stat: StatId.DSC, target: 1, unit: 'day', xp: 30, coins: 20),
    };
    for (final p in paths) {
      final t = extra[p];
      if (t != null && out.length < 5 && out.every((d) => d.id != t.id)) out.add(t);
    }
    return out;
  }

  // ── Events ──────────────────────────────────────────────────────

  HesEvent event(String kind, String summary, {StatId? stat, int xp = 0, int coins = 0, Map<String, dynamic>? meta}) {
    final e = HesEvent(
      id: _id('ev'),
      at: clock.now().millisecondsSinceEpoch,
      kind: kind,
      summary: summary,
      stat: stat,
      xp: xp,
      coins: coins,
      meta: meta,
    );
    s.events.insert(0, e);
    if (s.events.length > maxEvents) s.events.removeRange(maxEvents, s.events.length);
    return e;
  }

  // ── Day rollover: issue dailies, judge yesterday ───────────────

  /// The templates today's quests come from: the player's plan when they have one (plus the dailies they or the Core
  /// added themselves), otherwise the usual set.
  Iterable<DailyTemplate> get issuedToday {
    final plan = Plan(this).templates();
    final mine = s.dailies.where((d) => d.enabled);
    return plan == null ? mine : [...plan, ...mine.where((d) => d.id.startsWith('d-ai-') || d.id.startsWith('d-user-'))];
  }

  /// After the daily templates change: today's untouched dailies are replaced by the new set; started ones stay.
  void reissueToday() {
    final key = today;
    s.quests.removeWhere((q) => q.kind == QuestKind.daily && q.dayKey == key && !q.completed && q.progress == 0);
    for (final t in issuedToday) {
      if (s.quests.any((q) => q.id == '${t.id}-$key')) continue;
      s.quests.add(Quest(
        id: '${t.id}-$key',
        title: t.title,
        kind: QuestKind.daily,
        stat: t.stat,
        target: t.target,
        unit: t.unit,
        xp: t.xp,
        coins: t.coins,
        dayKey: key,
        penalty: 'Momentum Decay if not cleared by 04:00',
      ));
    }
    s.lastDayKey = key;
  }

  /// Puts today's quests on the board and lets timed ones that are over go.
  void _issue(String key) {
    for (final t in issuedToday) {
      s.quests.add(Quest(
        id: '${t.id}-$key',
        title: t.title,
        kind: QuestKind.daily,
        stat: t.stat,
        target: t.target,
        unit: t.unit,
        xp: t.xp,
        coins: t.coins,
        dayKey: key,
        penalty: 'Momentum Decay if not cleared by 04:00',
      ));
    }
    s.lastDayKey = key;
    // Expired timed quests fail quietly into the log.
    final nowMs = clock.now().millisecondsSinceEpoch;
    for (final q in s.quests.where((q) => !q.completed && q.deadlineAt != null && q.deadlineAt! < nowMs).toList()) {
      s.quests.remove(q);
      event('penalty', 'Quest expired: ${q.title}', stat: q.stat);
    }
  }

  /// Call on launch, on resume and at the day boundary. Judges every HES day that passed since dailies
  /// were last issued, applies Penalty Zone / streaks, and issues today's dailies. Idempotent within a day.
  List<SystemNotice> rollover() {
    final out = <SystemNotice>[];
    final key = today;
    if (s.lastDayKey == key) return out;

    if (s.lastDayKey != null) {
      final prev = s.quests.where((q) => q.kind == QuestKind.daily && q.dayKey == s.lastDayKey).toList();
      final missed = prev.where((q) => !q.completed).toList();
      final gapDays = HesClock.dayStart(key).difference(HesClock.dayStart(s.lastDayKey!)).inDays;
      final skippedWholeDays = max(0, gapDays - 1); // days the phone never opened HES at all
      Pulse.close(s, s.lastDayKey!, prev, skippedWholeDays, clock.now());
      final pulse = Pulse(s.ext, clock.now());
      if (prev.any((q) => q.completed) && pulse.comeback) pulse.endComeback();

      if (missed.isEmpty && prev.isNotEmpty && skippedWholeDays == 0) {
        s.streak++;
        s.bestStreak = max(s.bestStreak, s.streak);
        s.momentum = min(1.0, s.momentum + 0.05);
        out.add(SystemNotice('SYSTEM // STREAK', 'DAY ${s.streak} CLEARED', 'All daily quests completed. Momentum ${(s.momentum * 100).round()}%.', NoticeLevel.gold));
        out.addAll(_streakTitles());
        out.addAll(Progression(this).check());
      } else if (missed.isNotEmpty || skippedWholeDays > 0) {
        final count = missed.length + skippedWholeDays;
        s.streak = 0;
        s.momentum = max(0.7, s.momentum - 0.15);
        event('penalty', 'Missed ${missed.isEmpty ? '$skippedWholeDays day(s)' : '${missed.length} daily quest(s)'}: Momentum Decay → ${(s.momentum * 100).round()}%',
            meta: {'missed': missed.map((q) => q.title).toList(), 'skippedDays': skippedWholeDays});
        if (skippedWholeDays >= 2 && !inPenaltyZone) {
          // Back after days away: one small thing, not a wall of red (founder: "comeback mode").
          pulse.startComeback();
          s.quests.add(Quest(
            id: _id('q-rec'),
            title: 'Comeback: do one small thing from today, any one',
            kind: QuestKind.recovery,
            stat: StatId.DSC,
            xp: 40,
            coins: 15,
            penalty: 'The Leisure Shop opens again when this is done',
            source: 'system',
          ));
          out.add(SystemNotice('SYSTEM // COMEBACK', 'GOOD THAT YOU ARE BACK', '$skippedWholeDays days away. They are gone, today counts. One small thing is enough.', NoticeLevel.gold));
          for (final q in s.quests.where((q) => q.kind == QuestKind.daily && q.dayKey != key).toList()) {
            s.quests.remove(q);
          }
          _issue(key);
          return out;
        }
        if (!inPenaltyZone) {
          final worst = missed.isNotEmpty ? missed.first.stat : StatId.DSC;
          s.quests.add(Quest(
            id: _id('q-rec'),
            title: _recoveryFor(worst),
            kind: QuestKind.recovery,
            stat: worst,
            xp: 30,
            coins: 10,
            penalty: 'Leisure Shop locked and Focus Shield at maximum until cleared',
            source: 'system',
          ));
        }
        out.add(SystemNotice('PENALTY ZONE', 'YOU FAILED $count DAILY QUEST${count == 1 ? '' : 'S'}',
            'Momentum Decay: XP ×${s.momentum.toStringAsFixed(2)}. Clear the Recovery Quest to leave the Penalty Zone.', NoticeLevel.urgent));
      }
      // Old dailies are judged; drop them so the quest board only shows today.
      s.quests.removeWhere((q) => q.kind == QuestKind.daily && q.dayKey != key);
    }

    _issue(key);
    return out;
  }

  static String _recoveryFor(StatId s) => switch (s) {
        StatId.STR => 'Recovery: 50 push-ups + 20 squats',
        StatId.INT => 'Recovery: 25-minute focus sprint, phone face down',
        StatId.VIT => 'Recovery: 20-minute walk + 1L water',
        StatId.CHA => 'Recovery: full skincare routine + posture reset',
        StatId.WIS => 'Recovery: review yesterday\'s spending and write one lesson',
        StatId.DSC => 'Recovery: 30 minutes with no social apps',
      };

  List<SystemNotice> _streakTitles() {
    final out = <SystemNotice>[];
    const milestones = {7: 'Iron Will', 14: 'Relentless', 30: 'Monarch\'s Discipline', 60: 'Unbreakable', 100: 'Sovereign'};
    final t = milestones[s.streak];
    if (t != null && !s.profile.titles.contains(t)) {
      s.profile.titles.add(t);
      if (!s.profile.titlePinned || s.profile.activeTitle.isEmpty) s.profile.activeTitle = t;
      s.ap += 2;
      event('level', 'Hidden title earned: [$t] (+2 AP)');
      out.add(SystemNotice('SYSTEM // TITLE', 'TITLE ACQUIRED: $t', '${s.streak}-day streak. +2 AP.', NoticeLevel.gold));
    }
    return out;
  }

  // ── XP, stats, logs ─────────────────────────────────────────────

  /// Apply XP (scaled by momentum), coins and a stat gain; returns level-up notices.
  List<SystemNotice> gain({required String kind, required String summary, StatId? stat, double statGain = 0, int xp = 0, int coins = 0, Map<String, dynamic>? meta}) {
    final before = level.level;
    final beforeRank = rank;
    final scaled = (xp * s.momentum).round();
    s.xpTotal = max(0, s.xpTotal + scaled);
    s.coins = max(0, s.coins + coins);
    if (stat != null && statGain != 0) {
      final g = statGain.clamp(-dailyStatCap, dailyStatCap);
      s.stats[stat] = max(0, ((s.stats[stat] ?? 10) + g) * 100).round() / 100;
    }
    event(kind, summary, stat: stat, xp: scaled, coins: coins, meta: meta);
    final progression = Progression(this);
    if (const {'log', 'quest', 'meal'}.contains(kind)) progression.count(kind);
    final out = <SystemNotice>[];
    final after = level.level;
    if (after > before) {
      s.ap += (after - before) * 3;
      event('level', 'Level up: $before → $after (+${(after - before) * 3} AP)');
      out.add(SystemNotice('SYSTEM // LEVEL UP', 'LEVEL $after', 'You have leveled up. +${(after - before) * 3} AP to allocate.', NoticeLevel.gold));
    }
    if (rank != beforeRank) {
      event('level', 'Rank changed: $beforeRank → $rank');
      out.add(SystemNotice('SYSTEM // RANK', 'RANK $rank', 'Your overall rank is now $rank.', NoticeLevel.gold));
    }
    out.addAll(progression.check());
    return out;
  }

  /// A free-form activity log ("did 40 push-ups"). Also advances any open quest on the same stat.
  List<SystemNotice> logActivity(String summary, StatId stat, {int xp = 20, int coins = 10, double statGain = 0.25, double amount = 0}) {
    final out = gain(kind: 'log', summary: summary, stat: stat, statGain: statGain, xp: xp, coins: coins);
    for (final sk in s.skills.where((k) => k.stat == stat)) {
      sk.lastPracticedAt = clock.now().millisecondsSinceEpoch;
    }
    // Credit the first matching open daily so logging naturally clears quests.
    final q = s.quests.where((q) => !q.completed && q.stat == stat && q.kind != QuestKind.recovery).firstOrNull;
    if (q != null) out.addAll(progressQuest(q.id, amount > 0 ? amount : q.target));
    return out;
  }

  List<SystemNotice> progressQuest(String id, double amount) {
    final q = s.quests.where((x) => x.id == id).firstOrNull;
    if (q == null || q.completed) return const [];
    q.progress = min(q.target, q.progress + amount);
    if (q.progress >= q.target) return completeQuest(id);
    return const [];
  }

  List<SystemNotice> completeQuest(String id) {
    final q = s.quests.where((x) => x.id == id).firstOrNull;
    if (q == null || q.completed) return const [];
    q.completed = true;
    q.progress = q.target;
    final out = <SystemNotice>[];
    final statGain = switch (q.kind) { QuestKind.boss => 1.5, QuestKind.dungeon => 0.6, _ => 0.4 };
    out.add(SystemNotice(q.kind == QuestKind.recovery ? 'SYSTEM // RECOVERY' : 'SYSTEM', 'QUEST COMPLETED', '${q.title}  +${(q.xp * s.momentum).round()} XP · +${q.coins} Coins',
        NoticeLevel.gold));
    out.addAll(gain(kind: 'quest', summary: 'Quest cleared: ${q.title}', stat: q.stat, statGain: statGain, xp: q.xp, coins: q.coins));
    if (q.kind == QuestKind.recovery && !inPenaltyZone) {
      s.momentum = max(s.momentum, 0.85);
      out.add(const SystemNotice('SYSTEM // RECOVERY', 'PENALTY ZONE LIFTED', 'Leisure Shop unlocked. Momentum restored to 85%.', NoticeLevel.gold));
    }
    if (q.kind == QuestKind.daily) {
      final back = s.quests.where((x) => !x.completed && x.kind == QuestKind.recovery && x.title.startsWith('Comeback:')).firstOrNull;
      if (back != null) out.addAll(completeQuest(back.id));
    }
    if (q.kind == QuestKind.daily && dailiesCleared) {
      Progression(this).count('perfect');
      out.addAll(Progression(this).check());
      out.add(const SystemNotice('SYSTEM', 'ALL DAILY QUESTS CLEARED', 'Focus Shield relaxed for today. Rewards are safe.', NoticeLevel.gold));
    }
    return out;
  }

  Quest addQuest({
    required String title,
    QuestKind kind = QuestKind.side,
    StatId stat = StatId.DSC,
    double target = 1,
    String unit = 'done',
    int? xp,
    int? coins,
    Duration? expiresIn,
    String source = 'user',
    String? note,
  }) {
    final q = Quest(
      id: _id('q'),
      title: title,
      kind: kind,
      stat: stat,
      target: target,
      unit: unit,
      xp: xp ?? switch (kind) { QuestKind.boss => 250, QuestKind.urgent => 60, QuestKind.dungeon => 50, _ => 30 },
      coins: coins ?? switch (kind) { QuestKind.boss => 150, QuestKind.urgent => 30, _ => 15 },
      deadlineAt: expiresIn == null ? null : clock.now().add(expiresIn).millisecondsSinceEpoch,
      source: source,
      note: note,
    );
    s.quests.add(q);
    event('quest', 'New ${kind.name} quest: $title', stat: stat);
    return q;
  }

  void removeQuest(String id) => s.quests.removeWhere((q) => q.id == id);

  // ── Meals ───────────────────────────────────────────────────────

  List<SystemNotice> logMeal(String label, int calories, {int protein = 0, int carbs = 0, int fat = 0, String? photoPath}) {
    s.meals.insert(
        0,
        Meal(
          id: _id('meal'),
          at: clock.now().millisecondsSinceEpoch,
          label: label,
          calories: calories,
          protein: protein,
          carbs: carbs,
          fat: fat,
          photoPath: photoPath,
        ));
    if (s.meals.length > 400) s.meals.removeRange(400, s.meals.length);
    final out = gain(kind: 'meal', summary: 'Meal: $label ($calories kcal, ${protein}g protein)', stat: StatId.VIT, statGain: 0.1, xp: 10, coins: 5);
    final today = mealsToday();
    final pq = s.quests.where((q) => !q.completed && q.id.startsWith('d-protein-')).firstOrNull;
    if (pq != null && today.protein >= s.settings.proteinTarget) out.addAll(completeQuest(pq.id));
    return out;
  }

  ({int calories, int protein, int carbs, int fat}) mealsToday() {
    final key = today;
    var c = 0, p = 0, cb = 0, f = 0;
    for (final m in s.meals) {
      if (HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch(m.at)) != key) continue;
      c += m.calories;
      p += m.protein;
      cb += m.carbs;
      f += m.fat;
    }
    return (calories: c, protein: p, carbs: cb, fat: f);
  }

  // ── AP, shop, skills ────────────────────────────────────────────

  bool allocateAp(StatId stat) {
    if (s.ap <= 0) return false;
    s.ap--;
    s.stats[stat] = (((s.stats[stat] ?? 10) + 1) * 100).round() / 100;
    event('level', 'Allocated 1 AP → ${stat.name}', stat: stat);
    return true;
  }

  /// Returns null on success, or the reason it was refused.
  String? redeem(String itemId) {
    final it = s.shop.where((i) => i.id == itemId).firstOrNull;
    if (it == null) return 'No such item.';
    if (inPenaltyZone && itemId != 'shop-pass') return 'The Leisure Shop is locked while you are in the Penalty Zone.';
    if (s.coins < it.cost) return 'Not enough coins (${s.coins}/${it.cost}).';
    s.coins -= it.cost;
    it.redeemed++;
    event('shop', 'Redeemed: ${it.name}', coins: -it.cost);
    return null;
  }

  /// Spending coins on a Focus Shield pass. Returns null on success.
  String? buyGuardPass(GuardRule r) {
    if (s.coins < r.unlockCost) return 'Not enough coins (${s.coins}/${r.unlockCost}). Clear a quest first.';
    s.coins -= r.unlockCost;
    event('guard', '15-min pass bought for ${r.label}', coins: -r.unlockCost, meta: {'package': r.packageName});
    return null;
  }

  Skill addSkill(String name, StatId stat) {
    final k = Skill(id: _id('sk'), name: name, stat: stat, lastPracticedAt: clock.now().millisecondsSinceEpoch);
    s.skills.add(k);
    event('skill', 'Skill learned: $name', stat: stat);
    return k;
  }

  List<SystemNotice> practiceSkill(String id) {
    final k = s.skills.where((x) => x.id == id).firstOrNull;
    if (k == null) return const [];
    final wasRusty = isRusty(k);
    k.lastPracticedAt = clock.now().millisecondsSinceEpoch;
    k.level++;
    return gain(kind: 'skill', summary: wasRusty ? 'Refresher: [${k.name}] is no longer RUSTY' : 'Practiced ${k.name} (Lv ${k.level})', stat: k.stat, statGain: 0.3, xp: wasRusty ? 25 : 15, coins: 5);
  }

  // ── Guard rules & Pacts ─────────────────────────────────────────

  /// Change a rule. Tightening applies now; loosening a Pact waits [GuardRule.pactCooldownMin] minutes.
  /// Returns a message when the change was deferred.
  String? updateGuardRule(GuardRule r, {int? dailyLimitMin, bool? enabled, GuardMode? mode, bool? pact}) {
    final loosens = (dailyLimitMin != null && dailyLimitMin > r.dailyLimitMin) ||
        (enabled == false && r.enabled) ||
        (mode != null && mode != r.mode && mode != GuardMode.always) ||
        (pact == false && r.pact);
    if (r.pact && loosens) {
      r.loosenRequestedAt = clock.now().millisecondsSinceEpoch;
      r.pendingChange = {
        if (dailyLimitMin != null) 'dailyLimitMin': dailyLimitMin,
        if (enabled != null) 'enabled': enabled,
        if (mode != null) 'mode': mode.name,
        if (pact != null) 'pact': pact,
      };
      event('guard', 'Pact change requested for ${r.label}: waits ${GuardRule.pactCooldownMin} min');
      return 'This is a Pact. The change takes effect in ${GuardRule.pactCooldownMin} minutes if you still want it.';
    }
    if (dailyLimitMin != null) r.dailyLimitMin = dailyLimitMin;
    if (enabled != null) r.enabled = enabled;
    if (mode != null) r.mode = mode;
    if (pact != null) r.pact = pact;
    return null;
  }

  // ── Website shield ──

  static const adultOffCooldown = Duration(hours: 24);

  /// Turning the adult list on is instant; turning it off waits 24 hours (a weak moment passes, the choice stays).
  String? setAdultFilter(bool on) {
    final w = s.settings;
    if (on) {
      final wasPending = w.adultOffRequestedAt != null;
      w.blockAdultSites = true;
      w.adultOffRequestedAt = null;
      if (wasPending) event('guard', 'Held the adult-site shield', stat: StatId.DSC);
      return null;
    }
    if (!w.blockAdultSites) return null;
    w.adultOffRequestedAt ??= clock.now().millisecondsSinceEpoch;
    event('guard', 'Asked to turn the adult-site shield off: waits 24 h');
    return 'The adult-site shield turns off in 24 hours if you still want it. Turn it back on any time to cancel.';
  }

  /// Normalised domain ("https://www.Reddit.com/r/x" → "reddit.com"); null if it is not one.
  static String? siteOf(String raw) {
    var t = raw.trim().toLowerCase();
    t = t.contains('://') ? t.split('://')[1] : t;
    t = t.split('/').first.split('?').first.split(':').first;
    if (t.startsWith('www.')) t = t.substring(4);
    return RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$').hasMatch(t) ? t : null;
  }

  String blockSite(String raw) {
    final d = siteOf(raw);
    if (d == null) return '"$raw" is not a website address.';
    if (s.settings.blockedSites.contains(d)) return '$d is already blocked.';
    s.settings.blockedSites.add(d);
    event('guard', 'Website blocked: $d', stat: StatId.DSC);
    return '$d is blocked in every browser.';
  }

  String unblockSite(String raw) {
    final d = siteOf(raw) ?? raw.trim().toLowerCase();
    if (!s.settings.blockedSites.remove(d)) return '$d was not on your list.';
    event('guard', 'Website unblocked: $d');
    return '$d is unblocked.';
  }

  /// Applies Pact changes whose cooldown has passed. Returns the rules that changed.
  List<GuardRule> settlePacts() {
    final now = clock.now().millisecondsSinceEpoch;
    final out = <GuardRule>[];
    final off = s.settings.adultOffRequestedAt;
    if (off != null && now - off >= adultOffCooldown.inMilliseconds) {
      s.settings
        ..blockAdultSites = false
        ..adultOffRequestedAt = null;
      event('guard', 'Adult-site shield turned off (24 h wait passed)');
    }
    for (final r in s.guardRules) {
      final at = r.loosenRequestedAt;
      if (at == null || r.pendingChange == null) continue;
      if (now - at < GuardRule.pactCooldownMin * 60000) continue;
      final c = r.pendingChange!;
      if (c['dailyLimitMin'] != null) r.dailyLimitMin = (c['dailyLimitMin'] as num).toInt();
      if (c['enabled'] != null) r.enabled = c['enabled'] == true;
      if (c['mode'] != null) r.mode = guardModeFrom(c['mode']);
      if (c['pact'] != null) r.pact = c['pact'] == true;
      r.loosenRequestedAt = null;
      r.pendingChange = null;
      event('guard', 'Pact change applied for ${r.label}');
      out.add(r);
    }
    return out;
  }

  void cancelPactChange(GuardRule r) {
    r.loosenRequestedAt = null;
    r.pendingChange = null;
    event('guard', 'Held the Pact for ${r.label}', xp: 0);
  }

  /// Native guard report: warnings, force-closes and lockouts become events and (for closes) a penalty quest.
  List<SystemNotice> ingestGuardReport(Map<String, dynamic> r) {
    final step = '${r['step'] ?? ''}';
    final label = '${r['label'] ?? r['package'] ?? 'app'}';
    final mins = (r['minutes'] as num?)?.toInt() ?? 0;
    final at = (r['at'] as num?)?.toInt();
    final e = event('guard', switch (step) {
      'notice' => '$label: soft warning at $mins min',
      'voice' => '$label: Jarvis warning at $mins min',
      'debuff' => '$label: debuff overlay at $mins min',
      'close' => '$label: force-closed at $mins min',
      'lockout' => '$label: locked out at $mins min',
      'why_specific' => '$label: opened for something specific',
      'why_break' => '$label: opened for a break',
      'why_bored' => '$label: opened out of boredom, closed again',
      'site_blocked' => 'Website shield: blocked $label in a browser',
      'laptop_closed' => 'Laptop: went to $label there, closed',
      'laptop_ignored' => 'Laptop: reminders ignored',
      _ => '$label: $step',
    }, stat: StatId.DSC, meta: {...r});
    if (at != null) e.at = at;
    if (step == 'close' || step == 'lockout' || step == 'laptop_closed' || step == 'laptop_ignored') {
      s.stats[StatId.DSC] = max(0, ((s.stats[StatId.DSC] ?? 10) - 0.2) * 100).round() / 100;
      final exists = s.quests.any((q) => !q.completed && q.source == 'guard');
      if (!exists) {
        s.quests.add(Quest(
          id: _id('q-guard'),
          title: 'Penalty: 20 push-ups or 15 min of study '
              '${step == 'laptop_ignored' ? 'for ignoring your quests' : step == 'laptop_closed' ? 'for going to the laptop instead' : 'to earn $label back'}',
          kind: QuestKind.recovery,
          stat: StatId.DSC,
          xp: 20,
          coins: 0,
          source: 'guard',
          penalty: step.startsWith('laptop') ? 'The laptop stays locked until this is cleared' : '$label stays locked until cleared or bought out with coins',
        ));
        return [SystemNotice('PENALTY ZONE', '$label SEALED', 'You kept going after the warnings. Clear the penalty quest to earn it back.', NoticeLevel.urgent)];
      }
    }
    return const [];
  }

  // ── Alarms ──────────────────────────────────────────────────────

  HesAlarm addAlarm(int hour, int minute, {List<int> weekdays = const [], String label = 'Wake up', bool? wakeQuest}) {
    final a = HesAlarm(id: _id('alarm'), hour: hour, minute: minute, weekdays: [...weekdays], label: label, wakeQuest: wakeQuest ?? HesAlarm.isWake(label));
    s.alarms.add(a);
    event('alarm', 'Alarm set: ${a.timeLabel} ${a.label}');
    return a;
  }

  /// Called when the person dismisses a ringing alarm. Waking within 5 minutes clears a wake quest.
  /// Alarms made before HES could tell a wake alarm from a reminder all ran the wake quest. Fixed once, by their name.
  int sortOldAlarms() {
    if (s.ext['alarmsSorted'] == true) return 0;
    s.ext['alarmsSorted'] = true;
    final plan = s.ext['plan'], ids = plan is Map && plan['alarmIds'] is List ? {for (final x in plan['alarmIds'] as List) '$x'} : const <String>{};
    var n = 0;
    for (final a in s.alarms) {
      if (a.wakeQuest && !ids.contains(a.id) && !HesAlarm.isWake(a.label)) {
        a.wakeQuest = false;
        n++;
      }
    }
    return n;
  }

  List<SystemNotice> alarmDismissed(String id, {required Duration lateBy}) {
    final a = s.alarms.where((x) => x.id == id).firstOrNull;
    if (a == null) return const [];
    if (a.weekdays.isEmpty) a.enabled = false;
    if (!a.wakeQuest) return const [];
    if (lateBy.inMinutes <= 5) {
      final sleep = s.quests.where((q) => !q.completed && (q.id.startsWith('d-sleep-') || q.id.startsWith('p-wake-'))).firstOrNull;
      final out = gain(kind: 'alarm', summary: 'Woke on time (${a.timeLabel})', stat: StatId.VIT, statGain: 0.2, xp: 20, coins: 10);
      if (sleep != null) out.addAll(completeQuest(sleep.id));
      return out;
    }
    event('penalty', 'Snoozed ${lateBy.inMinutes} min past ${a.timeLabel}', stat: StatId.DSC);
    return [SystemNotice('SYSTEM', 'LATE AWAKENING', 'You rose ${lateBy.inMinutes} minutes late. No wake reward today.', NoticeLevel.urgent)];
  }
}
