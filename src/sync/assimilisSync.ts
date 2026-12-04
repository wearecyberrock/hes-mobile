import type { BrainConfig, HesRootState } from '../types/hes';
import { buildAssimilisMarkdown } from '../engine/exporter';

export interface SyncPackage {
  schemaVersion: 3;
  source: 'hes-standalone-android';
  exportedAt: string;
  markdown: string;
  state: Omit<HesRootState, 'vault' | 'brain'>;
  images: { id: string; label: string; at: number; dataUrl: string }[];
}

export function normalizeAssimilisUrl(raw: string, allowHttpLan: boolean): string {
  const trimmed = raw.trim().replace(/\/+$/, '');
  if (!trimmed) throw new Error('Enter your Assimilis VPS or Desktop URL.');
  const u = new URL(trimmed);
  const isLoopback = ['127.0.0.1', 'localhost', '::1'].includes(u.hostname.toLowerCase());
  if (u.protocol !== 'https:' && !(u.protocol === 'http:' && (isLoopback || allowHttpLan))) {
    throw new Error('HTTPS is required by default. Enable "Allow HTTP (LAN)" for local desktop servers.');
  }
  return trimmed;
}

/**
 * Builds the privacy-aware Text + Markdown + Compressed Image bundle shared with Assimilis.
 * Respects per-addon `privacyTextOnly` flags and keeps the encrypted Privacy Vault local-only.
 */
export function buildSyncPackage(state: HesRootState, includeImages: boolean): SyncPackage {
  const { vault: _privateVault, brain: _secrets, ...shareable } = state;
  const nutritionAddon = state.addons.find((a) => a.domain === 'nutrition');
  const allowMealImages = includeImages && !nutritionAddon?.privacyTextOnly;

  const images = allowMealImages
    ? state.meals
        .filter((m) => m.imageDataUrl && !m.syncedImage)
        .slice(0, 8)
        .map((m) => ({
          id: m.id,
          label: `${m.label} (${m.calories} kcal, ${m.protein}g P)`,
          at: m.at,
          dataUrl: m.imageDataUrl!,
        }))
    : [];

  return {
    schemaVersion: 3,
    source: 'hes-standalone-android',
    exportedAt: new Date().toISOString(),
    markdown: buildAssimilisMarkdown(state),
    state: shareable,
    images,
  };
}

/**
 * Compresses any uploaded/captured photo into a clean WebP/JPEG (~80-150 KB, max 1024px)
 * so Vision AI and Assimilis media sync stay fast on mobile data.
 */
export async function compressImageFile(file: Blob, maxEdge = 1024, quality = 0.78): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error('Could not read image'));
    reader.onload = () => {
      const img = new Image();
      img.onerror = () => reject(new Error('Invalid image'));
      img.onload = () => {
        const scale = Math.min(1, maxEdge / Math.max(img.width, img.height));
        const w = Math.max(1, Math.round(img.width * scale));
        const h = Math.max(1, Math.round(img.height * scale));
        const canvas = document.createElement('canvas');
        canvas.width = w;
        canvas.height = h;
        const ctx = canvas.getContext('2d');
        if (!ctx) return reject(new Error('Canvas unavailable'));
        ctx.drawImage(img, 0, 0, w, h);
        const webp = canvas.toDataURL('image/webp', quality);
        resolve(webp.startsWith('data:image/webp') ? webp : canvas.toDataURL('image/jpeg', quality));
      };
      img.src = String(reader.result);
    };
    reader.readAsDataURL(file);
  });
}

/**
 * Shares the HES state package (JSON + Markdown + compressed images) with Assimilis V2 (VPS or Desktop).
 * Uses cookie auth (`/assimilis-api/v1/login` with `/v1/login` fallback).
 */
export async function shareWithAssimilis(
  state: HesRootState,
  config: BrainConfig,
  opts?: { includeImages?: boolean }
): Promise<{ ok: boolean; detail: string; syncedImageIds: string[] }> {
  const base = normalizeAssimilisUrl(config.assimilisUrl, config.allowHttpLan);
  const pkg = buildSyncPackage(state, opts?.includeImages ?? true);

  const prefixes = ['/assimilis-api/v1', '/v1'];
  let activePrefix: string | null = null;

  for (const prefix of prefixes) {
    try {
      const loginRes = await fetch(`${base}${prefix}/login`, {
        method: 'POST',
        credentials: 'include',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          username: config.assimilisUsername.trim(),
          password: config.assimilisPassword,
        }),
      });
      if (loginRes.status === 404) continue;
      if (loginRes.status === 401) {
        return { ok: false, detail: 'Assimilis rejected username/password (HTTP 401).', syncedImageIds: [] };
      }
      if (loginRes.ok) {
        activePrefix = prefix;
        break;
      }
    } catch (err) {
      return {
        ok: false,
        detail: `Could not reach ${base}: ${err instanceof Error ? err.message : 'network error'}`,
        syncedImageIds: [],
      };
    }
  }

  if (!activePrefix) {
    return { ok: false, detail: 'Assimilis V2 login endpoint not found on server.', syncedImageIds: [] };
  }

  // Send unified memory note + structured snapshot to Assimilis memory/agent ingress.
  const endpoints = [
    `${base}${activePrefix}/assimilis/memory/ingest`,
    `${base}${activePrefix}/hes/ops`,
  ];

  for (const endpoint of endpoints) {
    try {
      const body = endpoint.endsWith('/ops')
        ? {
            ops: [
              {
                op: 'note',
                text: pkg.markdown.slice(0, 1900),
              },
            ],
          }
        : pkg;
      const res = await fetch(endpoint, {
        method: 'POST',
        credentials: 'include',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      });
      if (res.ok) {
        return {
          ok: true,
          detail: `Shared HES snapshot (${pkg.images.length} images + Markdown + JSON) with Assimilis.`,
          syncedImageIds: pkg.images.map((i) => i.id),
        };
      }
    } catch {
      // Try next route
    }
  }

  return {
    ok: false,
    detail: 'Authenticated with Assimilis, but memory ingest route was unavailable. Snapshot kept locally.',
    syncedImageIds: [],
  };
}
