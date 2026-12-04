import { describe, expect, it } from 'vitest';
import {
  allocateAp,
  buildCoreGraph,
  completeQuest,
  computeSkillRust,
  createInitialState,
  gradeForValue,
  refreshRustySkill,
  RUST_THRESHOLD_MS,
  upsertAddon,
} from './hesEngine';
import { runLocalHeuristicBrain } from '../brain/brainRouter';
import { buildSyncPackage, normalizeAssimilisUrl } from '../sync/assimilisSync';
import { buildAnkiCsv, buildIcsCalendar } from './exporter';

describe('HES Core Engine', () => {
  it('maps stat values cleanly across E to Monarch', () => {
    expect(gradeForValue(5)).toBe('E');
    expect(gradeForValue(30)).toBe('C');
    expect(gradeForValue(75)).toBe('S');
    expect(gradeForValue(105)).toBe('EX');
    expect(gradeForValue(135)).toBe('Monarch');
  });

  it('allocates AP and completes quests deterministically', () => {
    const s0 = createInitialState();
    const s1 = allocateAp(s0, 'STR');
    expect(s1.ap).toBe(s0.ap - 1);
    expect(s1.stats.STR).toBeCloseTo(s0.stats.STR + 1.0, 2);

    const q = s1.quests[0];
    const { next } = completeQuest(s1, q.id);
    expect(next.quests[0].completed).toBe(true);
    expect(next.coins).toBe(s1.coins + q.coinReward);
    expect(next.xpTotal).toBeGreaterThan(s1.xpTotal);
  });

  it('flags untouched skills as [RUSTY] after 21 days and restores them via refresher', () => {
    const s0 = createInitialState();
    const rusty = computeSkillRust(s0.skills, Date.now() + RUST_THRESHOLD_MS + 1000);
    expect(rusty.some((sk) => sk.rusty)).toBe(true);

    const target = s0.skills.find((sk) => sk.rusty)!;
    const restored = refreshRustySkill(s0, target.id);
    expect(restored.skills.find((sk) => sk.id === target.id)?.rusty).toBe(false);
  });

  it('AI heuristic brain creates modular addons, parses food scans, and arms app restrictions', () => {
    const addonRes = runLocalHeuristicBrain('create an addon for my 60 day gym hypertrophy split');
    expect(addonRes.newAddon).toBeDefined();
    expect(addonRes.newAddon?.createdBy).toBe('ai');

    const s1 = upsertAddon(createInitialState(), addonRes.newAddon!);
    expect(s1.addons.some((a) => a.id === addonRes.newAddon?.id)).toBe(true);

    const foodRes = runLocalHeuristicBrain('what calories is this plate', 'data:image/webp;base64,AAA');
    expect(foodRes.meal?.calories).toBeGreaterThan(0);

    const lockRes = runLocalHeuristicBrain('lock instagram');
    expect(lockRes.restriction?.packageName).toBe('com.instagram.android');
  });

  it('builds VPS AssimilisCore graph, exports .ics & Anki CSV, and respects Privacy Vault on sync', () => {
    const s0 = createInitialState();
    s0.vault.push({
      id: 'v-secret',
      at: Date.now(),
      kind: 'progress_photo',
      title: 'Private body check',
      summary: 'Local only',
      imageDataUrl: 'data:image/webp;base64,SECRET',
    });

    const graph = buildCoreGraph(s0);
    expect(graph.rings.promises.length).toBeGreaterThan(0);
    expect(buildIcsCalendar(s0)).toContain('BEGIN:VCALENDAR');
    expect(buildAnkiCsv(s0)).toContain('Deep Focus State');

    const pkg = buildSyncPackage(s0, true);
    expect(JSON.stringify(pkg)).not.toContain('SECRET');
    expect(pkg.markdown).toContain('HES Life State');

    expect(normalizeAssimilisUrl('https://elevedenbot.tech/', false)).toBe('https://elevedenbot.tech');
    expect(() => normalizeAssimilisUrl('http://192.168.1.5:8793', false)).toThrow();
    expect(normalizeAssimilisUrl('http://192.168.1.5:8793/', true)).toBe('http://192.168.1.5:8793');
  });
});
