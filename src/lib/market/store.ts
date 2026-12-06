import { createClient } from "@/lib/supabase/client";

/** One row of market_overview(): an instrument with its 24h stats. */
export type MarketRow = {
  instrument_id: number;
  symbol: string;
  name: string;
  trading_enabled: boolean;
  price: number;
  t: string;
  open_24h: number;
  high_24h: number;
  low_24h: number;
  spark: number[];
};

export type Quote = {
  price: number;
  /** Previous tick's price, for the up/down flash. */
  prev: number;
  /** Tick time in ms. */
  t: number;
  dir: 1 | -1 | 0;
};

export type Tick = { instrument_id: number; t: number; price: number };

type RawTick = { instrument_id: number; t: string; price: number | string };

export function normalizeRows(rows: unknown[]): MarketRow[] {
  return (rows as Record<string, unknown>[]).map((r) => ({
    instrument_id: Number(r.instrument_id),
    symbol: String(r.symbol),
    name: String(r.name),
    trading_enabled: Boolean(r.trading_enabled),
    price: Number(r.price),
    t: String(r.t),
    open_24h: Number(r.open_24h ?? r.price),
    high_24h: Number(r.high_24h ?? r.price),
    low_24h: Number(r.low_24h ?? r.price),
    spark: ((r.spark as (number | string)[] | null) ?? []).map(Number),
  }));
}

const POLL_MS = 1000;
const OVERVIEW_MS = 60_000;

/**
 * Live market data for one browser tab. Polls market_feed() straight from the browser
 * once a second (paused while the tab is hidden) and fans ticks out to subscribers.
 */
export class MarketStore {
  rows: MarketRow[];
  private quotes = new Map<number, Quote>();
  private listeners = new Set<() => void>();
  private tickListeners = new Set<(ticks: Tick[]) => void>();
  private since: string;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private running = false;
  private lastOverview = Date.now();
  status: "live" | "reconnecting" = "live";

  constructor(rows: MarketRow[]) {
    this.rows = rows;
    let latest = "";
    for (const r of rows) {
      this.quotes.set(r.instrument_id, { price: r.price, prev: r.price, t: Date.parse(r.t), dir: 0 });
      if (r.t > latest) latest = r.t;
    }
    this.since = latest || new Date().toISOString();
  }

  subscribe = (fn: () => void) => {
    this.listeners.add(fn);
    return () => {
      this.listeners.delete(fn);
    };
  };

  onTicks(fn: (ticks: Tick[]) => void) {
    this.tickListeners.add(fn);
    return () => {
      this.tickListeners.delete(fn);
    };
  }

  quote(id: number) {
    return this.quotes.get(id);
  }

  row(id: number) {
    return this.rows.find((r) => r.instrument_id === id);
  }

  start() {
    if (this.running) return;
    this.running = true;
    document.addEventListener("visibilitychange", this.onVisibility);
    this.schedule(0);
  }

  stop() {
    this.running = false;
    clearTimeout(this.timer);
    document.removeEventListener("visibilitychange", this.onVisibility);
  }

  private onVisibility = () => {
    if (document.visibilityState === "visible" && this.running) this.schedule(0);
  };

  private schedule(ms: number) {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => void this.poll(), ms);
  }

  private async poll() {
    if (!this.running || document.visibilityState === "hidden") return;
    const supabase = createClient();
    const started = Date.now();
    try {
      const { data, error } = await supabase.rpc("market_feed", { p_since: this.since });
      if (error) throw error;
      this.apply((data ?? []) as RawTick[]);
      this.setStatus("live");
      if (Date.now() - this.lastOverview > OVERVIEW_MS) {
        this.lastOverview = Date.now();
        const { data: rows } = await supabase.rpc("market_overview");
        if (rows) {
          this.rows = normalizeRows(rows);
          this.emit();
        }
      }
    } catch {
      this.setStatus("reconnecting");
    }
    this.schedule(Math.max(150, POLL_MS - (Date.now() - started)));
  }

  private setStatus(s: MarketStore["status"]) {
    if (this.status !== s) {
      this.status = s;
      this.emit();
    }
  }

  private apply(raw: RawTick[]) {
    if (!raw.length) return;
    const ticks: Tick[] = raw.map((r) => ({
      instrument_id: Number(r.instrument_id),
      t: Date.parse(r.t),
      price: Number(r.price),
    }));
    for (const tk of ticks) {
      const q = this.quotes.get(tk.instrument_id);
      if (q && tk.t <= q.t) continue;
      const prev = q?.price ?? tk.price;
      this.quotes.set(tk.instrument_id, {
        price: tk.price,
        prev,
        t: tk.t,
        dir: tk.price > prev ? 1 : tk.price < prev ? -1 : 0,
      });
    }
    this.since = raw[raw.length - 1].t;
    for (const fn of this.tickListeners) fn(ticks);
    this.emit();
  }

  private emit() {
    for (const fn of this.listeners) fn();
  }
}
