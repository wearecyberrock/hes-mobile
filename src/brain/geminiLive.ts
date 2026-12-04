import type { BrainConfig, HesRootState, StatId } from '../types/hes';
import { buildAssimilisMarkdown } from '../engine/exporter';

export interface GeminiLiveCallbacks {
  onStatus: (status: 'connecting' | 'live' | 'speaking' | 'closed' | 'error', detail?: string) => void;
  onBeat: (level: number) => void;
  onTranscript?: (text: string) => void;
  onToolCall?: (name: string, args: Record<string, unknown>) => Promise<Record<string, unknown>>;
}

function bytesToBase64(bytes: Uint8Array): string {
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

function base64ToBytes(b64: string): Uint8Array {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

/**
 * Real-time bidirectional Gemini Live API session (native speech-to-speech + live camera video + HES tool calls).
 * Streams 16kHz PCM mic audio + optional 1 fps camera JPEG frames and plays 24kHz PCM replies with barge-in.
 */
export class GeminiLiveSession {
  private ws: WebSocket | null = null;
  private micStream: MediaStream | null = null;
  private camStream: MediaStream | null = null;
  private captureCtx: AudioContext | null = null;
  private playCtx: AudioContext | null = null;
  private nextPlayTime = 0;
  private frameTimer: number | null = null;
  private videoEl: HTMLVideoElement | null = null;
  private active = false;

  async start(
    state: HesRootState,
    config: BrainConfig,
    cb: GeminiLiveCallbacks,
    opts?: { videoElement?: HTMLVideoElement | null; enableCamera?: boolean }
  ): Promise<void> {
    const key = config.geminiApiKey.trim();
    if (!key) {
      cb.onStatus('error', 'Add your Gemini API Key in the Brain tab to start Live Voice + Camera.');
      return;
    }

    this.stop();
    this.active = true;
    cb.onStatus('connecting', 'Opening Gemini Live WebSocket...');

    const model = (config.geminiLiveModel || 'gemini-2.5-flash-native-audio-preview-09-2025').trim();
    const url = `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=${encodeURIComponent(
      key
    )}`;

    try {
      this.micStream = await navigator.mediaDevices.getUserMedia({
        audio: { sampleRate: 16000, channelCount: 1, echoCancellation: true, noiseSuppression: true },
      });
    } catch {
      cb.onStatus('error', 'Microphone permission denied.');
      this.stop();
      return;
    }

    if (opts?.enableCamera) {
      await this.attachCamera(opts.videoElement || null);
    }

    this.playCtx = new AudioContext({ sampleRate: 24000 });
    this.nextPlayTime = this.playCtx.currentTime;

    const ws = new WebSocket(url);
    this.ws = ws;

    ws.onopen = () => {
      const contextMd = buildAssimilisMarkdown(state).slice(0, 1800);
      const setup = {
        setup: {
          model: `models/${model}`,
          generationConfig: {
            responseModalities: ['AUDIO'],
            speechConfig: {
              voiceConfig: {
                prebuiltVoiceConfig: {
                  voiceName: config.voicePersonality === 'jarvis' ? 'Charon' : 'Fenrir',
                },
              },
            },
          },
          systemInstruction: {
            parts: [
              {
                text: `You are HES (Human Efficiency System), a crisp real-time Manhwa System voice + vision assistant. Keep spoken answers short (1-3 sentences), use natural pauses, and call HES tools whenever the user logs workouts, meals/calories, asks to create an addon, or wants to lock an app.\n\nCurrent User State:\n${contextMd}`,
              },
            ],
          },
          tools: [
            {
              functionDeclarations: [
                {
                  name: 'log_activity',
                  description: 'Log a workout, study session, sleep, or habit into HES.',
                  parameters: {
                    type: 'OBJECT',
                    properties: {
                      stat: { type: 'STRING', enum: ['VIT', 'STR', 'INT', 'WIS', 'CHA', 'DSC'] },
                      summary: { type: 'STRING' },
                      xp: { type: 'NUMBER' },
                    },
                    required: ['stat', 'summary'],
                  },
                },
                {
                  name: 'log_meal',
                  description: 'Log a meal with estimated calories and macros (protein, carbs, fat) from speech or live camera.',
                  parameters: {
                    type: 'OBJECT',
                    properties: {
                      label: { type: 'STRING' },
                      calories: { type: 'NUMBER' },
                      protein: { type: 'NUMBER' },
                      carbs: { type: 'NUMBER' },
                      fat: { type: 'NUMBER' },
                    },
                    required: ['label', 'calories'],
                  },
                },
                {
                  name: 'lock_app',
                  description: 'Arm a Focus Shield restriction on a distracting app like Instagram or TikTok.',
                  parameters: {
                    type: 'OBJECT',
                    properties: { appName: { type: 'STRING' } },
                    required: ['appName'],
                  },
                },
              ],
            },
          ],
        },
      };
      ws.send(JSON.stringify(setup));
      this.startMicStreaming();
      cb.onStatus('live', 'Gemini Live active — speak naturally or point your camera.');
    };

    ws.onmessage = async (ev) => {
      try {
        const rawText = typeof ev.data === 'string' ? ev.data : await (ev.data as Blob).text();
        const msg = JSON.parse(rawText);

        // Interruption / barge-in support: clear playback queue when user cuts in
        if (msg?.serverContent?.interrupted && this.playCtx) {
          this.nextPlayTime = this.playCtx.currentTime;
        }

        const parts = msg?.serverContent?.modelTurn?.parts;
        if (Array.isArray(parts)) {
          for (const part of parts) {
            if (part?.text) cb.onTranscript?.(part.text);
            const inline = part?.inlineData;
            if (inline?.data && String(inline.mimeType || '').includes('audio/pcm')) {
              cb.onStatus('speaking');
              this.enqueuePcm24k(base64ToBytes(inline.data), cb.onBeat);
            }
          }
        }

        if (msg?.serverContent?.turnComplete) {
          cb.onStatus('live');
        }

        const calls = msg?.toolCall?.functionCalls;
        if (Array.isArray(calls) && cb.onToolCall) {
          const responses = [];
          for (const c of calls) {
            const out = await cb.onToolCall(String(c.name), (c.args || {}) as Record<string, unknown>);
            responses.push({ id: c.id, name: c.name, response: out });
          }
          if (ws.readyState === WebSocket.OPEN) {
            ws.send(JSON.stringify({ toolResponse: { functionResponses: responses } }));
          }
        }
      } catch {
        // Ignore malformed control frames
      }
    };

    ws.onerror = () => cb.onStatus('error', 'Gemini Live connection failed. Check API key and model.');
    ws.onclose = () => {
      if (this.active) cb.onStatus('closed', 'Live session ended.');
      this.stop();
    };
  }

  async attachCamera(videoEl: HTMLVideoElement | null): Promise<boolean> {
    this.detachCamera();
    try {
      this.camStream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'environment', width: { ideal: 640 }, height: { ideal: 480 } },
      });
      this.videoEl = videoEl;
      if (videoEl) {
        videoEl.srcObject = this.camStream;
        await videoEl.play().catch(() => {});
      }
      const canvas = document.createElement('canvas');
      canvas.width = 512;
      canvas.height = 384;
      const ctx = canvas.getContext('2d');
      this.frameTimer = window.setInterval(() => {
        if (!this.ws || this.ws.readyState !== WebSocket.OPEN || !ctx || !this.videoEl || this.videoEl.readyState < 2) {
          return;
        }
        ctx.drawImage(this.videoEl, 0, 0, canvas.width, canvas.height);
        const dataUrl = canvas.toDataURL('image/jpeg', 0.65);
        const base64 = dataUrl.split(',')[1];
        if (base64) {
          this.ws.send(
            JSON.stringify({
              realtimeInput: { mediaChunks: [{ mimeType: 'image/jpeg', data: base64 }] },
            })
          );
        }
      }, 1100);
      return true;
    } catch {
      return false;
    }
  }

  detachCamera() {
    if (this.frameTimer !== null) {
      window.clearInterval(this.frameTimer);
      this.frameTimer = null;
    }
    this.camStream?.getTracks().forEach((t) => t.stop());
    this.camStream = null;
    if (this.videoEl) this.videoEl.srcObject = null;
  }

  private startMicStreaming() {
    if (!this.micStream) return;
    this.captureCtx = new AudioContext({ sampleRate: 16000 });
    const src = this.captureCtx.createMediaStreamSource(this.micStream);
    const proc = this.captureCtx.createScriptProcessor(4096, 1, 1);
    proc.onaudioprocess = (e) => {
      if (!this.ws || this.ws.readyState !== WebSocket.OPEN) return;
      const input = e.inputBuffer.getChannelData(0);
      const pcm16 = new Int16Array(input.length);
      for (let i = 0; i < input.length; i++) {
        const s = Math.max(-1, Math.min(1, input[i]));
        pcm16[i] = s < 0 ? s * 0x8000 : s * 0x7fff;
      }
      this.ws.send(
        JSON.stringify({
          realtimeInput: {
            mediaChunks: [{ mimeType: 'audio/pcm;rate=16000', data: bytesToBase64(new Uint8Array(pcm16.buffer)) }],
          },
        })
      );
    };
    src.connect(proc);
    proc.connect(this.captureCtx.destination);
  }

  private enqueuePcm24k(bytes: Uint8Array, onBeat: (lvl: number) => void) {
    if (!this.playCtx) return;
    const samples = bytes.length / 2;
    const buf = this.playCtx.createBuffer(1, samples, 24000);
    const ch = buf.getChannelData(0);
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    let peak = 0;
    for (let i = 0; i < samples; i++) {
      const v = view.getInt16(i * 2, true) / 32768;
      ch[i] = v;
      if (Math.abs(v) > peak) peak = Math.abs(v);
    }
    onBeat(Math.max(0.35, Math.min(1, peak * 1.8)));
    const src = this.playCtx.createBufferSource();
    src.buffer = buf;
    src.connect(this.playCtx.destination);
    const startAt = Math.max(this.playCtx.currentTime, this.nextPlayTime);
    src.start(startAt);
    this.nextPlayTime = startAt + buf.duration;
  }

  stop() {
    this.active = false;
    this.detachCamera();
    if (this.ws) {
      try {
        this.ws.close();
      } catch {
        // Ignore
      }
      this.ws = null;
    }
    this.micStream?.getTracks().forEach((t) => t.stop());
    this.micStream = null;
    void this.captureCtx?.close();
    this.captureCtx = null;
    void this.playCtx?.close();
    this.playCtx = null;
  }
}

export function normalizeToolStat(val: unknown): StatId {
  const s = String(val || 'DSC').toUpperCase();
  return (['VIT', 'STR', 'INT', 'WIS', 'CHA', 'DSC'].includes(s) ? s : 'DSC') as StatId;
}
