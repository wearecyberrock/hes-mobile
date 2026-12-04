import { Capacitor, registerPlugin } from '@capacitor/core';
import type { AppRestrictionRule } from '../types/hes';

export interface AppUsageEntry {
  packageName: string;
  appLabel: string;
  minutesToday: number;
}

export interface NativePermissionStatus {
  accessibilityEnabled: boolean;
  overlayPermission: boolean;
  usageStatsPermission: boolean;
  notificationsEnabled: boolean;
}

export interface PhoneControlAction {
  action: 'tap' | 'click_text' | 'swipe' | 'input_text' | 'home' | 'back' | 'recents' | 'launch_app' | 'dump_tree';
  x?: number;
  y?: number;
  x2?: number;
  y2?: number;
  text?: string;
  packageName?: string;
}

export interface HesNativePluginInterface {
  getPermissions(): Promise<NativePermissionStatus>;
  openPermissionSettings(opts: {
    kind: 'accessibility' | 'overlay' | 'usage_stats' | 'notifications';
  }): Promise<{ opened: boolean }>;
  showSystemOverlay(opts: {
    tag: string;
    title: string;
    body: string;
    severity: 'info' | 'gold' | 'urgent';
    allowCoinBypass?: boolean;
    coinCost?: number;
  }): Promise<{ shown: boolean }>;
  dismissSystemOverlay(): Promise<{ dismissed: boolean }>;
  syncRestrictionRules(opts: { rules: AppRestrictionRule[]; incompleteQuestCount: number }): Promise<{ active: boolean }>;
  getUsageStats(): Promise<{ apps: AppUsageEntry[]; totalMinutes: number }>;
  executePhoneAction(opts: PhoneControlAction): Promise<{ ok: boolean; detail: string; tree?: string }>;
  startMonitorService(): Promise<{ running: boolean }>;
  stopMonitorService(): Promise<{ running: boolean }>;
  startNativeVoice(): Promise<{ ok: boolean; text: string }>;
  setAudioDucking(opts: { active: boolean }): Promise<{ ducked: boolean }>;
}

const HesNativePlugin = registerPlugin<HesNativePluginInterface>('HesNative');

export const isAndroidNative = () => Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'android';

export const HesNative = {
  async getPermissions(): Promise<NativePermissionStatus> {
    if (!isAndroidNative()) {
      return {
        accessibilityEnabled: false,
        overlayPermission: false,
        usageStatsPermission: false,
        notificationsEnabled: true,
      };
    }
    try {
      return await HesNativePlugin.getPermissions();
    } catch {
      return {
        accessibilityEnabled: false,
        overlayPermission: false,
        usageStatsPermission: false,
        notificationsEnabled: false,
      };
    }
  },

  async openPermissionSettings(kind: 'accessibility' | 'overlay' | 'usage_stats' | 'notifications') {
    if (!isAndroidNative()) return { opened: false };
    return HesNativePlugin.openPermissionSettings({ kind });
  },

  async showSystemOverlay(opts: {
    tag: string;
    title: string;
    body: string;
    severity: 'info' | 'gold' | 'urgent';
    allowCoinBypass?: boolean;
    coinCost?: number;
  }) {
    if (!isAndroidNative()) return { shown: false };
    return HesNativePlugin.showSystemOverlay(opts);
  },

  async dismissSystemOverlay() {
    if (!isAndroidNative()) return { dismissed: false };
    return HesNativePlugin.dismissSystemOverlay();
  },

  async syncRestrictionRules(rules: AppRestrictionRule[], incompleteQuestCount: number) {
    if (!isAndroidNative()) return { active: false };
    try {
      return await HesNativePlugin.syncRestrictionRules({ rules, incompleteQuestCount });
    } catch {
      return { active: false };
    }
  },

  async getUsageStats(): Promise<{ apps: AppUsageEntry[]; totalMinutes: number }> {
    if (!isAndroidNative()) {
      return {
        totalMinutes: 64,
        apps: [
          { packageName: 'com.instagram.android', appLabel: 'Instagram', minutesToday: 24 },
          { packageName: 'com.google.android.youtube', appLabel: 'YouTube', minutesToday: 18 },
          { packageName: 'com.ichi2.anki', appLabel: 'AnkiDroid', minutesToday: 22 },
        ],
      };
    }
    try {
      return await HesNativePlugin.getUsageStats();
    } catch {
      return { apps: [], totalMinutes: 0 };
    }
  },

  async executePhoneAction(action: PhoneControlAction) {
    if (!isAndroidNative()) {
      return { ok: false, detail: 'Phone Accessibility Control runs on Android devices.' };
    }
    return HesNativePlugin.executePhoneAction(action);
  },

  async startMonitorService() {
    if (!isAndroidNative()) return { running: false };
    return HesNativePlugin.startMonitorService();
  },

  async stopMonitorService() {
    if (!isAndroidNative()) return { running: false };
    return HesNativePlugin.stopMonitorService();
  },

  async startNativeVoice(): Promise<{ ok: boolean; text: string }> {
    if (!isAndroidNative()) return { ok: false, text: '' };
    try {
      return await HesNativePlugin.startNativeVoice();
    } catch {
      return { ok: false, text: '' };
    }
  },

  async setAudioDucking(active: boolean) {
    if (!isAndroidNative()) return;
    try {
      await HesNativePlugin.setAudioDucking({ active });
    } catch {
      // Ignore
    }
  },
};
