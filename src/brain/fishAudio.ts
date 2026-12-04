import type { BrainConfig } from '../types/hes';
import { HesNative } from '../native/hesNative';

const CACHE_NAME = 'hes-fish-audio-cache-v1';

/**
 * Fish Audio Jarvis Voice Layer with smart on-device audio caching,
 * Android audio-focus ducking, and offline Web Speech API fallback.
 */
export async function speakSystemLine(
  text: string,
  config: BrainConfig,
  opts?: { cacheKey?: string; onBeat?: (level: number) => void; onEnd?: () => void }
): Promise<void> {
  if (!config.voiceEnabled || !text.trim()) {
    opts?.onEnd?.();
    return;
  }

  const clean = text.replace(/\[|\]/g, '').trim();
  const finish = () => {
    void HesNative.setAudioDucking(false);
    opts?.onEnd?.();
  };

  await HesNative.setAudioDucking(true);

  if (config.fishAudioApiKey.trim()) {
    try {
      const cacheKey = opts?.cacheKey ? `https://hes.local/tts/${encodeURIComponent(opts.cacheKey)}` : null;
      let blob: Blob | null = null;

      if (cacheKey && 'caches' in window) {
        const cache = await caches.open(CACHE_NAME);
        const hit = await cache.match(cacheKey);
        if (hit) blob = await hit.blob();
      }

      if (!blob) {
        const res = await fetch('https://api.fish.audio/v1/tts', {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${config.fishAudioApiKey.trim()}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            text: clean,
            reference_id: config.fishAudioReferenceId.trim() || undefined,
            model: config.fishAudioModel || 's3-pro',
            format: 'mp3',
            normalize: true,
          }),
        });
        if (res.ok) {
          blob = await res.blob();
          if (cacheKey && 'caches' in window) {
            const cache = await caches.open(CACHE_NAME);
            await cache.put(cacheKey, new Response(blob, { headers: { 'content-type': 'audio/mpeg' } }));
          }
        }
      }

      if (blob) {
        const url = URL.createObjectURL(blob);
        const audio = new Audio(url);
        const beatTimer = window.setInterval(() => opts?.onBeat?.(0.55 + Math.random() * 0.4), 190);
        audio.onended = () => {
          window.clearInterval(beatTimer);
          URL.revokeObjectURL(url);
          finish();
        };
        audio.onerror = () => {
          window.clearInterval(beatTimer);
          URL.revokeObjectURL(url);
          finish();
        };
        await audio.play();
        return;
      }
    } catch {
      // Fall through to local device TTS cleanly.
    }
  }

  // Zero-latency offline fallback using the device's built-in SpeechSynthesis.
  if (typeof window !== 'undefined' && 'speechSynthesis' in window) {
    try {
      window.speechSynthesis.cancel();
      const utter = new SpeechSynthesisUtterance(clean);
      utter.rate = config.voicePersonality === 'solo' ? 1.02 : 0.96;
      utter.pitch = config.voicePersonality === 'solo' ? 0.88 : 0.94;
      utter.onboundary = () => opts?.onBeat?.(0.75);
      utter.onend = finish;
      utter.onerror = finish;
      window.speechSynthesis.speak(utter);
      return;
    } catch {
      // Ignore speech synthesis errors on headless browsers.
    }
  }
  finish();
}

export function buildMorningBriefing(userName: string, level: number, openQuests: string[], kcalRemaining: number): string {
  const top = openQuests.slice(0, 3).join(', ') || 'all daily quests complete';
  return `Good morning ${userName}. System online at Level ${level}. Today's priority directives: ${top}. Remaining nutrition budget: ${Math.max(0, Math.round(kcalRemaining))} kilocalories.`;
}
