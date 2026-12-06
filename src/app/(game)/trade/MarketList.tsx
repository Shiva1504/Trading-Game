"use client";

import Link from "next/link";
import { formatPriceNum } from "@/lib/format";
import { useMarketRows } from "@/lib/market/hooks";
import { ChangePill, CoinBadge, LivePrice, Sparkline } from "@/components/market/Live";

/** Every instrument with live price, 24h change and sparkline. Rows link to the trade screen. */
export function MarketList() {
  const rows = useMarketRows();
  return (
    <div className="card overflow-hidden">
      <div className="hidden grid-cols-[minmax(0,1.6fr)_1fr_7rem_7rem_1fr_1fr] items-center gap-4 border-b border-line px-4 py-2.5 text-xs text-muted md:grid">
        <span>Coin</span>
        <span className="text-right">Price (₹)</span>
        <span className="text-right">24h change</span>
        <span className="text-center">24h chart</span>
        <span className="text-right">24h high</span>
        <span className="text-right">24h low</span>
      </div>
      <ul>
        {rows.map((r) => (
          <li key={r.instrument_id} className="border-b border-line last:border-b-0">
            <Link
              href={`/trade/${r.symbol}`}
              className="grid grid-cols-[minmax(0,1fr)_auto] items-center gap-x-3 px-3 py-3 hover:bg-surface-2 sm:px-4 md:grid-cols-[minmax(0,1.6fr)_1fr_7rem_7rem_1fr_1fr] md:gap-4"
            >
              <span className="flex min-w-0 items-center gap-3">
                <CoinBadge symbol={r.symbol} />
                <span className="min-w-0">
                  <span className="block font-semibold">
                    {r.symbol}
                    <span className="font-normal text-muted">/INR</span>
                  </span>
                  <span className="block truncate text-xs text-muted">
                    {r.name}
                    {!r.trading_enabled && <span className="ml-2 text-loss">Paused</span>}
                  </span>
                </span>
              </span>
              {/* Phone: price above change, right-aligned */}
              <span className="flex flex-col items-end gap-1 md:contents">
                <span className="md:flex md:justify-end">
                  <LivePrice id={r.instrument_id} fallback={r.price} rupee={false} className="px-1 text-[15px] font-semibold" />
                </span>
                <span className="md:flex md:justify-end">
                  <ChangePill id={r.instrument_id} />
                </span>
              </span>
              <span className="hidden justify-center md:flex">
                <Sparkline id={r.instrument_id} />
              </span>
              <span className="num hidden text-right text-sm text-muted md:block">{formatPriceNum(r.high_24h)}</span>
              <span className="num hidden text-right text-sm text-muted md:block">{formatPriceNum(r.low_24h)}</span>
            </Link>
          </li>
        ))}
      </ul>
    </div>
  );
}

/** Horizontal strip of every instrument for quick switching on the trade screen. */
export function TickerStrip({ current }: { current: string }) {
  const rows = useMarketRows();
  return (
    <nav className="no-scrollbar -mx-3 flex gap-2 overflow-x-auto px-3 pb-1 sm:-mx-5 sm:px-5" aria-label="Switch coin">
      {rows.map((r) => (
        <Link
          key={r.instrument_id}
          href={`/trade/${r.symbol}`}
          aria-current={r.symbol === current ? "page" : undefined}
          className="flex shrink-0 items-center gap-2 rounded-xl border border-line bg-surface px-3 py-2 text-sm aria-[current=page]:border-accent/70 aria-[current=page]:bg-surface-2"
          replace
          scroll={false}
        >
          <span className="font-semibold">{r.symbol}</span>
          <LivePrice id={r.instrument_id} fallback={r.price} rupee={false} className="text-xs" />
        </Link>
      ))}
    </nav>
  );
}
