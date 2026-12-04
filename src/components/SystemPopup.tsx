import { AnimatePresence, motion } from 'framer-motion';
import { AlertTriangle, Sparkles, Terminal } from 'lucide-react';
import type { SystemPopupPayload } from '../types/hes';

interface Props {
  popup: SystemPopupPayload | null;
  onClose: () => void;
  onAction?: (actionId: string) => void;
}

export function SystemPopup({ popup, onClose, onAction }: Props) {
  return (
    <AnimatePresence>
      {popup && (
        <motion.div
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 p-4 backdrop-blur-sm"
          onClick={() => {
            if (popup.severity !== 'urgent') onClose();
          }}
        >
          <motion.div
            initial={{ scale: 0.9, opacity: 0, y: 12 }}
            animate={{ scale: 1, opacity: 1, y: 0 }}
            exit={{ scale: 0.94, opacity: 0 }}
            transition={{ type: 'spring', stiffness: 360, damping: 28 }}
            onClick={(e) => e.stopPropagation()}
            className={`sys-panel w-full max-w-md p-5 ${
              popup.severity === 'urgent'
                ? 'sys-panel-urgent'
                : popup.severity === 'gold'
                  ? 'sys-panel-gold'
                  : ''
            }`}
          >
            <div className="mb-3 flex items-center gap-2">
              {popup.severity === 'urgent' ? (
                <AlertTriangle className="h-4 w-4 text-red-400" />
              ) : popup.severity === 'gold' ? (
                <Sparkles className="h-4 w-4 text-amber-300" />
              ) : (
                <Terminal className="h-4 w-4 text-cyan-300" />
              )}
              <span
                className={`font-mono-num text-[11px] font-bold tracking-[0.2em] uppercase ${
                  popup.severity === 'urgent'
                    ? 'text-red-400'
                    : popup.severity === 'gold'
                      ? 'text-amber-300'
                      : 'text-cyan-300'
                }`}
              >
                [ {popup.tag} ]
              </span>
            </div>

            <h3 className="font-display text-lg font-bold tracking-wider text-white uppercase">{popup.title}</h3>
            <div className="my-3 h-px w-full bg-gradient-to-r from-cyan-400/60 via-cyan-400/20 to-transparent" />
            <p className="text-sm leading-relaxed text-slate-200">{popup.body}</p>

            <div className="mt-5 flex flex-wrap justify-end gap-2">
              {popup.actions && popup.actions.length > 0 ? (
                popup.actions.map((act) => (
                  <button
                    key={act.actionId}
                    onClick={() => {
                      onAction?.(act.actionId);
                      onClose();
                    }}
                    className={`font-mono-num px-3.5 py-2 text-xs font-bold tracking-widest uppercase transition ${
                      act.kind === 'danger'
                        ? 'border border-red-400/70 bg-red-500/20 text-red-200 hover:bg-red-500/35'
                        : act.kind === 'primary'
                          ? 'border border-cyan-300/80 bg-cyan-400/20 text-cyan-100 hover:bg-cyan-400/35'
                          : 'border border-slate-600 text-slate-300 hover:bg-slate-800'
                    }`}
                  >
                    {act.label}
                  </button>
                ))
              ) : (
                <button
                  onClick={onClose}
                  className={`font-mono-num w-full py-2.5 text-xs font-bold tracking-[0.2em] uppercase transition ${
                    popup.severity === 'urgent'
                      ? 'border border-red-400 bg-red-500/25 text-red-100'
                      : popup.severity === 'gold'
                        ? 'border border-amber-300 bg-amber-400/20 text-amber-100'
                        : 'border border-cyan-300 bg-cyan-400/20 text-cyan-100'
                  }`}
                >
                  {popup.severity === 'urgent' ? 'ACCEPT DIRECTIVE' : 'ACKNOWLEDGE'}
                </button>
              )}
            </div>
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
