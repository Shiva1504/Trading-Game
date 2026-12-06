"use client";

import Link from "next/link";
import { formatInr, formatPct, formatPriceNum, formatQty } from "@/lib/format";
import { useQuote } from "@/lib/market/hooks";

/** The player's holding in this coin, valued at the live price. */
export function Position({ id, symbol, quantity, costBasis }: { id: number; symbol: string; quantity: number; costBasis: number }) {
  const q = useQuote(id);
  const price = q?.price ?? 0;
  const value = quantity * price;
  const pnl = value - costBasis;
  const pct = costBasis ? (pnl / costBasis) * 100 : 0;
  return (
    <section className="card p-4" aria-label={`Your ${symbol} position`}>
      <div className="flex items-center justify-between">
        <h2 className="panel-title">Your {symbol}</h2>
        <Link href="/history" className="text-xs text-muted hover:text-foreground">Order history</Link>
      </div>
      {quantity > 0 ? (
        <dl className="mt-3 grid grid-cols-2 gap-x-4 gap-y-3 text-sm sm:grid-cols-4">
          <Item label="Units" value={formatQty(quantity)} />
          <Item label="Average cost" value={`₹${formatPriceNum(costBasis / quantity)}`} />
          <Item label="Value now" value={formatInr(value)} />
          <Item
            label="Profit / loss"
            value={`${pnl > 0 ? "+" : ""}${formatInr(pnl)} (${formatPct(pct)})`}
            tone={pnl > 0 ? "text-gain" : pnl < 0 ? "text-loss" : ""}
          />
        </dl>
      ) : (
        <p className="mt-2 text-sm text-muted">You hold no {symbol}. Prices move both ways; the game never tells you what to buy.</p>
      )}
    </section>
  );
}

function Item({ label, value, tone = "" }: { label: string; value: string; tone?: string }) {
  return (
    <div>
      <dt className="text-xs text-muted">{label}</dt>
      <dd className={`num mt-0.5 font-medium ${tone}`}>{value}</dd>
    </div>
  );
}
