import type { StatId } from '../types/hes';

interface Props {
  stats: Record<StatId, number>;
  size?: number;
}

const ORDER: StatId[] = ['STR', 'VIT', 'INT', 'WIS', 'CHA', 'DSC'];

export function RadarWeb({ stats, size = 210 }: Props) {
  const cx = size / 2;
  const cy = size / 2;
  const r = size / 2 - 28;
  const maxVal = Math.max(50, ...Object.values(stats).map((v) => v * 1.25));

  const pointAt = (idx: number, ratio: number) => {
    const angle = -Math.PI / 2 + (idx * 2 * Math.PI) / ORDER.length;
    return {
      x: cx + Math.cos(angle) * r * ratio,
      y: cy + Math.sin(angle) * r * ratio,
    };
  };

  const polyPoints = ORDER.map((key, idx) => {
    const p = pointAt(idx, Math.max(0.08, Math.min(1, stats[key] / maxVal)));
    return `${p.x.toFixed(1)},${p.y.toFixed(1)}`;
  }).join(' ');

  return (
    <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} className="mx-auto block">
      {[0.25, 0.5, 0.75, 1].map((ring) => (
        <polygon
          key={ring}
          points={ORDER.map((_, idx) => {
            const p = pointAt(idx, ring);
            return `${p.x.toFixed(1)},${p.y.toFixed(1)}`;
          }).join(' ')}
          fill="none"
          stroke="rgba(94, 231, 255, 0.18)"
          strokeWidth={1}
        />
      ))}

      {ORDER.map((_, idx) => {
        const p = pointAt(idx, 1);
        return (
          <line
            key={idx}
            x1={cx}
            y1={cy}
            x2={p.x}
            y2={p.y}
            stroke="rgba(94, 231, 255, 0.16)"
            strokeWidth={1}
          />
        );
      })}

      <polygon
        points={polyPoints}
        fill="rgba(56, 189, 248, 0.22)"
        stroke="#5EE7FF"
        strokeWidth={1.8}
      />

      {ORDER.map((key, idx) => {
        const dot = pointAt(idx, Math.max(0.08, Math.min(1, stats[key] / maxVal)));
        const lbl = pointAt(idx, 1.18);
        return (
          <g key={key}>
            <circle cx={dot.x} cy={dot.y} r={3} fill="#fff" stroke="#38bdf8" strokeWidth={1.5} />
            <text
              x={lbl.x}
              y={lbl.y}
              textAnchor="middle"
              dominantBaseline="middle"
              fill="#94d8f8"
              fontSize="10"
              fontFamily="JetBrains Mono, monospace"
              fontWeight="700"
            >
              {key}
            </text>
          </g>
        );
      })}
    </svg>
  );
}
