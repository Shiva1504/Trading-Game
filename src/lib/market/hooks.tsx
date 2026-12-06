"use client";

import { createContext, useContext, useEffect, useState, useSyncExternalStore } from "react";
import { MarketStore, type MarketRow, type Quote } from "./store";

const MarketContext = createContext<MarketStore | null>(null);

export function MarketProvider({ rows, children }: { rows: MarketRow[]; children: React.ReactNode }) {
  const [store] = useState(() => new MarketStore(rows));
  useEffect(() => {
    store.start();
    return () => store.stop();
  }, [store]);
  return <MarketContext.Provider value={store}>{children}</MarketContext.Provider>;
}

export function useMarketStore() {
  const store = useContext(MarketContext);
  if (!store) throw new Error("MarketProvider missing");
  return store;
}

/** Latest quote for one instrument; re-renders on every tick. */
export function useQuote(id: number): Quote | undefined {
  const store = useMarketStore();
  return useSyncExternalStore(store.subscribe, () => store.quote(id), () => store.quote(id));
}

/** All instruments with their 24h stats (refreshed every minute). */
export function useMarketRows(): MarketRow[] {
  const store = useMarketStore();
  return useSyncExternalStore(store.subscribe, () => store.rows, () => store.rows);
}

export function useFeedStatus() {
  const store = useMarketStore();
  return useSyncExternalStore(store.subscribe, () => store.status, () => store.status);
}

/** What open leveraged positions are worth at live prices: margin + profit, never below 0. */
export function positionEquity(p: { margin: number; quantity: number; entry_price: number }, price: number) {
  return Math.max(0, p.margin + Math.round(p.quantity * (price - p.entry_price) * 100) / 100);
}

export function usePositionsValue(
  positions: { instrument_id: number; margin: number; quantity: number; entry_price: number }[],
) {
  const store = useMarketStore();
  const compute = () =>
    Math.round(
      positions.reduce((sum, p) => {
        const price = store.quote(p.instrument_id)?.price;
        return sum + (price ? positionEquity(p, price) : p.margin);
      }, 0) * 100,
    ) / 100;
  return useSyncExternalStore(store.subscribe, compute, compute);
}

/** Sum of quantity × live price for the given holdings. */
export function useHoldingsValue(holdings: { instrument_id: number; quantity: number }[]) {
  const store = useMarketStore();
  const compute = () =>
    Math.round(
      holdings.reduce((sum, h) => sum + h.quantity * (store.quote(h.instrument_id)?.price ?? 0), 0) * 100,
    ) / 100;
  return useSyncExternalStore(store.subscribe, compute, compute);
}
