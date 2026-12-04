import { useEffect, useImperativeHandle, useRef, forwardRef } from 'react';
import type { CoreState, CoreTheme } from '../types/hes';

declare global {
  interface Window {
    AssimilisCore?: {
      mount: (
        host: HTMLElement,
        opts?: Record<string, unknown>
      ) => {
        setGraph: (graph: unknown) => void;
        setState: (state: string) => void;
        setTheme: (theme: string) => void;
        beat: (level?: number) => void;
        react: (kind: string, opts?: Record<string, unknown>) => void;
        start: () => void;
        pause: () => void;
        destroy: () => void;
      };
    };
  }
}

export interface VpsCoreHandle {
  beat: (level?: number) => void;
  react: (kind: string) => void;
}

interface Props {
  graph: unknown;
  coreState: CoreState;
  theme: CoreTheme;
  height?: number;
  statusLabel?: string;
}

/**
 * Mounts the exact VPS Assimilis Core + 1,200-particle murmuration sphere
 * (`public/vps/assimilis-core.js` + `assimilis-eye.js`) as the live face of HES.
 */
export const VpsCoreFace = forwardRef<VpsCoreHandle, Props>(function VpsCoreFace(
  { graph, coreState, theme, height = 240, statusLabel },
  ref
) {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const apiRef = useRef<ReturnType<NonNullable<Window['AssimilisCore']>['mount']> | null>(null);

  useImperativeHandle(ref, () => ({
    beat(level = 0.8) {
      try {
        apiRef.current?.beat(level);
      } catch {
        // Ignore if canvas not ready
      }
    },
    react(kind: string) {
      try {
        apiRef.current?.react(kind);
      } catch {
        // Ignore
      }
    },
  }));

  useEffect(() => {
    const host = hostRef.current;
    if (!host || !window.AssimilisCore) return;
    document.documentElement.dataset.coreTheme = theme;
    const ctrl = window.AssimilisCore.mount(host, {
      theme,
      interactive: true,
      bloom: true,
    });
    apiRef.current = ctrl;
    ctrl.setGraph(graph);
    ctrl.setState(coreState);
    ctrl.start();
    return () => {
      try {
        ctrl.destroy();
      } catch {
        // Ignore cleanup errors
      }
      apiRef.current = null;
    };
  }, []);

  useEffect(() => {
    if (!apiRef.current) return;
    document.documentElement.dataset.coreTheme = theme;
    try {
      apiRef.current.setTheme(theme);
    } catch {
      // Ignore
    }
  }, [theme]);

  useEffect(() => {
    if (!apiRef.current) return;
    try {
      apiRef.current.setState(coreState);
    } catch {
      // Ignore
    }
  }, [coreState]);

  useEffect(() => {
    if (!apiRef.current) return;
    try {
      apiRef.current.setGraph(graph);
    } catch {
      // Ignore
    }
  }, [graph]);

  return (
    <div className="relative w-full overflow-hidden rounded-sm border border-cyan-400/20 bg-[#050810]">
      <div ref={hostRef} style={{ height }} className="vps-core-host w-full" />
      <div className="pointer-events-none absolute inset-x-0 top-2 flex items-center justify-between px-3">
        <span className="font-mono-num text-[10px] tracking-[0.2em] text-cyan-300/80 uppercase">
          [ ASSIMILIS CORE // {coreState.toUpperCase()} ]
        </span>
        {statusLabel && (
          <span className="font-mono-num rounded-xs border border-cyan-400/30 bg-cyan-950/60 px-1.5 py-0.5 text-[10px] text-cyan-200">
            {statusLabel}
          </span>
        )}
      </div>
      <div className="pointer-events-none absolute inset-x-0 bottom-0 h-8 bg-gradient-to-t from-[#060912] to-transparent" />
    </div>
  );
});
