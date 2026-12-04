import type {
  HesAddon,
  HesEvent,
  HesRootState,
  Quest,
  RankGrade,
  SkillNode,
  StatId,
  SystemVoicePersonality,
} from '../types/hes';

export const DAY_BOUNDARY_HOUR = 4;
export const RUST_THRESHOLD_MS = 21 * 24 * 60 * 60 * 1000;
export const DAILY_STAT_CAP = 1.2;

const RANK_LADDER: [number, RankGrade][] = [
  [10, 'E'],
  [25, 'D'],
  [40, 'C'],
  [55, 'B'],
  [70, 'A'],
  [85, 'S'],
  [95, 'SS'],
  [100, 'SSS'],
  [115, 'EX'],
  [130, 'National'],
];

export function gradeForValue(v: number): RankGrade {
  for (const [limit, grade] of RANK_LADDER) {
    if (v < limit) return grade;
  }
  return 'Monarch';
}

export function xpToNextLevel(level: number): number {
  return Math.round(100 * Math.pow(Math.max(1, level), 1.45));
}

export function levelFromTotalXp(totalXp: number): { level: number; xp: number; xpNext: number } {
  let level = 1;
  let rem = Math.max(0, Math.floor(totalXp));
  while (rem >= xpToNextLevel(level)) {
    rem -= xpToNextLevel(level);
    level += 1;
  }
  return { level, xp: rem, xpNext: xpToNextLevel(level) };
}

export function hesDayKey(tsMs: number): string {
  const shifted = new Date(tsMs - DAY_BOUNDARY_HOUR * 3600 * 1000);
  const y = shifted.getFullYear();
  const m = String(shifted.getMonth() + 1).padStart(2, '0');
  const d = String(shifted.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export function totalPower(stats: Record<StatId, number>): number {
  const sum = Object.values(stats).reduce((a, b) => a + b, 0);
  return Math.round(sum * 10) / 10;
}

export function overallRank(stats: Record<StatId, number>): RankGrade {
  const vals = Object.values(stats);
  if (!vals.length) return 'E';
  return gradeForValue(vals.reduce((a, b) => a + b, 0) / vals.length);
}

export function computeSkillRust(skills: SkillNode[], now = Date.now()): SkillNode[] {
  return skills.map((s) => ({
    ...s,
    rusty: s.unlocked && now - s.lastPracticedAt >= RUST_THRESHOLD_MS,
  }));
}

export function formatSystemAlert(
  personality: SystemVoicePersonality,
  kind: 'quest_done' | 'level_up' | 'urgent' | 'addon_installed' | 'restriction',
  detail: string
): { tag: string; title: string; body: string } {
  if (personality === 'constellation') {
    switch (kind) {
      case 'quest_done':
        return {
          tag: 'STAR STREAM // SCENARIO CLEAR',
          title: 'CONSTELLATIONS NOD IN APPROVAL',
          body: `[The Constellation 'Architect of Will' sponsors your discipline.] ${detail}`,
        };
      case 'level_up':
        return {
          tag: 'PROBABILITY SHIFT',
          title: 'NEW STORY CHAPTER UNLOCKED',
          body: `Your incarnation has crossed a threshold. ${detail}`,
        };
      case 'urgent':
        return {
          tag: 'SUB-SCENARIO WARNING',
          title: 'PENALTY ZONE IMMINENT',
          body: `[A few constellations watch intently.] ${detail}`,
        };
      case 'addon_installed':
        return {
          tag: 'NEW STIGMA ACQUIRED',
          title: 'SYSTEM MODULE INTEGRATED',
          body: detail,
        };
      case 'restriction':
        return {
          tag: 'DOKKAEBI LOCK',
          title: 'DISTRACTION SEALED',
          body: detail,
        };
    }
  }
  if (personality === 'jarvis') {
    switch (kind) {
      case 'quest_done':
        return { tag: 'ASSIMILIS // TACTICAL', title: 'Objective Complete', body: `Nicely executed, sir. ${detail}` };
      case 'level_up':
        return { tag: 'ASSIMILIS // EVOLUTION', title: 'Baseline Upgraded', body: `New tier confirmed. ${detail}` };
      case 'urgent':
        return { tag: 'ASSIMILIS // ADVISORY', title: 'Priority Window Open', body: detail };
      case 'addon_installed':
        return { tag: 'ASSIMILIS // MODULE', title: 'Custom Plan Active', body: detail };
      case 'restriction':
        return { tag: 'ASSIMILIS // GUARD', title: 'Focus Shield Engaged', body: detail };
    }
  }
  // Solo Leveling cold/clinical default
  switch (kind) {
    case 'quest_done':
      return { tag: 'SYSTEM', title: 'QUEST COMPLETED', body: detail };
    case 'level_up':
      return { tag: 'SYSTEM // LEVEL UP', title: 'YOU HAVE LEVELED UP', body: detail };
    case 'urgent':
      return { tag: 'URGENT QUEST', title: 'PENALTY WARNING', body: detail };
    case 'addon_installed':
      return { tag: 'SYSTEM // EVOLUTION', title: 'NEW ADDON INSTALLED', body: detail };
    case 'restriction':
      return { tag: 'SYSTEM // RESTRICTION', title: 'ACCESS RESTRICTED', body: detail };
  }
}

export function createDefaultAddons(now = Date.now()): HesAddon[] {
  return [
    {
      id: 'addon-gym-hypertrophy',
      name: 'Gym & Calisthenics Split',
      domain: 'gym',
      description: 'AI-adaptive Push / Pull / Legs & bodyweight progression with progressive overload tracking.',
      enabled: true,
      createdBy: 'system',
      privacyTextOnly: false,
      statFeeds: [
        { stat: 'STR', xpPerAction: 25, statGain: 0.35 },
        { stat: 'VIT', xpPerAction: 15, statGain: 0.25 },
      ],
      planNotes: 'Day A: Push + Core · Day B: Pull + Grip · Day C: Legs + Mobility · Rest days count as Mana Regen.',
      updatedAt: now,
      widgets: [
        {
          id: 'w-gym-sets',
          kind: 'workout_sets',
          title: 'TODAY: UPPER PUSH / CALISTHENICS',
          config: {
            exercises: [
              { id: 'ex-1', name: 'Weighted Push-Ups', sets: '4 x 15', done: false },
              { id: 'ex-2', name: 'Incline DB Press', sets: '3 x 10', done: false },
              { id: 'ex-3', name: 'Pike Shoulder Press', sets: '3 x 12', done: false },
              { id: 'ex-4', name: 'Hanging Leg Raises', sets: '3 x 15', done: false },
            ],
          },
        },
      ],
    },
    {
      id: 'addon-nutrition-watch',
      name: 'Calorie & Macro Watch',
      domain: 'nutrition',
      description: 'Camera meal scanner + dynamic calorie/protein budget that rebalances automatically when you snap food.',
      enabled: true,
      createdBy: 'system',
      privacyTextOnly: false,
      statFeeds: [{ stat: 'VIT', xpPerAction: 15, statGain: 0.25 }],
      planNotes: 'Target: 2,400 kcal · 165g Protein · 250g Carbs · 75g Fat. Snap any plate for instant macro math.',
      updatedAt: now,
      widgets: [
        {
          id: 'w-macros',
          kind: 'macro_rings',
          title: 'DAILY FUEL & MACROS',
          config: { showScannerButton: true },
        },
      ],
    },
    {
      id: 'addon-deep-focus',
      name: 'Deep Work Dungeon',
      domain: 'study',
      description: '90-minute focus dungeons with NFC/Quick-Tile launch and automatic UsageStats verification.',
      enabled: true,
      createdBy: 'system',
      privacyTextOnly: false,
      statFeeds: [
        { stat: 'INT', xpPerAction: 30, statGain: 0.4 },
        { stat: 'DSC', xpPerAction: 20, statGain: 0.3 },
      ],
      planNotes: 'Complete two 45m–90m uninterrupted sessions before unlocking leisure coins.',
      updatedAt: now,
      widgets: [
        {
          id: 'w-focus-timer',
          kind: 'timer_block',
          title: 'DEEP FOCUS DUNGEON',
          config: { durationMin: 45, stat: 'INT' },
        },
      ],
    },
    {
      id: 'addon-looksmax-skincare',
      name: 'Presence & Grooming Protocol',
      domain: 'looksmax',
      description: 'AM/PM skincare, hydration, posture, and 30-day encrypted on-device progress checkpoints.',
      enabled: true,
      createdBy: 'system',
      privacyTextOnly: true,
      statFeeds: [{ stat: 'CHA', xpPerAction: 15, statGain: 0.3 }],
      planNotes: 'Privacy vault active: progress photos stay encrypted locally on this phone; only streak metrics sync.',
      updatedAt: now,
      widgets: [
        {
          id: 'w-skin-check',
          kind: 'checklist',
          title: 'DAILY AESTHETIC RITUALS',
          config: {
            items: [
              { id: 'sk-1', label: 'AM Cleanser + SPF 50', done: false },
              { id: 'sk-2', label: '3L Water Hydration', done: false },
              { id: 'sk-3', label: 'Posture & Neck Mobility (10m)', done: false },
              { id: 'sk-4', label: 'PM Cleanser + Moisturizer', done: false },
            ],
          },
        },
      ],
    },
  ];
}

export function createInitialState(): HesRootState {
  const now = Date.now();
  const quests: Quest[] = [
    {
      id: 'q-daily-strength',
      title: 'Hypertrophy / Calisthenics Session',
      kind: 'daily',
      stat: 'STR',
      target: 45,
      progress: 0,
      unit: 'min',
      xpReward: 40,
      coinReward: 25,
      completed: false,
      penaltyText: 'Momentum Decay (-15% XP) until Recovery Quest cleared',
      addonId: 'addon-gym-hypertrophy',
    },
    {
      id: 'q-daily-focus',
      title: 'Deep Work / Study Block',
      kind: 'daily',
      stat: 'INT',
      target: 90,
      progress: 0,
      unit: 'min',
      xpReward: 45,
      coinReward: 30,
      completed: false,
      penaltyText: 'Leisure Shop locked until cleared',
      addonId: 'addon-deep-focus',
    },
    {
      id: 'q-daily-protein',
      title: 'Hit Daily Protein Target',
      kind: 'daily',
      stat: 'VIT',
      target: 165,
      progress: 0,
      unit: 'g',
      xpReward: 30,
      coinReward: 20,
      completed: false,
      addonId: 'addon-nutrition-watch',
    },
    {
      id: 'q-daily-skincare',
      title: 'AM / PM Skincare & Hydration',
      kind: 'daily',
      stat: 'CHA',
      target: 2,
      progress: 0,
      unit: 'check-ins',
      xpReward: 25,
      coinReward: 15,
      completed: false,
      addonId: 'addon-looksmax-skincare',
    },
    {
      id: 'q-boss-checkpoint',
      title: '30-Day Boss Checkpoint: Physique & Portfolio Review',
      kind: 'boss',
      stat: 'DSC',
      target: 1,
      progress: 0,
      unit: 'review',
      xpReward: 250,
      coinReward: 150,
      completed: false,
    },
  ];

  const skills: SkillNode[] = [
    {
      id: 'sk-deep-focus',
      name: 'Deep Focus State',
      rank: 'B',
      stat: 'DSC',
      level: 2,
      maxLevel: 10,
      costAp: 2,
      unlocked: true,
      description: '+10% INT & DSC stat efficiency during uninterrupted 45m+ study dungeons.',
      lastPracticedAt: now - 2 * 86400_000,
      rusty: false,
    },
    {
      id: 'sk-iron-circadian',
      name: 'Iron Circadian',
      rank: 'C',
      stat: 'VIT',
      level: 1,
      maxLevel: 5,
      costAp: 2,
      unlocked: true,
      description: 'Consistent 7.5h sleep & wake discipline resists fatigue debuffs.',
      lastPracticedAt: now - 23 * 86400_000, // Demonstrates [RUSTY] refresher flow!
      rusty: true,
    },
    {
      id: 'sk-anatomical-precision',
      name: 'Systems Precision',
      rank: 'A',
      stat: 'INT',
      level: 1,
      maxLevel: 5,
      costAp: 3,
      unlocked: false,
      description: 'Synergy passive: bridges engineering architecture with creative visual mastery.',
      lastPracticedAt: now,
      rusty: false,
    },
    {
      id: 'sk-monarch-presence',
      name: 'Sovereign Presence',
      rank: 'S',
      stat: 'CHA',
      level: 1,
      maxLevel: 5,
      costAp: 4,
      unlocked: false,
      description: 'Amplifies CHA gains from vocal clarity, grooming streaks, and social reps.',
      lastPracticedAt: now,
      rusty: false,
    },
  ];

  return {
    userName: 'Shakir',
    level: 4,
    xp: 120,
    xpNext: xpToNextLevel(4),
    xpTotal: 1180,
    ap: 5,
    coins: 180,
    hp: 92,
    mp: 84,
    momentumMultiplier: 1.0,
    stats: {
      VIT: 28.4,
      STR: 31.2,
      INT: 44.6,
      WIS: 36.0,
      CHA: 26.8,
      DSC: 33.5,
    },
    classProfile: {
      mainClass: 'Software Architect',
      mainTier: 'Tier II · Systems Builder',
      subclass: 'Calisthenics & Visual Creator',
      synergyPassive: {
        name: 'Kinetic Architecture',
        description: '+8% INT & STR synergy when training and building on the same day.',
        bonusStat: 'INT',
        bonusPct: 8,
      },
      titles: ['Awakened', 'Night Builder', 'Iron Will'],
      activeTitle: 'Awakened',
    },
    fog: {
      dayCount: 1,
      streakDays: 3,
      monarchOverride: true, // All tabs accessible right away; toggleable to progressive Fog of War
    },
    quests,
    skills: computeSkillRust(skills, now),
    shop: [
      {
        id: 'shop-gaming',
        name: '1 Hour Guilt-Free Gaming / Anime',
        costCoins: 120,
        category: 'leisure',
        description: 'Unlocks entertainment apps for 60 minutes without Momentum Decay.',
        redeemedCount: 0,
      },
      {
        id: 'shop-cheat-meal',
        name: 'Reward Cheat Meal',
        costCoins: 400,
        category: 'recovery',
        description: 'Earned caloric refeed without penalty.',
        redeemedCount: 0,
      },
      {
        id: 'shop-override',
        name: '15-Minute App Shield Pass',
        costCoins: 40,
        category: 'leisure',
        description: 'Temporarily pause a PrivateAgent app restriction.',
        redeemedCount: 0,
      },
      {
        id: 'shop-gear',
        name: 'New Equipment / Gear Upgrade',
        costCoins: 1500,
        category: 'gear',
        description: 'Treat yourself to training gear, tech, or wardrobe piece.',
        redeemedCount: 0,
      },
    ],
    addons: createDefaultAddons(now),
    meals: [],
    calorieTarget: 2400,
    proteinTarget: 165,
    carbsTarget: 250,
    fatTarget: 75,
    vault: [],
    restrictions: [
      {
        id: 'rule-ig',
        packageName: 'com.instagram.android',
        appLabel: 'Instagram',
        mode: 'block_until_quests',
        enabled: true,
        unlockCostCoins: 40,
      },
      {
        id: 'rule-tiktok',
        packageName: 'com.zhiliaoapp.musically',
        appLabel: 'TikTok',
        mode: 'daily_limit',
        dailyLimitMin: 20,
        enabled: true,
        unlockCostCoins: 40,
      },
      {
        id: 'rule-yt',
        packageName: 'com.google.android.youtube',
        appLabel: 'YouTube',
        mode: 'bedtime_lock',
        bedtimeStart: '23:00',
        enabled: false,
        unlockCostCoins: 30,
      },
    ],
    events: [
      {
        id: 'ev-init',
        at: now - 3600_000,
        kind: 'log',
        summary: 'HES V3 Standalone Core initialized on Android',
        stat: 'DSC',
        xpDelta: 25,
        coinDelta: 15,
        synced: false,
      },
    ],
    brain: {
      mode: 'hybrid',
      assimilisUrl: 'https://elevedenbot.tech',
      assimilisUsername: '',
      assimilisPassword: '',
      allowHttpLan: false,
      apiBaseUrl: 'https://openrouter.ai/api/v1',
      apiKey: '',
      apiModel: 'openai/gpt-4o-mini',
      localModelId: 'qwen2.5-3b-instruct-q4_k_m.gguf',
      localModelLoaded: false,
      fishAudioApiKey: '',
      fishAudioReferenceId: '',
      fishAudioModel: 's3-pro',
      geminiApiKey: '',
      geminiLiveModel: 'gemini-2.5-flash-native-audio-preview-09-2025',
      voiceEnabled: true,
      voicePersonality: 'solo',
      syncImagesOnWifiOnly: true,
    },
  };
}

export function applyStatAndXp(
  state: HesRootState,
  opts: {
    stat?: StatId;
    statGain?: number;
    xpDelta: number;
    coinDelta: number;
    kind: HesEvent['kind'];
    summary: string;
    meta?: Record<string, unknown>;
  }
): { next: HesRootState; leveledUp: boolean } {
  const scaledXp = Math.round(opts.xpDelta * state.momentumMultiplier);
  const newTotal = Math.max(0, state.xpTotal + scaledXp);
  const lvl = levelFromTotalXp(newTotal);
  const leveledUp = lvl.level > state.level;
  const apGain = leveledUp ? (lvl.level - state.level) * 2 : 0;

  const stats = { ...state.stats };
  if (opts.stat && opts.statGain) {
    const clampedGain = Math.max(-DAILY_STAT_CAP, Math.min(DAILY_STAT_CAP, opts.statGain));
    stats[opts.stat] = Math.max(0, Math.round((stats[opts.stat] + clampedGain) * 100) / 100);
  }

  const event: HesEvent = {
    id: `ev-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
    at: Date.now(),
    kind: opts.kind,
    summary: opts.summary,
    stat: opts.stat,
    xpDelta: scaledXp,
    coinDelta: opts.coinDelta,
    synced: false,
    meta: opts.meta,
  };

  return {
    leveledUp,
    next: {
      ...state,
      level: lvl.level,
      xp: lvl.xp,
      xpNext: lvl.xpNext,
      xpTotal: newTotal,
      ap: state.ap + apGain,
      coins: Math.max(0, state.coins + opts.coinDelta),
      stats,
      events: [event, ...state.events].slice(0, 300),
    },
  };
}

export function allocateAp(state: HesRootState, stat: StatId): HesRootState {
  if (state.ap <= 0) return state;
  return {
    ...state,
    ap: state.ap - 1,
    stats: {
      ...state.stats,
      [stat]: Math.round((state.stats[stat] + 1.0) * 100) / 100,
    },
    events: [
      {
        id: `ev-ap-${Date.now()}`,
        at: Date.now(),
        kind: 'log',
        summary: `Allocated +1 AP → ${stat}`,
        stat,
        xpDelta: 0,
        coinDelta: 0,
        synced: false,
      },
      ...state.events,
    ],
  };
}

export function completeQuest(state: HesRootState, questId: string): { next: HesRootState; leveledUp: boolean } {
  const q = state.quests.find((item) => item.id === questId);
  if (!q || q.completed) return { next: state, leveledUp: false };
  const quests = state.quests.map((item) =>
    item.id === questId ? { ...item, progress: item.target, completed: true } : item
  );
  const { next, leveledUp } = applyStatAndXp(
    { ...state, quests, mp: Math.min(100, state.mp + 8) },
    {
      stat: q.stat,
      statGain: q.kind === 'boss' ? 1.0 : 0.4,
      xpDelta: q.xpReward,
      coinDelta: q.coinReward,
      kind: 'quest',
      summary: `Quest Cleared: ${q.title}`,
    }
  );
  return { next, leveledUp };
}

export function refreshRustySkill(state: HesRootState, skillId: string): HesRootState {
  const now = Date.now();
  const target = state.skills.find((s) => s.id === skillId);
  if (!target) return state;
  const skills = state.skills.map((s) =>
    s.id === skillId ? { ...s, lastPracticedAt: now, rusty: false } : s
  );
  return applyStatAndXp(
    { ...state, skills },
    {
      stat: target.stat,
      statGain: 0.25,
      xpDelta: 20,
      coinDelta: 10,
      kind: 'skill',
      summary: `Refresher Complete: [${target.name}] restored from [RUSTY]`,
    }
  ).next;
}

export function upsertAddon(state: HesRootState, addon: HesAddon): HesRootState {
  const exists = state.addons.some((a) => a.id === addon.id);
  const addons = exists
    ? state.addons.map((a) => (a.id === addon.id ? { ...addon, updatedAt: Date.now() } : a))
    : [{ ...addon, updatedAt: Date.now() }, ...state.addons];
  return {
    ...state,
    addons,
    events: [
      {
        id: `ev-addon-${Date.now()}`,
        at: Date.now(),
        kind: 'addon',
        summary: `${exists ? 'Updated' : 'Installed'} Addon: ${addon.name}`,
        xpDelta: 0,
        coinDelta: 0,
        synced: false,
      },
      ...state.events,
    ],
  };
}

/** Build the graph object expected by the VPS `AssimilisCore.setGraph(...)` canvas. */
export function buildCoreGraph(state: HesRootState) {
  return {
    rings: {
      promises: state.quests.map((q) => ({
        id: `q:${q.id}`,
        label: q.title,
        status: q.completed ? 'done' : q.kind === 'urgent' ? 'urgent' : 'open',
      })),
      brains: [
        { id: 'brain:active', label: state.brain.mode.toUpperCase() },
        { id: 'brain:local', label: state.brain.localModelId },
        ...(state.brain.assimilisUrl ? [{ id: 'brain:vps', label: 'Assimilis V2' }] : []),
      ],
      agents: [
        { id: 'agent:phone', label: 'PrivateAgent Phone Control' },
        { id: 'agent:overlay', label: 'Manhwa System Overlay' },
      ],
      memory: state.events.slice(0, 18).map((e) => ({ id: e.id, label: e.summary })),
      skills: state.skills.map((s) => ({ id: `sk:${s.id}`, label: s.name })),
      tools: state.addons.filter((a) => a.enabled).map((a) => ({ id: `ad:${a.id}`, label: a.name })),
      records: (Object.keys(state.stats) as StatId[]).map((k) => ({
        id: `st:${k}`,
        label: `${k} ${state.stats[k].toFixed(1)}`,
      })),
      canvas: state.meals.slice(0, 8).map((m) => ({ id: `ml:${m.id}`, label: `${m.label} (${m.calories} kcal)` })),
      server: state.restrictions.filter((r) => r.enabled).map((r) => ({ id: `rs:${r.id}`, label: r.appLabel })),
      external: [{ id: 'ext:sync', label: state.lastSyncedAt ? 'Assimilis Synced' : 'Standalone Mode' }],
    },
    links: [
      ...state.addons
        .filter((a) => a.enabled)
        .map((a) => ({ from: `ad:${a.id}`, to: `st:${a.statFeeds[0]?.stat || 'DSC'}` })),
      ...state.quests.slice(0, 5).map((q) => ({ from: `q:${q.id}`, to: `st:${q.stat}` })),
    ],
  };
}
