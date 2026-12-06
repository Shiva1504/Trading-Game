"use client";

import { formatPct, formatPriceNum } from "@/lib/format";
import { useMarketRows } from "@/lib/market/hooks";
import { CoinBadge, FeedStatus, LivePrice, useChange24 } from "@/components/market/Live";

/** Pair name, the big live price and the 24h stats row. */
export function PairHeader({ id, symbol, name }: { id: number; symbol: string; name: string }) {
  const { abs, pct, price } = useChange24(id);
  const row = useMarketRows().find((r) => r.instrument_id === id);
  const up = pct >= 0;
  const high = Math.max(row?.high_24h ?? price, price);
  const low = Math.min(row?.low_24h ?? price, price);
  return (
    <div className="flex flex-wrap items-end justify-between gap-x-8 gap-y-3 px-3 pt-3 sm:px-4 sm:pt-4">
      <div className="min-w-0">
        <div className="flex items-center gap-2.5">
          <CoinBadge symbol={symbol} size={30} />
          <h1 className="text-lg font-semibold">
            {symbol}
            <span className="font-normal text-muted">/INR</span>
          </h1>
          <span className="hidden text-sm text-muted sm:inline">{name}</span>
        </div>
        <div className="mt-2 flex flex-wrap items-baseline gap-x-3 gap-y-1">
          <LivePrice id={id} className="-ml-1 px-1 text-[2rem] leading-none font-semibold tracking-tight sm:text-[2.4rem]" />
          <span className={`num text-sm font-medium ${up ? "text-gain" : "text-loss"}`}>
            {abs >= 0 ? "+" : "−"}
            {formatPriceNum(Math.abs(abs))} ({formatPct(pct)})
          </span>
        </div>
        <div className="mt-2 lg:hidden">
          <FeedStatus />
        </div>
      </div>
      <dl className="grid grid-cols-3 gap-x-6 pb-1 text-xs sm:gap-x-8">
        <div>
          <dt className="text-muted">24h high</dt>
          <dd className="num mt-0.5 text-sm">{formatPriceNum(high)}</dd>
        </div>
        <div>
          <dt className="text-muted">24h low</dt>
          <dd className="num mt-0.5 text-sm">{formatPriceNum(low)}</dd>
        </div>
        <div>
          <dt className="text-muted">24h open</dt>
          <dd className="num mt-0.5 text-sm">{formatPriceNum(row?.open_24h ?? price)}</dd>
        </div>
      </dl>
    </div>
  );
}
