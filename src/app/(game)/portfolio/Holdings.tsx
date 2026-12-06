"use client";

import Link from "next/link";
import { CoinBadge, LivePrice } from "@/components/market/Live";
import { formatInr, formatPct, formatQty } from "@/lib/format";
import { useQuote } from "@/lib/market/hooks";
import type { PlayerHolding } from "@/lib/game";

/** Holdings with live value and profit/loss. Card rows on phones, a grid on desktop. */
export function Holdings({ holdings }: { holdings: PlayerHolding[] }) {
  if (holdings.length === 0) {
    return (
      <div className="card px-4 py-10 text-center">
        <p className="font-medium">You hold no coins yet.</p>
        <p className="mt-1 text-sm text-muted">Pick a market to place your first order.</p>
        <Link href="/trade" className="btn btn-primary mt-4">Browse markets</Link>
      </div>
    );
  }
  return (
    <section className="card overflow-hidden">
      <div className="hidden grid-cols-[minmax(0,1.4fr)_1fr_1fr_1fr_1.2fr] gap-4 border-b border-line px-4 py-2.5 text-xs text-muted md:grid">
        <span>Coin</span>
        <span className="text-right">Units</span>
        <span className="text-right">Price (₹)</span>
        <span className="text-right">Value</span>
        <span className="text-right">Profit / loss</span>
      </div>
      <ul>
        {holdings.map((h) => (
          <HoldingRow key={h.instrument_id} h={h} />
        ))}
      </ul>
    </section>
  );
}

function HoldingRow({ h }: { h: PlayerHolding }) {
  const q = useQuote(h.instrument_id);
  const value = h.quantity * (q?.price ?? 0);
  const pnl = value - h.cost_basis;
  const tone = pnl > 0 ? "text-gain" : pnl < 0 ? "text-loss" : "";
  return (
    <li className="border-b border-line last:border-b-0">
      <Link
        href={`/trade/${h.symbol}`}
        className="grid grid-cols-[minmax(0,1fr)_auto] items-center gap-x-3 gap-y-1 px-3 py-3 hover:bg-surface-2 sm:px-4 md:grid-cols-[minmax(0,1.4fr)_1fr_1fr_1fr_1.2fr] md:gap-4"
      >
        <span className="flex min-w-0 items-center gap-3">
          <CoinBadge symbol={h.symbol} />
          <span className="min-w-0">
            <span className="block font-semibold">{h.symbol}</span>
            <span className="num block truncate text-xs text-muted md:hidden">
              {formatQty(h.quantity)} units
            </span>
            <span className="hidden truncate text-xs text-muted md:block">{h.name}</span>
          </span>
        </span>
        <span className="num hidden text-right md:block">{formatQty(h.quantity)}</span>
        <span className="hidden text-right md:block">
          <LivePrice id={h.instrument_id} rupee={false} className="px-1" />
        </span>
        <span className="flex flex-col items-end md:contents">
          <span className="num font-semibold md:text-right md:font-normal">{formatInr(value)}</span>
          <span className={`num text-xs md:text-right md:text-sm ${tone}`}>
            {pnl > 0 ? "+" : ""}
            {formatInr(pnl)} ({formatPct(h.cost_basis ? (pnl / h.cost_basis) * 100 : 0)})
          </span>
        </span>
      </Link>
    </li>
  );
}
