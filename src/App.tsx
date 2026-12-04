import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Activity,
  Bot,
  Camera,
  CloudUpload,
  Coins,
  Cpu,
  Download,
  Flame,
  Lock,
  Mic,
  Plus,
  Radio,
  RefreshCw,
  Send,
  ShieldAlert,
  ShoppingBag,
  Sparkles,
  Swords,
  Video,
  Volume2,
  Wrench,
} from 'lucide-react';
import { VpsCoreFace, type VpsCoreHandle } from './components/VpsCoreFace';
import { SystemPopup } from './components/SystemPopup';
import { RadarWeb } from './components/RadarWeb';
import { AddonCard } from './components/AddonRenderer';
import {
  allocateAp,
  applyStatAndXp,
  buildCoreGraph,
  completeQuest,
  computeSkillRust,
  createInitialState,
  formatSystemAlert,
  gradeForValue,
  overallRank,
  refreshRustySkill,
  totalPower,
  upsertAddon,
} from './engine/hesEngine';
import { buildAnkiCsv, buildAssimilisMarkdown, buildIcsCalendar, triggerFileDownload } from './engine/exporter';
import { invokeHesBrain } from './brain/brainRouter';
import { buildMorningBriefing, speakSystemLine } from './brain/fishAudio';
import { GeminiLiveSession, normalizeToolStat } from './brain/geminiLive';
import { compressImageFile, shareWithAssimilis } from './sync/assimilisSync';
import { HesNative, isAndroidNative, type AppUsageEntry, type NativePermissionStatus } from './native/hesNative';
import type {
  BrainMode,
  CoreState,
  CoreTheme,
  HesAddon,
  HesRootState,
  StatId,
  SystemPopupPayload,
  SystemVoicePersonality,
} from './types/hes';

const STORAGE_KEY = 'hes_standalone_v3_state';
type TabId = 'status' | 'quests' | 'addons' | 'skills' | 'agent' | 'brain';

function loadSavedState(): HesRootState {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as HesRootState;
      if (parsed && parsed.stats && parsed.quests) {
        return { ...createInitialState(), ...parsed, skills: computeSkillRust(parsed.skills || []) };
      }
    }
  } catch {
    // Fallback to clean initial state
  }
  return createInitialState();
}

export function App() {
  const [state, setState] = useState<HesRootState>(loadSavedState);
  const [tab, setTab] = useState<TabId>('status');
  const [coreState, setCoreState] = useState<CoreState>('idle');
  const [coreTheme, setCoreTheme] = useState<CoreTheme>('cyan');
  const [command, setCommand] = useState('');
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [popup, setPopup] = useState<SystemPopupPayload | null>(null);
  const [addonPrompt, setAddonPrompt] = useState('');
  const [syncMsg, setSyncMsg] = useState<string | null>(null);
  const [perms, setPerms] = useState<NativePermissionStatus | null>(null);
  const [usage, setUsage] = useState<{ apps: AppUsageEntry[]; totalMinutes: number }>({ apps: [], totalMinutes: 0 });
  const [phoneResult, setPhoneResult] = useState<string | null>(null);
  const [pendingCameraHint, setPendingCameraHint] = useState('');

  const coreRef = useRef<VpsCoreHandle | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const vaultInputRef = useRef<HTMLInputElement | null>(null);

  // Persist locally on every change (local-first source of truth)
  useEffect(() => {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
    } catch {
      // Ignore quota errors
    }
  }, [state]);

  // Keep native Android restriction rules synced whenever quests/rules change
  useEffect(() => {
    const openDailies = state.quests.filter((q) => q.kind === 'daily' && !q.completed).length;
    void HesNative.syncRestrictionRules(state.restrictions, openDailies);
  }, [state.restrictions, state.quests]);

  // Refresh Android permissions & UsageStats when entering the Agent tab
  useEffect(() => {
    if (tab !== 'agent') return;
    void HesNative.getPermissions().then(setPerms);
    void HesNative.getUsageStats().then(setUsage);
  }, [tab]);

  const coreGraph = useMemo(() => buildCoreGraph(state), [state]);
  const rank = overallRank(state.stats);
  const power = totalPower(state.stats);
  const openDailies = state.quests.filter((q) => q.kind === 'daily' && !q.completed);
  const todayKcal = state.meals
    .filter((m) => Date.now() - m.at < 24 * 3600_000)
    .reduce((sum, m) => sum + m.calories, 0);

  const fogUnlocked = (minDay: number) => state.fog.monarchOverride || state.fog.dayCount >= minDay;

  const announce = (text: string, cacheKey?: string) => {
    setCoreState('speaking');
    void speakSystemLine(text, state.brain, {
      cacheKey,
      onBeat: (lvl) => coreRef.current?.beat(lvl),
      onEnd: () => setCoreState('idle'),
    });
  };

  const showAlert = (
    kind: 'quest_done' | 'level_up' | 'urgent' | 'addon_installed' | 'restriction',
    detail: string,
    severity: 'info' | 'gold' | 'urgent' = 'info'
  ) => {
    const formatted = formatSystemAlert(state.brain.voicePersonality, kind, detail);
    setPopup({ id: `pop-${Date.now()}`, ...formatted, severity });
    if (severity === 'urgent') {
      setCoreTheme('amber');
      coreRef.current?.react('!');
    } else if (severity === 'gold') {
      setCoreTheme('amber');
      coreRef.current?.react('spark');
      setTimeout(() => setCoreTheme('cyan'), 4500);
    } else {
      coreRef.current?.react('check');
    }
    announce(`${formatted.title}. ${formatted.body}`, kind === 'level_up' ? 'sys-level-up' : undefined);
  };

  const handleBrainDirective = async (text: string, imageDataUrl?: string) => {
    if (!text.trim() && !imageDataUrl) return;
    setBusy(true);
    setCoreState('thinking');
    setToast('Brain analyzing directive...');
    try {
      const result = await invokeHesBrain(state, text, imageDataUrl);
      if (result.coreReaction) coreRef.current?.react(result.coreReaction);

      let nextState = state;
      let leveledUp = false;

      if (result.meal) {
        const meal = {
          ...result.meal,
          id: `ml-${Date.now()}`,
          at: Date.now(),
          syncedImage: false,
        };
        nextState = { ...nextState, meals: [meal, ...nextState.meals].slice(0, 80) };
      }

      if (result.log) {
        const applied = applyStatAndXp(nextState, {
          stat: result.log.stat,
          statGain: result.log.statGain,
          xpDelta: result.log.xp,
          coinDelta: result.log.coins,
          kind: imageDataUrl ? 'vision' : 'log',
          summary: result.log.summary,
        });
        nextState = applied.next;
        leveledUp = applied.leveledUp;
      }

      if (result.newAddon) {
        nextState = upsertAddon(nextState, result.newAddon);
      }

      if (result.newQuest) {
        nextState = {
          ...nextState,
          quests: [{ ...result.newQuest, id: `q-${Date.now()}` }, ...nextState.quests],
        };
      }

      if (result.restriction) {
        nextState = {
          ...nextState,
          restrictions: [
            { ...result.restriction, id: `rule-${Date.now()}` },
            ...nextState.restrictions.filter((r) => r.packageName !== result.restriction!.packageName),
          ],
        };
      }

      setState(nextState);
      setToast(result.reply);

      if (result.phoneAction) {
        const exec = await HesNative.executePhoneAction(result.phoneAction);
        setPhoneResult(exec.detail);
      }

      if (leveledUp) {
        showAlert('level_up', `Reached Level ${nextState.level}! +2 AP awarded.`, 'gold');
      } else if (result.systemPopup) {
        setPopup({ id: `pop-${Date.now()}`, ...result.systemPopup });
        announce(result.reply);
      } else {
        announce(result.reply);
      }
    } catch (err) {
      setToast(err instanceof Error ? err.message : 'Brain error');
      setCoreState('idle');
    } finally {
      setBusy(false);
    }
  };

  const [liveStatus, setLiveStatus] = useState<'off' | 'connecting' | 'live' | 'speaking'>('off');
  const [liveCameraOn, setLiveCameraOn] = useState(false);
  const liveSessionRef = useRef<GeminiLiveSession | null>(null);
  const liveVideoRef = useRef<HTMLVideoElement | null>(null);

  const toggleGeminiLive = async (withCamera: boolean) => {
    if (liveStatus !== 'off') {
      liveSessionRef.current?.stop();
      liveSessionRef.current = null;
      setLiveStatus('off');
      setLiveCameraOn(false);
      setCoreState('idle');
      void HesNative.setAudioDucking(false);
      return;
    }

    const session = new GeminiLiveSession();
    liveSessionRef.current = session;
    setLiveCameraOn(withCamera);
    await HesNative.setAudioDucking(true);

    await session.start(
      state,
      state.brain,
      {
        onStatus: (st, detail) => {
          if (st === 'connecting') {
            setLiveStatus('connecting');
            setCoreState('thinking');
          } else if (st === 'live') {
            setLiveStatus('live');
            setCoreState('listening');
          } else if (st === 'speaking') {
            setLiveStatus('speaking');
            setCoreState('speaking');
          } else {
            setLiveStatus('off');
            setLiveCameraOn(false);
            setCoreState('idle');
            void HesNative.setAudioDucking(false);
          }
          if (detail) setToast(detail);
        },
        onBeat: (lvl) => coreRef.current?.beat(lvl),
        onToolCall: async (name, args) => {
          if (name === 'log_activity') {
            const stat = normalizeToolStat(args.stat);
            const xp = Number(args.xp || 25);
            const summary = String(args.summary || 'Logged via Gemini Live');
            setState((prev) => applyStatAndXp(prev, { stat, statGain: 0.3, xpDelta: xp, coinDelta: 15, kind: 'log', summary }).next);
            coreRef.current?.react('check');
            setToast(`Live logged [${stat}]: ${summary}`);
            return { ok: true, logged: summary };
          }
          if (name === 'log_meal') {
            const calories = Number(args.calories || 500);
            const meal = {
              id: `ml-${Date.now()}`,
              at: Date.now(),
              label: String(args.label || 'Live Camera Meal'),
              calories,
              protein: Number(args.protein || Math.round((calories * 0.25) / 4)),
              carbs: Number(args.carbs || Math.round((calories * 0.45) / 4)),
              fat: Number(args.fat || Math.round((calories * 0.3) / 9)),
            };
            setState((prev) => ({ ...prev, meals: [meal, ...prev.meals].slice(0, 80) }));
            coreRef.current?.react('spark');
            setToast(`Live Meal Logged: ${meal.label} (${meal.calories} kcal, ${meal.protein}g P)`);
            return { ok: true, calories: meal.calories };
          }
          if (name === 'lock_app') {
            const appName = String(args.appName || 'Instagram');
            await handleBrainDirective(`lock ${appName}`);
            return { ok: true, locked: appName };
          }
          return { ok: false };
        },
      },
      { videoElement: liveVideoRef.current, enableCamera: withCamera }
    );
  };

  const handleVoiceCapture = async () => {
    if (isAndroidNative()) {
      setCoreState('listening');
      setToast('[ LISTENING ] Speak your log, meal, or custom plan directive...');
      const nativeRes = await HesNative.startNativeVoice();
      setCoreState('idle');
      if (nativeRes.ok && nativeRes.text.trim()) {
        setCommand(nativeRes.text.trim());
        await handleBrainDirective(nativeRes.text.trim());
        return;
      }
    }

    const SpeechRec =
      (window as unknown as { SpeechRecognition?: new () => unknown; webkitSpeechRecognition?: new () => unknown })
        .SpeechRecognition ||
      (window as unknown as { webkitSpeechRecognition?: new () => unknown }).webkitSpeechRecognition;

    if (!SpeechRec) {
      setToast('Voice capture unavailable — use Gemini Live or type your command below.');
      return;
    }

    const rec = new SpeechRec() as {
      lang: string;
      interimResults: boolean;
      onstart: () => void;
      onend: () => void;
      onerror: () => void;
      onresult: (ev: { results: { [k: number]: { [k: number]: { transcript: string } } } }) => void;
      start: () => void;
    };
    rec.lang = 'en-US';
    rec.interimResults = false;
    rec.onstart = () => {
      setCoreState('listening');
      setToast('[ LISTENING ] Speak your log, meal, or custom plan directive...');
    };
    rec.onend = () => setCoreState('idle');
    rec.onerror = () => {
      setCoreState('idle');
      setToast('Could not capture voice audio.');
    };
    rec.onresult = (ev) => {
      const transcript = ev.results?.[0]?.[0]?.transcript || '';
      if (transcript) {
        setCommand(transcript);
        void handleBrainDirective(transcript);
      }
    };
    rec.start();
  };

  const triggerCameraScan = (hint = '') => {
    setPendingCameraHint(hint);
    fileInputRef.current?.click();
  };

  const handleCameraFile = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    setToast('Compressing image for Vision Brain...');
    try {
      const dataUrl = await compressImageFile(file, 1024, 0.78);
      await handleBrainDirective(pendingCameraHint || command || 'Analyze this photo and estimate calories if food.', dataUrl);
      setPendingCameraHint('');
    } catch {
      setToast('Could not process photo.');
    }
  };

  const handleVaultPhoto = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    const dataUrl = await compressImageFile(file, 900, 0.75);
    setState((prev) => ({
      ...prev,
      vault: [
        {
          id: `v-${Date.now()}`,
          at: Date.now(),
          kind: 'progress_photo',
          title: `30-Day Boss Checkpoint (${new Date().toISOString().slice(0, 10)})`,
          summary: 'Encrypted on-device progress snapshot. Never synced as image.',
          imageDataUrl: dataUrl,
        },
        ...prev.vault,
      ],
    }));
    setToast('Saved locally to On-Device Privacy Vault.');
  };

  const handleShareWithAssimilis = async () => {
    setSyncMsg('Syncing JSON + Markdown + compressed images to Assimilis...');
    const res = await shareWithAssimilis(state, state.brain, { includeImages: true });
    setSyncMsg(res.detail);
    if (res.ok) {
      setState((prev) => ({
        ...prev,
        lastSyncedAt: Date.now(),
        meals: prev.meals.map((m) => (res.syncedImageIds.includes(m.id) ? { ...m, syncedImage: true } : m)),
        events: prev.events.map((ev) => ({ ...ev, synced: true })),
      }));
      coreRef.current?.react('check');
    }
  };

  const handleTestNativeOverlay = async () => {
    const payload = {
      tag: 'URGENT QUEST // FOCUS SHIELD',
      title: 'DISTRACTION INTERCEPTED',
      body: `You have ${openDailies.length} Daily Quests incomplete. Complete them or spend 40 System Coins for a 15m override.`,
      severity: 'urgent' as const,
      allowCoinBypass: true,
      coinCost: 40,
    };
    const nativeRes = await HesNative.showSystemOverlay(payload);
    if (!nativeRes.shown) {
      // Web preview fallback: show identical Manhwa modal in-app
      setPopup({
        id: `pop-${Date.now()}`,
        tag: payload.tag,
        title: payload.title,
        body: payload.body,
        severity: 'urgent',
        actions: [
          { label: 'GO TO QUESTS', kind: 'primary', actionId: 'goto_quests' },
          { label: 'SPEND 40 COINS', kind: 'danger', actionId: 'spend_override' },
        ],
      });
    }
  };

  const navItems: { id: TabId; label: string; icon: typeof Activity; locked?: boolean }[] = [
    { id: 'status', label: 'Status', icon: Activity },
    { id: 'quests', label: 'Quests', icon: Swords },
    { id: 'addons', label: 'Addons', icon: Wrench },
    { id: 'skills', label: 'Shop', icon: ShoppingBag, locked: !fogUnlocked(7) },
    { id: 'agent', label: 'Agent', icon: Bot },
    { id: 'brain', label: 'Brain', icon: Cpu },
  ];

  return (
    <div className="sys-backdrop relative min-h-screen pb-28 text-slate-100">
      <div className="sys-scanlines fixed inset-0 z-0" />

      {/* Hidden inputs for Camera Vision & On-Device Privacy Vault */}
      <input
        ref={fileInputRef}
        type="file"
        accept="image/*"
        capture="environment"
        className="hidden"
        onChange={handleCameraFile}
      />
      <input
        ref={vaultInputRef}
        type="file"
        accept="image/*"
        capture="user"
        className="hidden"
        onChange={handleVaultPhoto}
      />

      {/* Top Manhwa System Header */}
      <header className="sticky top-0 z-30 border-b border-cyan-400/20 bg-[#060912]/90 px-4 py-3 backdrop-blur-md">
        <div className="mx-auto flex max-w-2xl items-center justify-between">
          <div>
            <div className="font-display sys-glow-text text-base font-extrabold tracking-[0.22em] text-cyan-200">
              [ HES ]
            </div>
            <div className="font-mono-num text-[10px] tracking-[0.18em] text-cyan-400/75 uppercase">
              LVL {state.level} · RANK {rank} · {state.classProfile.mainClass}
            </div>
          </div>

          <div className="flex items-center gap-2">
            <div className="font-mono-num flex items-center gap-1 border border-amber-400/40 bg-amber-500/10 px-2 py-1 text-[11px] font-bold text-amber-200">
              <Coins className="h-3.5 w-3.5 text-amber-300" />
              {state.coins}
            </div>
            <button
              onClick={() => {
                const line = buildMorningBriefing(
                  state.userName,
                  state.level,
                  openDailies.map((q) => q.title),
                  state.calorieTarget - todayKcal
                );
                setToast(line);
                announce(line);
              }}
              title="Play Jarvis Morning Briefing"
              className="border border-cyan-400/40 bg-cyan-500/15 p-1.5 text-cyan-200 hover:bg-cyan-500/25"
            >
              <Volume2 className="h-4 w-4" />
            </button>
          </div>
        </div>

        {/* Navigation Chips */}
        <nav className="no-scrollbar mx-auto mt-2.5 flex max-w-2xl gap-1.5 overflow-x-auto">
          {navItems.map((item) => {
            const Icon = item.icon;
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                disabled={item.locked}
                onClick={() => setTab(item.id)}
                className={`font-mono-num flex shrink-0 items-center gap-1.5 border px-3 py-1.5 text-[11px] font-bold tracking-wider uppercase transition ${
                  item.locked
                    ? 'cursor-not-allowed border-slate-800 text-slate-600'
                    : active
                      ? 'border-cyan-300 bg-cyan-400/20 text-white shadow-[0_0_12px_rgba(94,231,255,0.28)]'
                      : 'border-slate-800 bg-slate-950/60 text-slate-400 hover:border-cyan-400/40 hover:text-cyan-200'
                }`}
              >
                {item.locked ? <Lock className="h-3 w-3" /> : <Icon className="h-3.5 w-3.5" />}
                {item.label}
              </button>
            );
          })}
        </nav>
      </header>

      {/* Main Content */}
      <main className="relative z-10 mx-auto max-w-2xl space-y-4 px-3.5 pt-4">
        {toast && (
          <div className="sys-panel flex items-start justify-between gap-3 px-3.5 py-2.5">
            <p className="font-mono-num text-[11px] leading-relaxed text-cyan-200">[SYSTEM] {toast}</p>
            <button onClick={() => setToast(null)} className="font-mono-num text-[10px] text-slate-400">
              ✕
            </button>
          </div>
        )}

        {/* ═══════════════ TAB 1: STATUS + VPS CORE FACE ═══════════════ */}
        {tab === 'status' && (
          <>
            <VpsCoreFace
              ref={coreRef}
              graph={coreGraph}
              coreState={coreState}
              theme={coreTheme}
              height={235}
              statusLabel={liveStatus !== 'off' ? `GEMINI LIVE · ${liveStatus.toUpperCase()}` : `${state.brain.mode.toUpperCase()} · ${openDailies.length} OPEN`}
            />

            {/* Real-Time Gemini Live Voice + Live Camera Controls */}
            <div className="grid grid-cols-2 gap-2">
              <button
                onClick={() => void toggleGeminiLive(false)}
                className={`font-mono-num flex items-center justify-center gap-1.5 border py-2 text-[11px] font-bold uppercase transition ${
                  liveStatus !== 'off' && !liveCameraOn
                    ? 'border-red-400 bg-red-500/25 text-red-100'
                    : 'border-cyan-400/60 bg-cyan-500/15 text-cyan-100 hover:bg-cyan-500/25'
                }`}
              >
                <Radio className="h-3.5 w-3.5" />
                {liveStatus !== 'off' && !liveCameraOn ? 'End Live Voice' : 'Live Voice (<1s)'}
              </button>
              <button
                onClick={() => void toggleGeminiLive(true)}
                className={`font-mono-num flex items-center justify-center gap-1.5 border py-2 text-[11px] font-bold uppercase transition ${
                  liveStatus !== 'off' && liveCameraOn
                    ? 'border-red-400 bg-red-500/25 text-red-100'
                    : 'border-violet-400/60 bg-violet-500/15 text-violet-100 hover:bg-violet-500/25'
                }`}
              >
                <Video className="h-3.5 w-3.5" />
                {liveStatus !== 'off' && liveCameraOn ? 'End Live Vision' : 'Live Camera + Voice'}
              </button>
            </div>

            {liveCameraOn && (
              <div className="sys-panel overflow-hidden p-1.5">
                <video ref={liveVideoRef} autoPlay playsInline muted className="h-44 w-full object-cover" />
              </div>
            )}

            {/* Theme quick switches */}
            <div className="flex items-center justify-between gap-2">
              <span className="font-mono-num text-[10px] tracking-[0.16em] text-slate-400 uppercase">CORE AURA</span>
              <div className="flex gap-1.5">
                {(['cyan', 'violet', 'amber', 'graphite'] as CoreTheme[]).map((t) => (
                  <button
                    key={t}
                    onClick={() => setCoreTheme(t)}
                    className={`font-mono-num border px-2 py-0.5 text-[10px] uppercase ${
                      coreTheme === t
                        ? 'border-cyan-300 bg-cyan-400/20 text-white'
                        : 'border-slate-800 text-slate-400'
                    }`}
                  >
                    {t}
                  </button>
                ))}
              </div>
            </div>

            {/* Solo Leveling Status Window */}
            <section className="sys-panel p-4">
              <div className="flex items-start justify-between gap-4">
                <div>
                  <div className="font-mono-num text-[10px] tracking-[0.2em] text-cyan-300/80 uppercase">
                    [ STATUS WINDOW ]
                  </div>
                  <div className="mt-1 flex items-baseline gap-2">
                    <span className="font-display text-3xl font-extrabold text-white">{state.level}</span>
                    <span className="font-mono-num text-xs text-cyan-300">LVL</span>
                    <span className="font-mono-num text-xs text-violet-300">[{state.classProfile.activeTitle}]</span>
                  </div>
                  <div className="mt-1 text-xs text-slate-300">
                    <strong>{state.classProfile.mainClass}</strong> · {state.classProfile.mainTier}
                  </div>
                  <div className="text-[11px] text-slate-400">Subclass: {state.classProfile.subclass}</div>
                </div>

                <div className="text-right">
                  <div className="font-display inline-flex h-14 w-14 items-center justify-center border-2 border-cyan-300 bg-cyan-500/15 text-xl font-extrabold text-cyan-200 shadow-[0_0_20px_rgba(94,231,255,0.35)]">
                    {rank}
                  </div>
                  <div className="font-mono-num mt-1.5 text-[10px] text-slate-300">PWR {power}</div>
                </div>
              </div>

              {/* HP / MP / XP Bars */}
              <div className="mt-4 space-y-2">
                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <div className="font-mono-num mb-1 flex justify-between text-[10px]">
                      <span className="text-emerald-300">HP (ENERGY)</span>
                      <span>{state.hp}%</span>
                    </div>
                    <div className="h-1.5 bg-slate-800">
                      <div className="h-full bg-emerald-400" style={{ width: `${state.hp}%` }} />
                    </div>
                  </div>
                  <div>
                    <div className="font-mono-num mb-1 flex justify-between text-[10px]">
                      <span className="text-cyan-300">MP (FOCUS)</span>
                      <span>{state.mp}%</span>
                    </div>
                    <div className="h-1.5 bg-slate-800">
                      <div className="h-full bg-cyan-400" style={{ width: `${state.mp}%` }} />
                    </div>
                  </div>
                </div>

                <div>
                  <div className="font-mono-num mb-1 flex justify-between text-[10px]">
                    <span className="text-violet-300">EXP TO NEXT LEVEL</span>
                    <span>
                      {state.xp} / {state.xpNext} (x{state.momentumMultiplier.toFixed(2)})
                    </span>
                  </div>
                  <div className="h-2 bg-slate-800">
                    <div
                      className="h-full bg-gradient-to-r from-cyan-400 via-violet-400 to-fuchsia-400"
                      style={{ width: `${Math.min(100, (state.xp / Math.max(1, state.xpNext)) * 100)}%` }}
                    />
                  </div>
                </div>
              </div>

              {/* Synergy Passive Callout */}
              <div className="mt-3.5 border border-amber-400/30 bg-amber-500/10 px-3 py-2">
                <div className="font-mono-num text-[10px] font-bold text-amber-300 uppercase">
                  SYNERGY PASSIVE · {state.classProfile.synergyPassive.name}
                </div>
                <div className="text-[11px] text-amber-100/90">{state.classProfile.synergyPassive.description}</div>
              </div>
            </section>

            {/* Core Stat Allocation Grid + Radar */}
            <section className="sys-panel p-4">
              <div className="mb-2 flex items-center justify-between">
                <span className="font-mono-num text-[11px] font-bold tracking-[0.18em] text-cyan-300 uppercase">
                  [ ATTRIBUTES ]
                </span>
                <span className="font-mono-num text-xs font-bold text-amber-300">
                  AVAILABLE AP: {state.ap}
                </span>
              </div>

              <RadarWeb stats={state.stats} />

              <div className="mt-3 grid grid-cols-2 gap-2">
                {(Object.keys(state.stats) as StatId[]).map((key) => {
                  const val = state.stats[key];
                  return (
                    <div
                      key={key}
                      className="flex items-center justify-between border border-slate-800 bg-slate-950/70 px-3 py-2"
                    >
                      <div>
                        <div className="font-mono-num text-[10px] text-slate-400">{key}</div>
                        <div className="font-mono-num text-sm font-bold text-white">
                          {val.toFixed(1)}{' '}
                          <span className="text-[11px] text-cyan-300">[{gradeForValue(val)}]</span>
                        </div>
                      </div>
                      <button
                        disabled={state.ap <= 0}
                        onClick={() => {
                          setState((prev) => allocateAp(prev, key));
                          coreRef.current?.react('spark');
                        }}
                        className="font-mono-num flex h-7 w-7 items-center justify-center border border-cyan-400/60 bg-cyan-500/15 text-xs font-bold text-cyan-200 disabled:opacity-25"
                      >
                        <Plus className="h-3.5 w-3.5" />
                      </button>
                    </div>
                  );
                })}
              </div>
            </section>
          </>
        )}

        {/* ═══════════════ TAB 2: QUESTS & DUNGEONS ═══════════════ */}
        {tab === 'quests' && (
          <section className="space-y-3">
            <div className="flex items-center justify-between">
              <h2 className="font-display text-sm font-bold tracking-[0.18em] text-cyan-300 uppercase">
                [ QUEST BOARD &amp; DUNGEONS ]
              </h2>
              <button
                onClick={() => triggerFileDownload('hes-dungeons.ics', buildIcsCalendar(state), 'text/calendar')}
                className="font-mono-num flex items-center gap-1 border border-cyan-400/40 bg-cyan-500/10 px-2.5 py-1 text-[10px] text-cyan-200 uppercase"
              >
                <Download className="h-3 w-3" /> Export .ICS
              </button>
            </div>

            {state.quests.map((q) => (
              <div
                key={q.id}
                className={`sys-panel p-4 ${
                  q.kind === 'urgent' ? 'sys-panel-urgent' : q.kind === 'boss' ? 'sys-panel-gold' : ''
                }`}
              >
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <span className="font-mono-num text-[10px] tracking-widest text-cyan-300 uppercase">
                      [{q.kind}] · {q.stat} · +{q.xpReward} XP / +{q.coinReward} COINS
                    </span>
                    <h3 className={`mt-0.5 text-sm font-bold ${q.completed ? 'text-emerald-300 line-through' : 'text-white'}`}>
                      {q.title}
                    </h3>
                    {q.penaltyText && !q.completed && (
                      <p className="mt-1 text-[11px] text-red-300/90">Penalty: {q.penaltyText}</p>
                    )}
                  </div>

                  <button
                    disabled={q.completed}
                    onClick={() => {
                      const res = completeQuest(state, q.id);
                      setState(res.next);
                      if (res.leveledUp) {
                        showAlert('level_up', `You reached Level ${res.next.level}!`, 'gold');
                      } else {
                        showAlert('quest_done', `${q.title} (+${q.xpReward} XP, +${q.coinReward} Coins).`, 'info');
                      }
                    }}
                    className={`font-mono-num shrink-0 border px-3 py-1.5 text-[11px] font-bold uppercase ${
                      q.completed
                        ? 'border-emerald-500/40 bg-emerald-500/15 text-emerald-300'
                        : 'border-cyan-300 bg-cyan-500/20 text-cyan-100 hover:bg-cyan-500/35'
                    }`}
                  >
                    {q.completed ? 'CLEARED' : 'COMPLETE'}
                  </button>
                </div>

                <div className="mt-2.5 h-1.5 w-full bg-slate-800">
                  <div
                    className={`h-full ${q.completed ? 'bg-emerald-400' : 'bg-cyan-400'}`}
                    style={{ width: `${Math.min(100, (q.progress / Math.max(1, q.target)) * 100)}%` }}
                  />
                </div>
              </div>
            ))}
          </section>
        )}

        {/* ═══════════════ TAB 3: AI-EDITABLE MODULAR ADDONS ═══════════════ */}
        {tab === 'addons' && (
          <section className="space-y-3">
            <div className="sys-panel sys-panel-gold p-4">
              <div className="font-mono-num mb-1 flex items-center gap-1.5 text-[10px] font-bold tracking-[0.18em] text-amber-300 uppercase">
                <Sparkles className="h-3.5 w-3.5" /> [ AI ADDON FORGE ]
              </div>
              <p className="mb-2.5 text-xs text-slate-300">
                Describe any new goal (e.g., &ldquo;Create a 60-day cutting &amp; hypertrophy plan&rdquo; or &ldquo;Build an exam sprint addon&rdquo;). The AI Brain generates and mounts a modular addon live.
              </p>
              <div className="flex gap-2">
                <input
                  value={addonPrompt}
                  onChange={(e) => setAddonPrompt(e.target.value)}
                  placeholder="Create a custom addon or modify a plan..."
                  className="flex-1 border border-amber-400/40 bg-slate-950/80 px-3 py-2 text-xs text-white placeholder:text-slate-500 focus:border-amber-300 focus:outline-none"
                />
                <button
                  disabled={busy || !addonPrompt.trim()}
                  onClick={() => {
                    const p = addonPrompt.trim();
                    setAddonPrompt('');
                    void handleBrainDirective(`create an addon: ${p}`);
                  }}
                  className="font-mono-num border border-amber-300 bg-amber-400/20 px-3 py-2 text-[11px] font-bold text-amber-100 uppercase disabled:opacity-40"
                >
                  Forge
                </button>
              </div>
            </div>

            {state.addons.map((addon) => (
              <AddonCard
                key={addon.id}
                addon={addon}
                state={state}
                onUpdateAddon={(updated: HesAddon) => setState((prev) => upsertAddon(prev, updated))}
                onLogAction={(stat, summary, xp, statGain) => {
                  const res = applyStatAndXp(state, { stat, statGain, xpDelta: xp, coinDelta: 10, kind: 'log', summary });
                  setState(res.next);
                  setToast(`${summary} (+${xp} XP)`);
                  coreRef.current?.react('check');
                  if (res.leveledUp) showAlert('level_up', `Reached Level ${res.next.level}!`, 'gold');
                }}
                onOpenCamera={(hint) => triggerCameraScan(hint)}
              />
            ))}

            {/* Recent Meal / Vision Logs */}
            {state.meals.length > 0 && (
              <div className="sys-panel p-4">
                <div className="font-mono-num mb-2 text-[10px] tracking-[0.18em] text-cyan-300 uppercase">
                  [ RECENT VISION &amp; MEAL LOGS ]
                </div>
                <div className="space-y-2">
                  {state.meals.slice(0, 6).map((m) => (
                    <div key={m.id} className="flex items-center gap-3 border border-slate-800 bg-slate-950/70 p-2">
                      {m.imageDataUrl && (
                        <img src={m.imageDataUrl} alt={m.label} className="h-12 w-12 shrink-0 object-cover border border-cyan-400/30" />
                      )}
                      <div className="min-w-0 flex-1">
                        <div className="truncate text-xs font-bold text-white">{m.label}</div>
                        <div className="font-mono-num text-[10px] text-cyan-300">
                          {m.calories} kcal · {m.protein}g P · {m.carbs}g C · {m.fat}g F
                        </div>
                      </div>
                    </div>
                  ))}
                </div>
              </div>
            )}
          </section>
        )}

        {/* ═══════════════ TAB 4: SKILLS (RUST), SYSTEM SHOP & PRIVACY VAULT ═══════════════ */}
        {tab === 'skills' && (
          <section className="space-y-4">
            <div className="sys-panel p-4">
              <div className="font-mono-num mb-2 text-[11px] font-bold tracking-[0.18em] text-cyan-300 uppercase">
                [ SKILL TREE &amp; RUST MECHANICS ]
              </div>
              <div className="space-y-2">
                {state.skills.map((sk) => (
                  <div
                    key={sk.id}
                    className={`border p-3 ${
                      sk.rusty
                        ? 'border-amber-400/60 bg-amber-500/10'
                        : sk.unlocked
                          ? 'border-cyan-400/30 bg-slate-950/70'
                          : 'border-slate-800 bg-slate-950/40 opacity-80'
                    }`}
                  >
                    <div className="flex items-center justify-between gap-2">
                      <div>
                        <span className="font-mono-num text-[10px] text-cyan-300">
                          RANK {sk.rank} · {sk.stat} · LVL {sk.level}/{sk.maxLevel}
                        </span>
                        <div className="flex items-center gap-2">
                          <span className="text-sm font-bold text-white">{sk.name}</span>
                          {sk.rusty && (
                            <span className="font-mono-num border border-amber-400 bg-amber-500/20 px-1.5 py-0.5 text-[9px] font-bold text-amber-200">
                              [RUSTY]
                            </span>
                          )}
                        </div>
                        <p className="mt-0.5 text-xs text-slate-300">{sk.description}</p>
                      </div>

                      {sk.rusty ? (
                        <button
                          onClick={() => {
                            setState((prev) => refreshRustySkill(prev, sk.id));
                            setToast(`Cleared [RUSTY] status on ${sk.name}!`);
                          }}
                          className="font-mono-num shrink-0 border border-amber-300 bg-amber-400/20 px-2.5 py-1.5 text-[10px] font-bold text-amber-100 uppercase"
                        >
                          15m Refresh
                        </button>
                      ) : !sk.unlocked ? (
                        <button
                          disabled={state.ap < sk.costAp}
                          onClick={() => {
                            setState((prev) => ({
                              ...prev,
                              ap: prev.ap - sk.costAp,
                              skills: prev.skills.map((s) =>
                                s.id === sk.id ? { ...s, unlocked: true, lastPracticedAt: Date.now() } : s
                              ),
                            }));
                            setToast(`Unlocked skill [${sk.name}]!`);
                          }}
                          className="font-mono-num shrink-0 border border-violet-400 bg-violet-500/20 px-2.5 py-1.5 text-[10px] font-bold text-violet-100 uppercase disabled:opacity-30"
                        >
                          Unlock ({sk.costAp} AP)
                        </button>
                      ) : null}
                    </div>
                  </div>
                ))}
              </div>
            </div>

            {/* System Shop */}
            <div className="sys-panel sys-panel-gold p-4">
              <div className="mb-2 flex items-center justify-between">
                <span className="font-mono-num text-[11px] font-bold tracking-[0.18em] text-amber-300 uppercase">
                  [ SYSTEM SHOP // GUILT-FREE REWARDS ]
                </span>
                <span className="font-mono-num text-xs font-bold text-amber-200">{state.coins} COINS</span>
              </div>
              <div className="space-y-2">
                {state.shop.map((item) => (
                  <div key={item.id} className="flex items-center justify-between gap-2 border border-slate-800 bg-slate-950/70 p-3">
                    <div>
                      <div className="text-xs font-bold text-white">{item.name}</div>
                      <div className="text-[11px] text-slate-400">{item.description}</div>
                    </div>
                    <button
                      disabled={state.coins < item.costCoins}
                      onClick={() => {
                        setState((prev) => ({
                          ...prev,
                          coins: prev.coins - item.costCoins,
                          shop: prev.shop.map((s) =>
                            s.id === item.id ? { ...s, redeemedCount: s.redeemedCount + 1 } : s
                          ),
                          events: [
                            {
                              id: `ev-shop-${Date.now()}`,
                              at: Date.now(),
                              kind: 'shop',
                              summary: `Redeemed: ${item.name} (-${item.costCoins} Coins)`,
                              xpDelta: 0,
                              coinDelta: -item.costCoins,
                            },
                            ...prev.events,
                          ],
                        }));
                        setToast(`Redeemed [${item.name}] — enjoy guilt-free!`);
                      }}
                      className="font-mono-num shrink-0 border border-amber-400/70 bg-amber-500/20 px-2.5 py-1.5 text-[10px] font-bold text-amber-100 disabled:opacity-30"
                    >
                      {item.costCoins} C
                    </button>
                  </div>
                ))}
              </div>
            </div>

            {/* On-Device Privacy Vault */}
            <div className="sys-panel sys-panel-violet p-4">
              <div className="mb-2 flex items-center justify-between">
                <span className="font-mono-num text-[11px] font-bold tracking-[0.18em] text-violet-300 uppercase">
                  [ ON-DEVICE PRIVACY VAULT ]
                </span>
                <button
                  onClick={() => vaultInputRef.current?.click()}
                  className="font-mono-num border border-violet-400/60 bg-violet-500/20 px-2.5 py-1 text-[10px] text-violet-100 uppercase"
                >
                  + Progress Photo
                </button>
              </div>
              <p className="mb-2 text-[11px] text-slate-400">
                30-Day Boss Checkpoints &amp; biometrics stay strictly on this phone — never uploaded as images to cloud AI.
              </p>
              {state.vault.length === 0 ? (
                <div className="font-mono-num py-3 text-center text-[11px] text-slate-500">No private snapshots yet.</div>
              ) : (
                <div className="grid grid-cols-3 gap-2">
                  {state.vault.map((v) => (
                    <div key={v.id} className="border border-violet-400/30 bg-slate-950 p-1">
                      {v.imageDataUrl && <img src={v.imageDataUrl} alt={v.title} className="h-24 w-full object-cover" />}
                      <div className="font-mono-num mt-1 truncate text-[9px] text-slate-300">{v.title}</div>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </section>
        )}

        {/* ═══════════════ TAB 5: PRIVATEAGENT PHONE CONTROL & RESTRICTIONS ═══════════════ */}
        {tab === 'agent' && (
          <section className="space-y-4">
            <div className="sys-panel sys-panel-urgent p-4">
              <div className="mb-2 flex items-center justify-between">
                <div className="flex items-center gap-1.5">
                  <ShieldAlert className="h-4 w-4 text-red-400" />
                  <span className="font-mono-num text-[11px] font-bold tracking-[0.18em] text-red-300 uppercase">
                    [ FULL ANDROID CONTROL &amp; SYSTEM OVERLAY ]
                  </span>
                </div>
              </div>
              <p className="mb-3 text-xs text-slate-300">
                Grants HES + Assimilis native Android Accessibility control, UsageStats screen-time sensors, and floating Manhwa <code>[ SYSTEM ]</code> lock overlays over distracting apps.
              </p>

              <div className="grid grid-cols-2 gap-2">
                {(
                  [
                    ['accessibility', 'Accessibility Agent', perms?.accessibilityEnabled],
                    ['overlay', 'Draw Over Apps', perms?.overlayPermission],
                    ['usage_stats', 'Screen-Time Stats', perms?.usageStatsPermission],
                    ['notifications', 'System Alerts', perms?.notificationsEnabled],
                  ] as const
                ).map(([kind, label, ok]) => (
                  <button
                    key={kind}
                    onClick={() => void HesNative.openPermissionSettings(kind)}
                    className={`font-mono-num flex items-center justify-between border px-2.5 py-2 text-[10px] uppercase ${
                      ok
                        ? 'border-emerald-400/60 bg-emerald-500/15 text-emerald-200'
                        : 'border-red-400/50 bg-red-500/10 text-red-200'
                    }`}
                  >
                    <span>{label}</span>
                    <span>{ok ? 'ON' : 'ENABLE'}</span>
                  </button>
                ))}
              </div>

              <div className="mt-3 flex flex-wrap gap-2">
                <button
                  onClick={handleTestNativeOverlay}
                  className="font-mono-num flex-1 border border-red-400 bg-red-500/20 px-3 py-2 text-[11px] font-bold text-red-100 uppercase"
                >
                  Test [ SYSTEM ] Overlay
                </button>
                <button
                  onClick={async () => {
                    const res = await HesNative.executePhoneAction({ action: 'dump_tree' });
                    setPhoneResult(res.tree ? `Captured ${res.tree.length} chars of UI tree.` : res.detail);
                  }}
                  className="font-mono-num border border-cyan-400/60 bg-cyan-500/15 px-3 py-2 text-[11px] font-bold text-cyan-100 uppercase"
                >
                  Inspect Screen
                </button>
              </div>
              {phoneResult && (
                <div className="font-mono-num mt-2 text-[10px] text-cyan-200">[AGENT] {phoneResult}</div>
              )}
            </div>

            {/* App Restriction Shields */}
            <div className="sys-panel p-4">
              <div className="font-mono-num mb-2 text-[11px] font-bold tracking-[0.18em] text-cyan-300 uppercase">
                [ APP RESTRICTION SHIELDS ]
              </div>
              <div className="space-y-2">
                {state.restrictions.map((rule) => (
                  <div
                    key={rule.id}
                    className="flex items-center justify-between border border-slate-800 bg-slate-950/70 px-3 py-2.5"
                  >
                    <div>
                      <div className="text-xs font-bold text-white">{rule.appLabel}</div>
                      <div className="font-mono-num text-[10px] text-slate-400">
                        {rule.mode.replace(/_/g, ' ')} · Bypass: {rule.unlockCostCoins} Coins
                      </div>
                    </div>
                    <button
                      onClick={() =>
                        setState((prev) => ({
                          ...prev,
                          restrictions: prev.restrictions.map((r) =>
                            r.id === rule.id ? { ...r, enabled: !r.enabled } : r
                          ),
                        }))
                      }
                      className={`font-mono-num border px-2.5 py-1 text-[10px] font-bold uppercase ${
                        rule.enabled
                          ? 'border-red-400 bg-red-500/20 text-red-200'
                          : 'border-slate-700 text-slate-400'
                      }`}
                    >
                      {rule.enabled ? 'ARMED' : 'OFF'}
                    </button>
                  </div>
                ))}
              </div>
            </div>

            {/* UsageStats Passive Sensor */}
            <div className="sys-panel p-4">
              <div className="mb-2 flex items-center justify-between">
                <span className="font-mono-num text-[11px] font-bold tracking-[0.18em] text-cyan-300 uppercase">
                  [ PASSIVE USAGE SENSOR ]
                </span>
                <span className="font-mono-num text-xs text-slate-300">{usage.totalMinutes}m today</span>
              </div>
              <div className="space-y-1.5">
                {usage.apps.map((a) => (
                  <div key={a.packageName} className="flex items-center justify-between text-xs">
                    <span className="text-slate-200">{a.appLabel}</span>
                    <span className="font-mono-num text-cyan-300">{a.minutesToday} min</span>
                  </div>
                ))}
              </div>
            </div>
          </section>
        )}

        {/* ═══════════════ TAB 6: MODEL KIT, FISH AUDIO & ASSIMILIS SYNC ═══════════════ */}
        {tab === 'brain' && (
          <section className="space-y-4">
            {/* Model Kit Selector */}
            <div className="sys-panel p-4">
              <div className="font-mono-num mb-2 text-[11px] font-bold tracking-[0.18em] text-cyan-300 uppercase">
                [ MODEL KIT // SWAPPABLE AI BRAIN ]
              </div>
              <div className="mb-3 grid grid-cols-2 gap-1.5">
                {(
                  [
                    ['hybrid', 'Hybrid Auto'],
                    ['local_kit', 'Local Model Kit'],
                    ['assimilis_v2', 'Assimilis VPS/PC'],
                    ['direct_api', 'Direct API'],
                  ] as [BrainMode, string][]
                ).map(([mode, label]) => (
                  <button
                    key={mode}
                    onClick={() => setState((prev) => ({ ...prev, brain: { ...prev.brain, mode } }))}
                    className={`font-mono-num border px-2.5 py-2 text-[10px] font-bold uppercase ${
                      state.brain.mode === mode
                        ? 'border-cyan-300 bg-cyan-500/20 text-white'
                        : 'border-slate-800 text-slate-400'
                    }`}
                  >
                    {label}
                  </button>
                ))}
              </div>

              <div className="space-y-2 text-xs">
                <label className="block">
                  <span className="font-mono-num text-[10px] text-slate-400 uppercase">Local GGUF Model (Model Kit)</span>
                  <input
                    value={state.brain.localModelId}
                    onChange={(e) =>
                      setState((prev) => ({ ...prev, brain: { ...prev.brain, localModelId: e.target.value } }))
                    }
                    className="mt-1 w-full border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                  />
                </label>
                <label className="block">
                  <span className="font-mono-num text-[10px] text-slate-400 uppercase">OpenAI-Compatible API Base</span>
                  <input
                    value={state.brain.apiBaseUrl}
                    onChange={(e) =>
                      setState((prev) => ({ ...prev, brain: { ...prev.brain, apiBaseUrl: e.target.value } }))
                    }
                    className="mt-1 w-full border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                  />
                </label>
                <div className="grid grid-cols-2 gap-2">
                  <input
                    type="password"
                    placeholder="API Key (OpenRouter / OpenAI)"
                    value={state.brain.apiKey}
                    onChange={(e) =>
                      setState((prev) => ({ ...prev, brain: { ...prev.brain, apiKey: e.target.value } }))
                    }
                    className="border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                  />
                  <input
                    placeholder="Vision / Chat Model"
                    value={state.brain.apiModel}
                    onChange={(e) =>
                      setState((prev) => ({ ...prev, brain: { ...prev.brain, apiModel: e.target.value } }))
                    }
                    className="border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                  />
                </div>
              </div>
            </div>

            {/* Assimilis VPS / Desktop Information Share */}
            <div className="sys-panel sys-panel-violet p-4">
              <div className="font-mono-num mb-2 flex items-center gap-1.5 text-[11px] font-bold tracking-[0.18em] text-violet-300 uppercase">
                <CloudUpload className="h-4 w-4" /> [ SHARE WITH ASSIMILIS (TEXT + IMAGES) ]
              </div>
              <div className="space-y-2 text-xs">
                <input
                  placeholder="https://elevedenbot.tech or http://192.168.x.x:8793"
                  value={state.brain.assimilisUrl}
                  onChange={(e) =>
                    setState((prev) => ({ ...prev, brain: { ...prev.brain, assimilisUrl: e.target.value } }))
                  }
                  className="w-full border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                />
                <div className="grid grid-cols-2 gap-2">
                  <input
                    placeholder="Assimilis Username"
                    value={state.brain.assimilisUsername}
                    onChange={(e) =>
                      setState((prev) => ({ ...prev, brain: { ...prev.brain, assimilisUsername: e.target.value } }))
                    }
                    className="border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                  />
                  <input
                    type="password"
                    placeholder="Password"
                    value={state.brain.assimilisPassword}
                    onChange={(e) =>
                      setState((prev) => ({ ...prev, brain: { ...prev.brain, assimilisPassword: e.target.value } }))
                    }
                    className="border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                  />
                </div>
                <label className="flex items-center gap-2 text-[11px] text-slate-300">
                  <input
                    type="checkbox"
                    checked={state.brain.allowHttpLan}
                    onChange={(e) =>
                      setState((prev) => ({ ...prev, brain: { ...prev.brain, allowHttpLan: e.target.checked } }))
                    }
                  />
                  Allow HTTP for local LAN Desktop Assimilis
                </label>

                <button
                  onClick={handleShareWithAssimilis}
                  className="font-mono-num flex w-full items-center justify-center gap-2 border border-violet-400 bg-violet-500/20 py-2 text-[11px] font-bold text-violet-100 uppercase"
                >
                  <RefreshCw className="h-3.5 w-3.5" /> Sync State + Markdown + Images Now
                </button>
                {syncMsg && <p className="font-mono-num text-[10px] text-violet-200">{syncMsg}</p>}
              </div>
            </div>

            {/* Fish Audio Jarvis Voice Layer & Personalities */}
            <div className="sys-panel p-4">
              <div className="font-mono-num mb-2 text-[11px] font-bold tracking-[0.18em] text-cyan-300 uppercase">
                [ FISH AUDIO JARVIS VOICE &amp; PERSONALITY ]
              </div>
              <div className="mb-3 grid grid-cols-3 gap-1.5">
                {(
                  [
                    ['solo', 'Solo Leveling'],
                    ['constellation', 'ORV Star'],
                    ['jarvis', 'Jarvis Coach'],
                  ] as [SystemVoicePersonality, string][]
                ).map(([p, label]) => (
                  <button
                    key={p}
                    onClick={() => setState((prev) => ({ ...prev, brain: { ...prev.brain, voicePersonality: p } }))}
                    className={`font-mono-num border py-1.5 text-[10px] font-bold uppercase ${
                      state.brain.voicePersonality === p
                        ? 'border-cyan-300 bg-cyan-500/20 text-white'
                        : 'border-slate-800 text-slate-400'
                    }`}
                  >
                    {label}
                  </button>
                ))}
              </div>
              <div className="grid grid-cols-2 gap-2">
                <input
                  type="password"
                  placeholder="Fish Audio API Key"
                  value={state.brain.fishAudioApiKey}
                  onChange={(e) =>
                    setState((prev) => ({ ...prev, brain: { ...prev.brain, fishAudioApiKey: e.target.value } }))
                  }
                  className="border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                />
                <input
                  placeholder="Jarvis reference_id"
                  value={state.brain.fishAudioReferenceId}
                  onChange={(e) =>
                    setState((prev) => ({ ...prev, brain: { ...prev.brain, fishAudioReferenceId: e.target.value } }))
                  }
                  className="border border-slate-700 bg-slate-950 px-2.5 py-2 text-xs text-white"
                />
              </div>
              <div className="mt-2 grid grid-cols-2 gap-2">
                <input
                  type="password"
                  placeholder="Gemini Live API Key (<1s Voice+Cam)"
                  value={state.brain.geminiApiKey}
                  onChange={(e) =>
                    setState((prev) => ({ ...prev, brain: { ...prev.brain, geminiApiKey: e.target.value } }))
                  }
                  className="border border-cyan-400/40 bg-slate-950 px-2.5 py-2 text-xs text-white"
                />
                <input
                  placeholder="Gemini Live Model"
                  value={state.brain.geminiLiveModel}
                  onChange={(e) =>
                    setState((prev) => ({ ...prev, brain: { ...prev.brain, geminiLiveModel: e.target.value } }))
                  }
                  className="border border-cyan-400/40 bg-slate-950 px-2.5 py-2 text-xs text-white"
                />
              </div>
            </div>

            {/* Output Anything Engine & Fog of War */}
            <div className="sys-panel p-4">
              <div className="font-mono-num mb-2 text-[11px] font-bold tracking-[0.18em] text-cyan-300 uppercase">
                [ OUTPUT ANYTHING &amp; SYSTEM OPTIONS ]
              </div>
              <div className="grid grid-cols-2 gap-2">
                <button
                  onClick={() => triggerFileDownload('HES_STATE.md', buildAssimilisMarkdown(state), 'text/markdown')}
                  className="font-mono-num border border-cyan-400/40 bg-cyan-500/10 py-2 text-[10px] text-cyan-100 uppercase"
                >
                  Obsidian .MD
                </button>
                <button
                  onClick={() => triggerFileDownload('hes-anki-deck.csv', buildAnkiCsv(state), 'text/csv')}
                  className="font-mono-num border border-cyan-400/40 bg-cyan-500/10 py-2 text-[10px] text-cyan-100 uppercase"
                >
                  Anki Deck .CSV
                </button>
                <button
                  onClick={() => triggerFileDownload('hes-dungeons.ics', buildIcsCalendar(state), 'text/calendar')}
                  className="font-mono-num border border-cyan-400/40 bg-cyan-500/10 py-2 text-[10px] text-cyan-100 uppercase"
                >
                  Calendar .ICS
                </button>
                <button
                  onClick={() => triggerFileDownload('hes-backup.json', JSON.stringify(state, null, 2), 'application/json')}
                  className="font-mono-num border border-cyan-400/40 bg-cyan-500/10 py-2 text-[10px] text-cyan-100 uppercase"
                >
                  Full JSON
                </button>
              </div>
              <label className="mt-3 flex items-center justify-between text-xs text-slate-300">
                <span className="flex items-center gap-1.5">
                  <Flame className="h-3.5 w-3.5 text-amber-300" /> Monarch Override (Disable Fog of War locks)
                </span>
                <input
                  type="checkbox"
                  checked={state.fog.monarchOverride}
                  onChange={(e) =>
                    setState((prev) => ({ ...prev, fog: { ...prev.fog, monarchOverride: e.target.checked } }))
                  }
                />
              </label>
            </div>
          </section>
        )}
      </main>

      {/* Sticky Thumb-Zone Multimodal Action Dock (Camera + Voice + AI Command) */}
      <footer className="fixed inset-x-0 bottom-0 z-40 border-t border-cyan-400/25 bg-[#060912]/95 px-3 py-2.5 backdrop-blur-md">
        <div className="mx-auto flex max-w-2xl items-center gap-2">
          <button
            onClick={() => triggerCameraScan('')}
            title="Snap food, receipt, or whiteboard"
            className="flex h-10 w-10 shrink-0 items-center justify-center border border-cyan-400/60 bg-cyan-500/15 text-cyan-200 hover:bg-cyan-500/30"
          >
            <Camera className="h-4 w-4" />
          </button>
          <button
            onClick={handleVoiceCapture}
            title="Speak to HES Brain"
            className={`flex h-10 w-10 shrink-0 items-center justify-center border transition ${
              coreState === 'listening'
                ? 'border-red-400 bg-red-500/30 text-red-100'
                : 'border-violet-400/60 bg-violet-500/15 text-violet-200 hover:bg-violet-500/30'
            }`}
          >
            <Mic className="h-4 w-4" />
          </button>
          <input
            value={command}
            onChange={(e) => setCommand(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && command.trim() && !busy) {
                const c = command.trim();
                setCommand('');
                void handleBrainDirective(c);
              }
            }}
            placeholder='Log workout, "ate 650 cal", "lock instagram", or "create addon..."'
            className="h-10 min-w-0 flex-1 border border-cyan-400/30 bg-slate-950/90 px-3 text-xs text-white placeholder:text-slate-500 focus:border-cyan-300 focus:outline-none"
          />
          <button
            disabled={busy || !command.trim()}
            onClick={() => {
              const c = command.trim();
              setCommand('');
              void handleBrainDirective(c);
            }}
            className="flex h-10 w-10 shrink-0 items-center justify-center border border-cyan-300 bg-cyan-500/25 text-white disabled:opacity-30"
          >
            <Send className="h-4 w-4" />
          </button>
        </div>
      </footer>

      <SystemPopup
        popup={popup}
        onClose={() => setPopup(null)}
        onAction={(actionId) => {
          if (actionId === 'goto_quests') setTab('quests');
          if (actionId === 'spend_override' && state.coins >= 40) {
            setState((prev) => ({ ...prev, coins: prev.coins - 40 }));
            setToast('Spent 40 Coins for a 15-minute Focus Shield pass.');
          }
        }}
      />
    </div>
  );
}
export default App;
