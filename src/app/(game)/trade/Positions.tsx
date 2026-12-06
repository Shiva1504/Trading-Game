"use client";

import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { formatInr, formatPct, formatPrice } from "@/lib/format";
import { positionEquity, useQuote } from "@/lib/market/hooks";
import type { OpenPosition } from "@/lib/types";
import { closePosition } from "./actions";

/**
 * Open leveraged positions at live prices. While any are open it checks every few seconds
 * whether one was closed automatically, and reloads the page data if so.
 */
export function Positions({ positions, title = "Leveraged positions" }: { positions: OpenPosition[]; title?: string }) {
  const router = useRouter();
  const ids = positions.map((p) => p.id).join(",");

  useEffect(() => {
    if (!ids) return;
    const list = ids.split(",").map(Number);
    const supabase = createClient();
    const timer = setInterval(async () => {
      if (document.visibilityState === "hidden") return;
      const { data } = await supabase.from("positions").select("id").in("id", list).eq("status", "open");
      if (data && data.length < list.length) router.refresh();
    }, 4000);
    return () => clearInterval(timer);
  }, [ids, router]);

  if (positions.length === 0) return null;
  return (
    <section className="card overflow-hidden" aria-label={title}>
      <h2 className="panel-title px-4 pt-4">{title}</h2>
      <ul className="mt-2 divide-y divide-line">
        {positions.map((p) => (
          <PositionRow key={p.id} p={p} />
        ))}
      </ul>
    </section>
  );
}

function PositionRow({ p }: { p: OpenPosition }) {
  const q = useQuote(p.instrument_id);
  const price = q?.price ?? p.entry_price;
  const equity = positionEquity(p, price);
  const pnl = equity - p.margin;
  const toLiq = price > 0 ? ((price - p.liq_price) / price) * 100 : 0;
  const [busy, start] = useTransition();
  const [error, setError] = useState<string | null>(null);
  const danger = toLiq < 5;

  return (
    <li className="grid gap-3 px-4 py-3 text-sm sm:grid-cols-[minmax(0,1fr)_auto] sm:items-center">
      <div className="min-w-0">
        <p className="font-medium">
          {p.symbol} <span className="rounded bg-accent/15 px-1.5 py-px text-xs font-semibold text-accent">{p.leverage}×</span>{" "}
          <span className="text-xs font-normal text-muted">long, {formatInr(p.margin)} margin</span>
        </p>
        <dl className="num mt-1.5 grid grid-cols-2 gap-x-4 gap-y-1 text-xs sm:grid-cols-4">
          <Item label="Entry" value={formatPrice(p.entry_price)} />
          <Item label="Closes at" value={formatPrice(p.liq_price)} tone={danger ? "text-loss" : ""} />
          <Item label="Worth now" value={formatInr(equity)} />
          <Item
            label="Profit / loss"
            value={`${pnl > 0 ? "+" : ""}${formatInr(pnl)} (${formatPct((pnl / p.margin) * 100)})`}
            tone={pnl > 0 ? "text-gain" : pnl < 0 ? "text-loss" : ""}
          />
        </dl>
        <p className={`mt-1 text-xs ${danger ? "text-loss" : "text-faint"}`}>
          {toLiq > 0 ? `A ${toLiq.toFixed(1)}% fall from here closes it and the margin is lost.` : "At the closing level."}
        </p>
        {error && <p className="mt-1 text-xs text-loss" role="alert">{error}</p>}
      </div>
      <button
        type="button"
        className="btn btn-ghost min-h-0 px-3 py-1.5 text-xs"
        disabled={busy}
        onClick={() =>
          start(async () => {
            setError(null);
            const res = await closePosition(p.id);
            if (res.error) setError(res.error);
          })
        }
      >
        {busy ? "Closing…" : "Close position"}
      </button>
    </li>
  );
}

function Item({ label, value, tone = "" }: { label: string; value: string; tone?: string }) {
  return (
    <div>
      <dt className="text-muted">{label}</dt>
      <dd className={`font-medium ${tone}`}>{value}</dd>
    </div>
  );
}
