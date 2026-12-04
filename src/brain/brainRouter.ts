import type {
  AppRestrictionRule,
  HesAddon,
  HesRootState,
  MealLog,
  Quest,
  StatId,
} from '../types/hes';
import { buildAssimilisMarkdown } from '../engine/exporter';
import type { PhoneControlAction } from '../native/hesNative';

export interface BrainActionResult {
  reply: string;
  coreReaction?: string;
  log?: { stat: StatId; statGain: number; xp: number; coins: number; summary: string };
  meal?: Omit<MealLog, 'id' | 'at'>;
  newAddon?: HesAddon;
  newQuest?: Omit<Quest, 'id'>;
  restriction?: Omit<AppRestrictionRule, 'id'>;
  phoneAction?: PhoneControlAction;
  systemPopup?: { tag: string; title: string; body: string; severity: 'info' | 'gold' | 'urgent' };
}

const SYSTEM_PROMPT = `You are the HES (Human Efficiency System) AI Brain running inside the user's standalone Android System.
You adapt to the user's life by creating/editing modular JSON Addons (gym splits, calorie/macro watch, exam sprints, sleep protocols, app restrictions), estimating calories/macros from food photos, and issuing Android phone-control actions when asked.
Respond ONLY with strict JSON matching:
{
  "reply": "Short in-character response",
  "coreReaction": "check" | "!" | "spark" | "?",
  "log": { "stat": "VIT|STR|INT|WIS|CHA|DSC", "statGain": 0.3, "xp": 25, "coins": 15, "summary": "..." },
  "meal": { "label": "...", "calories": 650, "protein": 42, "carbs": 60, "fat": 22 },
  "newAddon": { "id": "addon-...", "name": "...", "domain": "gym|nutrition|study|sleep|looksmax|focus|custom", "description": "...", "enabled": true, "createdBy": "ai", "privacyTextOnly": false, "statFeeds": [{"stat":"STR","xpPerAction":25,"statGain":0.3}], "planNotes": "...", "updatedAt": 0, "widgets": [{"id":"w-1","kind":"checklist","title":"...","config":{"items":[{"id":"i-1","label":"...","done":false}]}}] },
  "newQuest": { "title": "...", "kind": "daily|urgent|boss|recovery|dungeon", "stat": "STR", "target": 1, "progress": 0, "unit": "session", "xpReward": 40, "coinReward": 20, "completed": false },
  "phoneAction": { "action": "launch_app|home|back|click_text|tap|swipe|input_text|dump_tree", "text": "...", "packageName": "..." }
}
Omit fields that do not apply.`;

/** Fast offline / local Model Kit parser so HES remains responsive with zero network. */
export function runLocalHeuristicBrain(prompt: string, imageDataUrl?: string): BrainActionResult {
  const lower = prompt.toLowerCase();

  // 1. Vision food / calorie scan fallback when offline or local model not loaded
  if (imageDataUrl) {
    const looksLikeReceipt = /receipt|spent|cost|money|bill/.test(lower);
    if (looksLikeReceipt) {
      return {
        reply: 'Receipt captured locally. Logged expense review and queued compressed photo for Assimilis sync.',
        coreReaction: 'check',
        log: { stat: 'WIS', statGain: 0.2, xp: 15, coins: 10, summary: `Receipt scan: ${prompt || 'Expense logged'}` },
      };
    }
    return {
      reply:
        'Food scan captured (offline estimate). Review & confirm macros below — connect a Vision API or Assimilis V2 for exact ingredient breakdown.',
      coreReaction: 'spark',
      meal: {
        label: prompt.trim() ? prompt.trim() : 'Scanned Meal Plate',
        calories: 620,
        protein: 42,
        carbs: 58,
        fat: 22,
        imageDataUrl,
      },
      log: { stat: 'VIT', statGain: 0.25, xp: 20, coins: 10, summary: 'Logged meal via Camera Scan' },
    };
  }

  // 2. AI-created custom Addon request ("make an addon", "create a gym plan", "cutting plan", "exam sprint")
  if (/(make|create|build|generate|adapt|new)\s+(an?\s+)?(addon|module|plan|split|tracker|routine|protocol)/.test(lower)) {
    const isGym = /gym|workout|cut|bulk|calisthenics|muscle|lift|leg|push|pull/.test(lower);
    const isDiet = /food|diet|calor|macro|nutrition|meal|cut/.test(lower);
    const isStudy = /exam|study|code|comp|uwi|anki|read/.test(lower);
    const domain = isGym ? 'gym' : isDiet ? 'nutrition' : isStudy ? 'study' : 'custom';
    const stat: StatId = isGym ? 'STR' : isDiet ? 'VIT' : isStudy ? 'INT' : 'DSC';
    const title = isGym
      ? 'Adaptive Hypertrophy & Overload'
      : isDiet
        ? 'Adaptive Calorie Deficit Protocol'
        : isStudy
          ? 'Exam Boss Raid Sprint'
          : 'Custom Evolution Module';

    const addon: HesAddon = {
      id: `addon-ai-${Date.now().toString(36)}`,
      name: title,
      domain,
      description: `AI-generated addon tailored to: "${prompt.trim()}"`,
      enabled: true,
      createdBy: 'ai',
      privacyTextOnly: false,
      statFeeds: [{ stat, xpPerAction: 30, statGain: 0.35 }],
      planNotes: `Generated from your directive: "${prompt.trim()}". Automatically adjusts targets as you log.`,
      updatedAt: Date.now(),
      widgets: [
        isGym
          ? {
              id: `w-${Date.now()}`,
              kind: 'workout_sets',
              title: 'ADAPTIVE SESSION BLOCK',
              config: {
                exercises: [
                  { id: 'e1', name: 'Primary Compound Lift', sets: '4 x 8', done: false },
                  { id: 'e2', name: 'Hypertrophy Accessory', sets: '3 x 12', done: false },
                  { id: 'e3', name: 'Core & Mobility Finisher', sets: '3 x 45s', done: false },
                ],
              },
            }
          : {
              id: `w-${Date.now()}`,
              kind: 'checklist',
              title: 'CUSTOM DIRECTIVES',
              config: {
                items: [
                  { id: 'c1', label: 'Execute Phase 1 Milestone', done: false },
                  { id: 'c2', label: 'Log Verified Evidence (Photo / Timer)', done: false },
                  { id: 'c3', label: 'Evening Debrief & Sync to Assimilis', done: false },
                ],
              },
            },
      ],
    };

    return {
      reply: `Installed new modular addon [${addon.name}] mapped to ${stat}. Your HUD and quests have adapted.`,
      coreReaction: 'spark',
      newAddon: addon,
      systemPopup: {
        tag: 'SYSTEM // ADDON INSTALLED',
        title: addon.name,
        body: addon.planNotes,
        severity: 'gold',
      },
    };
  }

  // 3. Phone restriction / PrivateAgent commands ("lock instagram", "block tiktok", "open youtube")
  const lockMatch = /(lock|block|restrict)\s+([a-z0-9 ]+)/.exec(lower);
  if (lockMatch) {
    const app = lockMatch[2].trim();
    const pkgMap: Record<string, string> = {
      instagram: 'com.instagram.android',
      tiktok: 'com.zhiliaoapp.musically',
      youtube: 'com.google.android.youtube',
      twitter: 'com.twitter.android',
      x: 'com.twitter.android',
      reddit: 'com.reddit.frontpage',
    };
    const pkg = pkgMap[app] || `com.app.${app.replace(/\s+/g, '')}`;
    return {
      reply: `Focus Shield armed for ${app}. Native [ SYSTEM ] overlay will intercept launches until Daily Quests are cleared.`,
      coreReaction: '!',
      restriction: {
        packageName: pkg,
        appLabel: app.charAt(0).toUpperCase() + app.slice(1),
        mode: 'block_until_quests',
        enabled: true,
        unlockCostCoins: 40,
      },
    };
  }

  if (/\b(go home|press home)\b/.test(lower)) {
    return { reply: 'Dispatching Android HOME action.', coreReaction: 'check', phoneAction: { action: 'home' } };
  }
  if (/\b(go back|press back)\b/.test(lower)) {
    return { reply: 'Dispatching Android BACK action.', coreReaction: 'check', phoneAction: { action: 'back' } };
  }

  // 4. Quick calorie / meal text log ("ate chicken and rice 700 cal 50g protein")
  const calMatch = /(\d{2,4})\s*(kcal|cal|calories)/.exec(lower);
  if (calMatch || /\b(ate|meal|breakfast|lunch|dinner|shake|protein)\b/.test(lower)) {
    const kcal = calMatch ? parseInt(calMatch[1], 10) : 450;
    const protMatch = /(\d{1,3})\s*g?\s*protein/.exec(lower);
    const protein = protMatch ? parseInt(protMatch[1], 10) : Math.round((kcal * 0.25) / 4);
    return {
      reply: `Logged meal (${kcal} kcal · ${protein}g protein). Daily calorie watch updated.`,
      coreReaction: 'check',
      meal: {
        label: prompt.trim(),
        calories: kcal,
        protein,
        carbs: Math.round((kcal * 0.45) / 4),
        fat: Math.round((kcal * 0.3) / 9),
      },
      log: { stat: 'VIT', statGain: 0.2, xp: 15, coins: 10, summary: `Meal: ${prompt.trim()}` },
    };
  }

  // 5. General workout / study / skincare / sleep log
  const numMatch = /(\d+(?:\.\d+)?)/.exec(lower);
  const qty = numMatch ? parseFloat(numMatch[1]) : 1;
  let stat: StatId = 'DSC';
  if (/pushup|pullup|squat|gym|lift|run|workout|plank|sore|train/.test(lower)) stat = 'STR';
  else if (/sleep|water|rest|walk|stretch/.test(lower)) stat = 'VIT';
  else if (/study|read|code|anki|class|exam|math|assignment/.test(lower)) stat = 'INT';
  else if (/skin|groom|posture|social|voice|style/.test(lower)) stat = 'CHA';
  else if (/journal|reflect|meditat|plan|budget|money/.test(lower)) stat = 'WIS';

  return {
    reply: `Logged to ${stat}: "${prompt.trim()}". +25 XP, +15 Coins.`,
    coreReaction: 'check',
    log: {
      stat,
      statGain: Math.min(0.6, 0.2 + qty * 0.004),
      xp: 25,
      coins: 15,
      summary: prompt.trim(),
    },
  };
}

/**
 * Calls the configured Model Kit brain (OpenAI-compatible API, Assimilis V2, or Local fallback)
 * with full HES context + optional camera image (multimodal vision).
 */
export async function invokeHesBrain(
  state: HesRootState,
  prompt: string,
  imageDataUrl?: string
): Promise<BrainActionResult> {
  const cfg = state.brain;
  const shouldCallApi =
    (cfg.mode === 'direct_api' || cfg.mode === 'hybrid') && cfg.apiKey.trim().length > 0 && cfg.apiBaseUrl.trim().length > 0;

  if (shouldCallApi) {
    try {
      const contextSummary = buildAssimilisMarkdown(state).slice(0, 2600);
      const userContent: unknown = imageDataUrl
        ? [
            { type: 'text', text: `User state:\n${contextSummary}\n\nDirective: ${prompt || 'Analyze this image (calories/macros if food, workout/notes/receipt otherwise) and log it.'}` },
            { type: 'image_url', image_url: { url: imageDataUrl } },
          ]
        : `User state:\n${contextSummary}\n\nDirective: ${prompt}`;

      const res = await fetch(`${cfg.apiBaseUrl.replace(/\/+$/, '')}/chat/completions`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${cfg.apiKey.trim()}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          model: cfg.apiModel || 'openai/gpt-4o-mini',
          response_format: { type: 'json_object' },
          messages: [
            { role: 'system', content: SYSTEM_PROMPT },
            { role: 'user', content: userContent },
          ],
        }),
      });

      if (res.ok) {
        const data = await res.json();
        const raw = data?.choices?.[0]?.message?.content;
        if (typeof raw === 'string') {
          const parsed = JSON.parse(raw) as BrainActionResult;
          if (parsed && typeof parsed.reply === 'string') {
            if (parsed.meal && imageDataUrl) parsed.meal.imageDataUrl = imageDataUrl;
            return parsed;
          }
        }
      }
    } catch {
      // Gracefully fall back to local brain when offline or API refuses JSON/vision.
    }
  }

  return runLocalHeuristicBrain(prompt, imageDataUrl);
}
