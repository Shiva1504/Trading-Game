"use client";

import { formatPct, formatPriceNum } from "@/lib/format";
import { useFeedStatus, useMarketRows, useQuote } from "@/lib/market/hooks";

/** Live price that flashes green/red on each tick and takes the colour of the last move. */
export function LivePrice({
  id,
  fallback,
  className = "",
  rupee = true,
}: {
  id: number;
  fallback?: number;
  className?: string;
  rupee?: boolean;
}) {
  const q = useQuote(id);
  const price = q?.price ?? fallback ?? 0;
  const dir = q?.dir ?? 0;
  const tone = dir > 0 ? "text-gain" : dir < 0 ? "text-loss" : "";
  return (
    <span
      key={q?.t}
      className={`num rounded-md transition-colors ${tone} ${dir > 0 ? "flash-up" : dir < 0 ? "flash-down" : ""} ${className}`}
    >
      {rupee && "₹"}
      {formatPriceNum(price)}
    </span>
  );
}

/** 24h change against the price 24 hours ago. */
export function useChange24(id: number) {
  const q = useQuote(id);
  const row = useMarketRows().find((r) => r.instrument_id === id);
  const price = q?.price ?? row?.price ?? 0;
  const open = row?.open_24h || price;
  return { price, open, pct: open ? ((price - open) / open) * 100 : 0, abs: price - open };
}

export function ChangePill({ id, solid = false, className = "" }: { id: number; solid?: boolean; className?: string }) {
  const { pct } = useChange24(id);
  const up = pct >= 0;
  const tone = solid
    ? up
      ? "bg-gain text-[#03170f]"
      : "bg-loss text-[#210406]"
    : up
      ? "bg-gain-soft text-gain"
      : "bg-loss-soft text-loss";
  return (
    <span className={`num inline-flex min-w-[4.6rem] justify-center rounded-md px-2 py-1 text-xs font-semibold ${tone} ${className}`}>
      {up ? "▲" : "▼"} {formatPct(Math.abs(pct)).replace(/^[+−]/, "")}
    </span>
  );
}

/** 24h sparkline (30-minute closes) whose last point follows the live price. */
export function Sparkline({ id, width = 96, height = 32 }: { id: number; width?: number; height?: number }) {
  const row = useMarketRows().find((r) => r.instrument_id === id);
  const q = useQuote(id);
  const pts = [...(row?.spark ?? [])];
  if (q) pts.push(q.price);
  if (pts.length < 2) return <svg width={width} height={height} aria-hidden />;
  const min = Math.min(...pts);
  const max = Math.max(...pts);
  const span = max - min || 1;
  const x = (i: number) => (i / (pts.length - 1)) * (width - 2) + 1;
  const y = (v: number) => height - 2 - ((v - min) / span) * (height - 4);
  const d = pts.map((v, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join("");
  const up = pts[pts.length - 1] >= pts[0];
  const color = up ? "var(--gain)" : "var(--loss)";
  return (
    <svg width={width} height={height} viewBox={`0 0 ${width} ${height}`} aria-hidden>
      <path d={`${d}L${x(pts.length - 1)},${height}L1,${height}Z`} fill={color} opacity={0.12} />
      <path d={d} fill="none" stroke={color} strokeWidth={1.5} strokeLinejoin="round" />
    </svg>
  );
}

/** "Live" dot for the simulated feed; turns amber while reconnecting. */
export function FeedStatus({ className = "" }: { className?: string }) {
  const status = useFeedStatus();
  const live = status === "live";
  return (
    <span className={`inline-flex items-center gap-1.5 text-xs text-muted ${className}`} role="status">
      <span className="relative flex h-2 w-2">
        {live && <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-gain opacity-50 motion-reduce:hidden" />}
        <span className={`relative inline-flex h-2 w-2 rounded-full ${live ? "bg-gain" : "bg-accent"}`} />
      </span>
      {live ? "Simulated market, live" : "Reconnecting…"}
    </span>
  );
}

/** Round badge with the instrument's symbol, used in lists. */
export function CoinBadge({ symbol, size = 36 }: { symbol: string; size?: number }) {
  return (
    <span
      className="inline-flex shrink-0 items-center justify-center rounded-full border border-line-strong bg-surface-3 font-semibold text-foreground"
      style={{ width: size, height: size, fontSize: size * (symbol.length > 3 ? 0.27 : 0.32) }}
      aria-hidden
    >
      {symbol}
    </span>
  );
}
