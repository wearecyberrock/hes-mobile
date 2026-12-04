export type CoreTheme = 'cyan' | 'violet' | 'amber' | 'graphite';
export type CoreState = 'idle' | 'listening' | 'thinking' | 'speaking';
export type SystemVoicePersonality = 'solo' | 'constellation' | 'jarvis';
export type BrainMode = 'hybrid' | 'assimilis_v2' | 'local_kit' | 'direct_api';

export type StatId = 'VIT' | 'STR' | 'INT' | 'WIS' | 'CHA' | 'DSC';
export type RankGrade = 'E' | 'D' | 'C' | 'B' | 'A' | 'S' | 'SS' | 'SSS' | 'EX' | 'National' | 'Monarch';

export interface ClassProfile {
  mainClass: string;
  mainTier: string;
  subclass: string;
  synergyPassive: {
    name: string;
    description: string;
    bonusStat: StatId;
    bonusPct: number;
  };
  titles: string[];
  activeTitle: string;
}

export interface Quest {
  id: string;
  title: string;
  kind: 'daily' | 'urgent' | 'boss' | 'recovery' | 'dungeon';
  stat: StatId;
  target: number;
  progress: number;
  unit: string;
  xpReward: number;
  coinReward: number;
  completed: boolean;
  deadlineAt?: number;
  penaltyText?: string;
  addonId?: string;
  calendarStart?: string;
}

export interface SkillNode {
  id: string;
  name: string;
  rank: RankGrade;
  stat: StatId;
  level: number;
  maxLevel: number;
  costAp: number;
  unlocked: boolean;
  description: string;
  lastPracticedAt: number;
  rusty: boolean;
}

export interface ShopItem {
  id: string;
  name: string;
  costCoins: number;
  category: 'leisure' | 'recovery' | 'gear' | 'custom';
  description: string;
  redeemedCount: number;
}

export type AddonWidgetKind =
  | 'macro_rings'
  | 'workout_sets'
  | 'checklist'
  | 'counter_bar'
  | 'timer_block'
  | 'restriction_guard'
  | 'camera_log';

export interface AddonWidget {
  id: string;
  kind: AddonWidgetKind;
  title: string;
  config: Record<string, unknown>;
}

export interface HesAddon {
  id: string;
  name: string;
  domain: 'gym' | 'nutrition' | 'study' | 'sleep' | 'looksmax' | 'focus' | 'custom';
  description: string;
  enabled: boolean;
  createdBy: 'system' | 'ai' | 'user';
  privacyTextOnly: boolean;
  statFeeds: { stat: StatId; xpPerAction: number; statGain: number }[];
  widgets: AddonWidget[];
  planNotes: string;
  updatedAt: number;
}

export interface MealLog {
  id: string;
  at: number;
  label: string;
  calories: number;
  protein: number;
  carbs: number;
  fat: number;
  imageDataUrl?: string;
  syncedImage?: boolean;
}

export interface PrivacyVaultEntry {
  id: string;
  at: number;
  kind: 'progress_photo' | 'biometric' | 'journal';
  title: string;
  summary: string;
  imageDataUrl?: string;
}

export interface AppRestrictionRule {
  id: string;
  packageName: string;
  appLabel: string;
  mode: 'block_until_quests' | 'daily_limit' | 'bedtime_lock';
  dailyLimitMin?: number;
  bedtimeStart?: string;
  enabled: boolean;
  unlockCostCoins: number;
}

export interface HesEvent {
  id: string;
  at: number;
  kind: 'log' | 'quest' | 'shop' | 'addon' | 'penalty' | 'skill' | 'vision' | 'phone_action';
  summary: string;
  stat?: StatId;
  xpDelta: number;
  coinDelta: number;
  undone?: boolean;
  synced?: boolean;
  meta?: Record<string, unknown>;
}

export interface BrainConfig {
  mode: BrainMode;
  assimilisUrl: string;
  assimilisUsername: string;
  assimilisPassword: string;
  allowHttpLan: boolean;
  apiBaseUrl: string;
  apiKey: string;
  apiModel: string;
  localModelId: string;
  localModelLoaded: boolean;
  fishAudioApiKey: string;
  fishAudioReferenceId: string;
  fishAudioModel: string;
  geminiApiKey: string;
  geminiLiveModel: string;
  voiceEnabled: boolean;
  voicePersonality: SystemVoicePersonality;
  syncImagesOnWifiOnly: boolean;
}

export interface FogOfWarState {
  dayCount: number;
  streakDays: number;
  monarchOverride: boolean;
}

export interface SystemPopupPayload {
  id: string;
  tag: string;
  title: string;
  body: string;
  severity: 'info' | 'gold' | 'urgent';
  actions?: { label: string; kind: 'primary' | 'danger' | 'ghost'; actionId: string }[];
}

export interface HesRootState {
  userName: string;
  level: number;
  xp: number;
  xpNext: number;
  xpTotal: number;
  ap: number;
  coins: number;
  hp: number;
  mp: number;
  momentumMultiplier: number;
  stats: Record<StatId, number>;
  classProfile: ClassProfile;
  fog: FogOfWarState;
  quests: Quest[];
  skills: SkillNode[];
  shop: ShopItem[];
  addons: HesAddon[];
  meals: MealLog[];
  calorieTarget: number;
  proteinTarget: number;
  carbsTarget: number;
  fatTarget: number;
  vault: PrivacyVaultEntry[];
  restrictions: AppRestrictionRule[];
  events: HesEvent[];
  brain: BrainConfig;
  lastSyncedAt?: number;
}
