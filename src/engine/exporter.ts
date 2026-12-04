import type { HesRootState, StatId } from '../types/hes';
import { overallRank, totalPower } from './hesEngine';

/** Generates Obsidian-ready Markdown (`HES_STATE.md`) for Assimilis Unified Memory. */
export function buildAssimilisMarkdown(state: HesRootState): string {
  const rank = overallRank(state.stats);
  const power = totalPower(state.stats);
  const todayMeals = state.meals.filter((m) => Date.now() - m.at < 24 * 3600_000);
  const kcal = todayMeals.reduce((s, m) => s + m.calories, 0);
  const protein = todayMeals.reduce((s, m) => s + m.protein, 0);

  const lines: string[] = [
    `# HES Life State — ${state.userName}`,
    ``,
    `- **Updated:** ${new Date().toISOString()}`,
    `- **Level:** ${state.level} (${state.xp}/${state.xpNext} XP) · **Rank:** ${rank} · **Power:** ${power}`,
    `- **Class:** ${state.classProfile.mainClass} (${state.classProfile.mainTier}) / **Subclass:** ${state.classProfile.subclass}`,
    `- **Synergy Passive:** ${state.classProfile.synergyPassive.name} — ${state.classProfile.synergyPassive.description}`,
    `- **Title:** [${state.classProfile.activeTitle}] · **Coins:** ${state.coins} · **AP:** ${state.ap}`,
    ``,
    `## Core Stats`,
    ...(Object.keys(state.stats) as StatId[]).map((k) => `- **${k}:** ${state.stats[k].toFixed(1)}`),
    ``,
    `## Active Quests`,
    ...state.quests.map(
      (q) => `- [${q.completed ? 'x' : ' '}] **${q.title}** (${q.progress}/${q.target} ${q.unit}) [${q.stat}]`
    ),
    ``,
    `## Active AI Addons & Custom Plans`,
    ...state.addons
      .filter((a) => a.enabled)
      .map(
        (a) =>
          `### ${a.name} (${a.domain}${a.privacyTextOnly ? ' · text-only privacy' : ''})\n${a.planNotes}`
      ),
    ``,
    `## Nutrition Today`,
    `- **Calories:** ${kcal} / ${state.calorieTarget} kcal · **Protein:** ${protein} / ${state.proteinTarget} g`,
    ...todayMeals.map(
      (m) =>
        `- ${m.label}: ${m.calories} kcal (${m.protein}g P / ${m.carbs}g C / ${m.fat}g F)${
          m.imageDataUrl ? ` ![meal](media/${m.id}.webp)` : ''
        }`
    ),
    ``,
    `## Recent Events`,
    ...state.events.slice(0, 15).map((e) => `- ${new Date(e.at).toISOString().slice(0, 16)} · ${e.summary}`),
  ];
  return lines.join('\n');
}

/** Export scheduled quests/dungeons as a standard `.ics` calendar file. */
export function buildIcsCalendar(state: HesRootState): string {
  const nowStamp = new Date().toISOString().replace(/[-:]/g, '').split('.')[0] + 'Z';
  const lines = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//HES//Assimilis Mobile//EN'];
  state.quests.forEach((q, idx) => {
    const start = new Date(Date.now() + (idx + 1) * 3600_000);
    const end = new Date(start.getTime() + 45 * 60_000);
    const fmt = (d: Date) => d.toISOString().replace(/[-:]/g, '').split('.')[0] + 'Z';
    lines.push(
      'BEGIN:VEVENT',
      `UID:${q.id}@hes.assimilis`,
      `DTSTAMP:${nowStamp}`,
      `DTSTART:${fmt(start)}`,
      `DTEND:${fmt(end)}`,
      `SUMMARY:[HES ${q.kind.toUpperCase()}] ${q.title}`,
      `DESCRIPTION:Stat ${q.stat} · Reward +${q.xpReward} XP / +${q.coinReward} Coins`,
      'END:VEVENT'
    );
  });
  lines.push('END:VCALENDAR');
  return lines.join('\r\n');
}

/** Export skills & study quests as an Anki-importable CSV flashcard deck. */
export function buildAnkiCsv(state: HesRootState): string {
  const rows = [
    ...state.skills.map((s) => `"What does the HES skill [${s.name}] do?","${s.description} (Rank ${s.rank}, ${s.stat})"`),
    ...state.addons
      .filter((a) => a.enabled)
      .map((a) => `"What is your current plan for ${a.name}?","${a.planNotes.replace(/"/g, '""')}"`),
  ];
  return rows.join('\n');
}

export function triggerFileDownload(filename: string, content: string, mime = 'text/plain') {
  const blob = new Blob([content], { type: mime });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
