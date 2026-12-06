"use client";

import { useMemo, useRef, useState } from "react";
import { formatDateTime, formatPrice } from "@/lib/format";

export type Point = { t: string; p: number };

const W = 800;
const H = 260;
const PAD = { top: 12, right: 12, bottom: 24, left: 12 };

/** Single-series price line with a crosshair tooltip. */
export function PriceChart({ points, label }: { points: Point[]; label: string }) {
  const svgRef = useRef<SVGSVGElement>(null);
  const [hover, setHover] = useState<number | null>(null);

  const geo = useMemo(() => {
    if (points.length < 2) return null;
    const ts = points.map((d) => new Date(d.t).getTime());
    const ps = points.map((d) => d.p);
    const t0 = ts[0];
    const t1 = ts[ts.length - 1];
    let lo = Math.min(...ps);
    let hi = Math.max(...ps);
    const pad = (hi - lo || hi * 0.01) * 0.08;
    lo -= pad;
    hi += pad;
    const x = (t: number) => PAD.left + ((t - t0) / (t1 - t0 || 1)) * (W - PAD.left - PAD.right);
    const y = (p: number) => PAD.top + (1 - (p - lo) / (hi - lo)) * (H - PAD.top - PAD.bottom);
    const xy = points.map((d, i) => [x(ts[i]), y(d.p)] as const);
    const path = xy.map(([a, b], i) => `${i ? "L" : "M"}${a.toFixed(1)},${b.toFixed(1)}`).join("");
    const grid = [0.25, 0.5, 0.75].map((f) => ({ y: PAD.top + f * (H - PAD.top - PAD.bottom), v: hi - f * (hi - lo) }));
    return { xy, path, grid };
  }, [points]);

  if (!geo) {
    return (
      <div className="flex h-[260px] items-center justify-center text-sm text-muted">
        Not enough stored prices yet for this range.
      </div>
    );
  }

  const onMove = (e: React.PointerEvent<SVGSVGElement>) => {
    const rect = svgRef.current!.getBoundingClientRect();
    const vx = ((e.clientX - rect.left) / rect.width) * W;
    let best = 0;
    for (let i = 1; i < geo.xy.length; i++) {
      if (Math.abs(geo.xy[i][0] - vx) < Math.abs(geo.xy[best][0] - vx)) best = i;
    }
    setHover(best);
  };

  const first = points[0].p;
  const last = points[points.length - 1].p;
  const h = hover != null ? { pt: points[hover], xy: geo.xy[hover] } : null;

  return (
    <figure className="relative">
      <svg
        ref={svgRef}
        viewBox={`0 0 ${W} ${H}`}
        className="h-[260px] w-full touch-none"
        preserveAspectRatio="none"
        role="img"
        aria-label={`${label} price from ${formatPrice(first)} to ${formatPrice(last)}`}
        onPointerMove={onMove}
        onPointerLeave={() => setHover(null)}
      >
        {geo.grid.map((g) => (
          <line key={g.y} x1={PAD.left} x2={W - PAD.right} y1={g.y} y2={g.y} stroke="var(--line)" strokeWidth={1} strokeDasharray="2 4" vectorEffect="non-scaling-stroke" />
        ))}
        <path d={geo.path} fill="none" stroke="var(--accent)" strokeWidth={2} strokeLinejoin="round" strokeLinecap="round" vectorEffect="non-scaling-stroke" />
        {h && (
          <line x1={h.xy[0]} x2={h.xy[0]} y1={PAD.top} y2={H - PAD.bottom} stroke="var(--muted)" strokeWidth={1} vectorEffect="non-scaling-stroke" />
        )}
      </svg>
      {h && (
        <>
          <span
            className="pointer-events-none absolute h-2.5 w-2.5 -translate-x-1/2 -translate-y-1/2 rounded-full border-2 border-surface bg-accent"
            style={{ left: `${(h.xy[0] / W) * 100}%`, top: `${(h.xy[1] / H) * 100}%` }}
          />
          <div
            className="pointer-events-none absolute top-1 rounded-md border border-line bg-surface-2 px-2 py-1 text-xs shadow"
            style={{ left: `${(h.xy[0] / W) * 100}%`, transform: `translateX(${h.xy[0] > W / 2 ? "-105%" : "5%"})` }}
          >
            <div className="font-medium tabular-nums">{formatPrice(h.pt.p)}</div>
            <div className="text-muted">{formatDateTime(h.pt.t)} IST</div>
          </div>
        </>
      )}
      <div className="flex justify-between text-xs text-muted tabular-nums">
        <span>{formatDateTime(points[0].t)}</span>
        <span>{formatDateTime(points[points.length - 1].t)} IST</span>
      </div>
      <details className="mt-2 text-xs text-muted">
        <summary className="cursor-pointer">Show as table</summary>
        <table className="data mt-2">
          <thead>
            <tr><th>Time (IST)</th><th className="text-right">Avg price</th></tr>
          </thead>
          <tbody>
            {points.map((d) => (
              <tr key={d.t}><td>{formatDateTime(d.t)}</td><td className="text-right tabular-nums">{formatPrice(d.p)}</td></tr>
            ))}
          </tbody>
        </table>
      </details>
    </figure>
  );
}
