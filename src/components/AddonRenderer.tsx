import { useEffect, useState } from 'react';
import { Camera, CheckSquare, Dumbbell, Lock, Play, Square, Sparkles } from 'lucide-react';
import type { HesAddon, HesRootState, StatId } from '../types/hes';

interface Props {
  addon: HesAddon;
  state: HesRootState;
  onUpdateAddon: (addon: HesAddon) => void;
  onLogAction: (stat: StatId, summary: string, xp: number, statGain: number) => void;
  onOpenCamera: (hint: string) => void;
}

export function AddonCard({ addon, state, onUpdateAddon, onLogAction, onOpenCamera }: Props) {
  const [secondsLeft, setSecondsLeft] = useState<number | null>(null);

  useEffect(() => {
    if (secondsLeft === null || secondsLeft <= 0) return;
    const t = window.setTimeout(() => setSecondsLeft((s) => (s !== null ? s - 1 : null)), 1000);
    return () => window.clearTimeout(t);
  }, [secondsLeft]);

  const todayMeals = state.meals.filter((m) => Date.now() - m.at < 24 * 3600_000);
  const kcal = todayMeals.reduce((s, m) => s + m.calories, 0);
  const protein = todayMeals.reduce((s, m) => s + m.protein, 0);
  const carbs = todayMeals.reduce((s, m) => s + m.carbs, 0);
  const fat = todayMeals.reduce((s, m) => s + m.fat, 0);

  const primaryFeed = addon.statFeeds[0] || { stat: 'DSC' as StatId, xpPerAction: 20, statGain: 0.25 };

  return (
    <div className={`sys-panel p-4 ${addon.createdBy === 'ai' ? 'sys-panel-gold' : ''}`}>
      <div className="mb-2 flex items-start justify-between gap-2">
        <div>
          <div className="flex items-center gap-1.5">
            {addon.createdBy === 'ai' && <Sparkles className="h-3.5 w-3.5 text-amber-300" />}
            <span className="font-mono-num text-[10px] tracking-[0.18em] text-cyan-300/80 uppercase">
              [ {addon.domain} // {addon.createdBy === 'ai' ? 'AI GENERATED' : 'MODULAR ADDON'} ]
            </span>
          </div>
          <h4 className="font-display mt-0.5 text-sm font-bold text-white uppercase">{addon.name}</h4>
        </div>

        <button
          onClick={() => onUpdateAddon({ ...addon, privacyTextOnly: !addon.privacyTextOnly })}
          title="Toggle text-only privacy sync for this addon"
          className={`font-mono-num flex items-center gap-1 border px-2 py-1 text-[10px] uppercase ${
            addon.privacyTextOnly
              ? 'border-violet-400/60 bg-violet-500/20 text-violet-200'
              : 'border-slate-700 text-slate-400'
          }`}
        >
          <Lock className="h-3 w-3" />
          {addon.privacyTextOnly ? 'Text-Only' : 'Text+Img'}
        </button>
      </div>

      <p className="mb-3 text-xs text-slate-300">{addon.planNotes}</p>

      <div className="space-y-3">
        {addon.widgets.map((w) => {
          if (w.kind === 'macro_rings') {
            const pctKcal = Math.min(100, Math.round((kcal / Math.max(1, state.calorieTarget)) * 100));
            return (
              <div key={w.id} className="rounded-xs border border-cyan-400/20 bg-slate-950/60 p-3">
                <div className="mb-2 flex items-center justify-between">
                  <span className="font-mono-num text-[10px] text-cyan-200 uppercase">{w.title}</span>
                  <span className="font-mono-num text-xs font-bold text-white">
                    {kcal} / {state.calorieTarget} kcal ({pctKcal}%)
                  </span>
                </div>
                <div className="mb-3 h-2 w-full overflow-hidden bg-slate-800">
                  <div
                    className="h-full bg-gradient-to-r from-cyan-400 to-violet-400 transition-all"
                    style={{ width: `${pctKcal}%` }}
                  />
                </div>
                <div className="grid grid-cols-3 gap-2 text-center">
                  <div className="border border-slate-800 bg-slate-900/70 p-2">
                    <div className="font-mono-num text-[10px] text-slate-400">PROTEIN</div>
                    <div className="font-mono-num text-xs font-bold text-emerald-300">
                      {protein}/{state.proteinTarget}g
                    </div>
                  </div>
                  <div className="border border-slate-800 bg-slate-900/70 p-2">
                    <div className="font-mono-num text-[10px] text-slate-400">CARBS</div>
                    <div className="font-mono-num text-xs font-bold text-cyan-300">
                      {carbs}/{state.carbsTarget}g
                    </div>
                  </div>
                  <div className="border border-slate-800 bg-slate-900/70 p-2">
                    <div className="font-mono-num text-[10px] text-slate-400">FAT</div>
                    <div className="font-mono-num text-xs font-bold text-amber-300">
                      {fat}/{state.fatTarget}g
                    </div>
                  </div>
                </div>
                <button
                  onClick={() => onOpenCamera('What calories and macros are in this meal?')}
                  className="font-mono-num mt-3 flex w-full items-center justify-center gap-2 border border-cyan-400/60 bg-cyan-500/15 py-2 text-[11px] font-bold text-cyan-100 uppercase hover:bg-cyan-500/25"
                >
                  <Camera className="h-3.5 w-3.5" /> Snap Food Photo → Auto Calories
                </button>
              </div>
            );
          }

          if (w.kind === 'workout_sets') {
            const exercises = (w.config.exercises as { id: string; name: string; sets: string; done: boolean }[]) || [];
            return (
              <div key={w.id} className="space-y-1.5 rounded-xs border border-cyan-400/20 bg-slate-950/60 p-3">
                <div className="mb-1 flex items-center gap-1.5">
                  <Dumbbell className="h-3.5 w-3.5 text-cyan-300" />
                  <span className="font-mono-num text-[10px] text-cyan-200 uppercase">{w.title}</span>
                </div>
                {exercises.map((ex) => (
                  <button
                    key={ex.id}
                    onClick={() => {
                      const toggled = !ex.done;
                      const updated = {
                        ...addon,
                        widgets: addon.widgets.map((item) =>
                          item.id !== w.id
                            ? item
                            : {
                                ...item,
                                config: {
                                  ...item.config,
                                  exercises: exercises.map((e) => (e.id === ex.id ? { ...e, done: toggled } : e)),
                                },
                              }
                        ),
                      };
                      onUpdateAddon(updated);
                      if (toggled) {
                        onLogAction(
                          primaryFeed.stat,
                          `Completed ${ex.name} (${ex.sets})`,
                          primaryFeed.xpPerAction,
                          primaryFeed.statGain
                        );
                      }
                    }}
                    className={`flex w-full items-center justify-between border px-2.5 py-2 text-left text-xs transition ${
                      ex.done
                        ? 'border-emerald-400/40 bg-emerald-500/10 text-emerald-200 line-through'
                        : 'border-slate-800 bg-slate-900/70 text-slate-200 hover:border-cyan-400/40'
                    }`}
                  >
                    <span>{ex.name}</span>
                    <span className="font-mono-num text-[11px] text-cyan-300">{ex.sets}</span>
                  </button>
                ))}
              </div>
            );
          }

          if (w.kind === 'checklist') {
            const items = (w.config.items as { id: string; label: string; done: boolean }[]) || [];
            return (
              <div key={w.id} className="space-y-1.5 rounded-xs border border-cyan-400/20 bg-slate-950/60 p-3">
                <div className="mb-1 flex items-center gap-1.5">
                  <CheckSquare className="h-3.5 w-3.5 text-cyan-300" />
                  <span className="font-mono-num text-[10px] text-cyan-200 uppercase">{w.title}</span>
                </div>
                {items.map((it) => (
                  <button
                    key={it.id}
                    onClick={() => {
                      const toggled = !it.done;
                      onUpdateAddon({
                        ...addon,
                        widgets: addon.widgets.map((item) =>
                          item.id !== w.id
                            ? item
                            : {
                                ...item,
                                config: {
                                  ...item.config,
                                  items: items.map((x) => (x.id === it.id ? { ...x, done: toggled } : x)),
                                },
                              }
                        ),
                      });
                      if (toggled) {
                        onLogAction(primaryFeed.stat, it.label, primaryFeed.xpPerAction, primaryFeed.statGain);
                      }
                    }}
                    className={`flex w-full items-center justify-between border px-2.5 py-2 text-left text-xs ${
                      it.done
                        ? 'border-emerald-400/40 bg-emerald-500/10 text-emerald-200 line-through'
                        : 'border-slate-800 bg-slate-900/70 text-slate-200'
                    }`}
                  >
                    <span>{it.label}</span>
                    <span className="font-mono-num text-[10px] text-cyan-300">{it.done ? 'DONE' : `+${primaryFeed.xpPerAction} XP`}</span>
                  </button>
                ))}
              </div>
            );
          }

          if (w.kind === 'timer_block') {
            const mins = Number(w.config.durationMin || 45);
            const active = secondsLeft !== null && secondsLeft > 0;
            const mm = secondsLeft !== null ? String(Math.floor(secondsLeft / 60)).padStart(2, '0') : String(mins).padStart(2, '0');
            const ss = secondsLeft !== null ? String(secondsLeft % 60).padStart(2, '0') : '00';
            return (
              <div key={w.id} className="flex items-center justify-between rounded-xs border border-cyan-400/20 bg-slate-950/60 p-3">
                <div>
                  <div className="font-mono-num text-[10px] text-cyan-200 uppercase">{w.title}</div>
                  <div className="font-mono-num text-xl font-bold text-white">
                    {mm}:{ss}
                  </div>
                </div>
                <button
                  onClick={() => {
                    if (active) {
                      setSecondsLeft(null);
                      onLogAction(primaryFeed.stat, `Completed Focus Dungeon (${mins}m)`, primaryFeed.xpPerAction, primaryFeed.statGain);
                    } else {
                      setSecondsLeft(mins * 60);
                    }
                  }}
                  className={`font-mono-num flex items-center gap-1.5 border px-3 py-2 text-xs font-bold uppercase ${
                    active
                      ? 'border-emerald-400 bg-emerald-500/20 text-emerald-100'
                      : 'border-cyan-400 bg-cyan-500/20 text-cyan-100'
                  }`}
                >
                  {active ? <Square className="h-3.5 w-3.5" /> : <Play className="h-3.5 w-3.5" />}
                  {active ? 'Finish & Log' : 'Enter Dungeon'}
                </button>
              </div>
            );
          }

          return null;
        })}
      </div>
    </div>
  );
}
