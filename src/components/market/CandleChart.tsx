"use client";

import { useEffect, useRef, useState } from "react";
import type { IChartApi, ISeriesApi, UTCTimestamp } from "lightweight-charts";
import { createClient } from "@/lib/supabase/client";
import { formatPriceNum, priceDecimals } from "@/lib/format";
import { useMarketStore } from "@/lib/market/hooks";

export type Candle = { time: number; open: number; high: number; low: number; close: number };

/** Timeframes: candle size in seconds and how many to load. 1 = live tick line. */
export const TIMEFRAMES = [
  { key: "1s", tf: 1, limit: 600, label: "Live" },
  { key: "1m", tf: 60, limit: 360, label: "1m" },
  { key: "5m", tf: 300, limit: 288, label: "5m" },
  { key: "15m", tf: 900, limit: 288, label: "15m" },
  { key: "1h", tf: 3600, limit: 336, label: "1H" },
  { key: "4h", tf: 14400, limit: 180, label: "4H" },
  { key: "1d", tf: 86400, limit: 60, label: "1D" },
] as const;
export type TimeframeKey = (typeof TIMEFRAMES)[number]["key"];

// The chart library draws times as UTC; shifting by +5:30 makes its labels IST.
const IST = 19800;

type Row = { bucket: string; open: number | string; high: number | string; low: number | string; close: number | string };

export function toCandles(rows: Row[]): Candle[] {
  return rows.map((r) => ({
    time: Math.floor(Date.parse(r.bucket) / 1000) + IST,
    open: Number(r.open),
    high: Number(r.high),
    low: Number(r.low),
    close: Number(r.close),
  }));
}

const css = (name: string) =>
  typeof window === "undefined" ? "#888" : getComputedStyle(document.documentElement).getPropertyValue(name).trim();

export function CandleChart({
  instrumentId,
  symbol,
  initial,
  initialTf = "1m",
}: {
  instrumentId: number;
  symbol: string;
  initial: Candle[];
  initialTf?: TimeframeKey;
}) {
  const store = useMarketStore();
  const box = useRef<HTMLDivElement>(null);
  const legend = useRef<HTMLDivElement>(null);
  const chartRef = useRef<IChartApi | null>(null);
  const seriesRef = useRef<ISeriesApi<"Candlestick"> | ISeriesApi<"Area"> | null>(null);
  const lastRef = useRef<Candle | null>(null);
  const [tfKey, setTfKey] = useState<TimeframeKey>(initialTf);
  const [loading, setLoading] = useState(false);
  const tf = TIMEFRAMES.find((t) => t.key === tfKey)!;

  // Create the chart once, and rebuild the series when the timeframe changes.
  useEffect(() => {
    let disposed = false;
    let unsubTicks: (() => void) | undefined;
    const el = box.current!;

    (async () => {
      const lc = await import("lightweight-charts");
      if (disposed) return;
      const decimals = priceDecimals(initial.at(-1)?.close ?? store.quote(instrumentId)?.price ?? 100);
      const chart = lc.createChart(el, {
        autoSize: true,
        layout: {
          background: { type: lc.ColorType.Solid, color: "transparent" },
          textColor: css("--muted"),
          fontFamily: getComputedStyle(document.body).fontFamily,
          fontSize: 11,
          attributionLogo: true,
        },
        grid: {
          vertLines: { color: "rgba(136,146,168,0.07)" },
          horzLines: { color: "rgba(136,146,168,0.07)" },
        },
        rightPriceScale: { borderColor: css("--line"), scaleMargins: { top: 0.12, bottom: 0.08 } },
        timeScale: {
          borderColor: css("--line"),
          timeVisible: true,
          secondsVisible: tf.tf === 1,
          rightOffset: 4,
          barSpacing: tf.tf === 1 ? 3 : 7,
        },
        crosshair: {
          mode: lc.CrosshairMode.Normal,
          vertLine: { color: "rgba(231,235,243,0.35)", labelBackgroundColor: css("--surface-3") },
          horzLine: { color: "rgba(231,235,243,0.35)", labelBackgroundColor: css("--surface-3") },
        },
        localization: { priceFormatter: (p: number) => formatPriceNum(p), locale: "en-IN" },
        handleScale: { axisPressedMouseMove: true, mouseWheel: true, pinch: true },
      });
      chartRef.current = chart;
      const priceFormat = { type: "price" as const, precision: decimals, minMove: 1 / 10 ** decimals };

      const series =
        tf.tf === 1
          ? chart.addSeries(lc.AreaSeries, {
              lineColor: css("--accent"),
              topColor: "rgba(245,165,36,0.28)",
              bottomColor: "rgba(245,165,36,0.01)",
              lineWidth: 2,
              priceFormat,
              lastPriceAnimation: 1,
            })
          : chart.addSeries(lc.CandlestickSeries, {
              upColor: css("--gain"),
              downColor: css("--loss"),
              borderUpColor: css("--gain"),
              borderDownColor: css("--loss"),
              wickUpColor: css("--gain"),
              wickDownColor: css("--loss"),
              priceFormat,
            });
      seriesRef.current = series;

      const showLegend = (c: Candle | null) => {
        if (!legend.current) return;
        if (!c) {
          legend.current.textContent = "";
          return;
        }
        legend.current.textContent =
          tf.tf === 1
            ? `${symbol}  ${formatPriceNum(c.close)}`
            : `O ${formatPriceNum(c.open)}  H ${formatPriceNum(c.high)}  L ${formatPriceNum(c.low)}  C ${formatPriceNum(c.close)}`;
      };

      // Load data for this timeframe (the initial 1m set came with the page).
      let data: Candle[] = tfKey === initialTf ? initial : [];
      if (!data.length) {
        setLoading(true);
        const { data: rows } = await createClient().rpc("market_candles", {
          p_instrument_id: instrumentId,
          p_tf: tf.tf,
          p_limit: tf.limit,
        });
        if (disposed) return;
        data = toCandles((rows ?? []) as Row[]);
        setLoading(false);
      }
      if (tf.tf === 1) {
        series.setData(data.map((c) => ({ time: c.time as UTCTimestamp, value: c.close })) as never);
      } else {
        series.setData(data.map((c) => ({ ...c, time: c.time as UTCTimestamp })) as never);
      }
      lastRef.current = data.at(-1) ?? null;
      showLegend(lastRef.current);
      chart.timeScale().scrollToRealTime();

      chart.subscribeCrosshairMove((param) => {
        const d = param.seriesData.get(series) as
          | { open?: number; high?: number; low?: number; close?: number; value?: number }
          | undefined;
        if (!d) return showLegend(lastRef.current);
        const v = d.value ?? d.close ?? 0;
        showLegend({ time: 0, open: d.open ?? v, high: d.high ?? v, low: d.low ?? v, close: v });
      });

      // Live: fold each tick into the last candle (or start a new one).
      unsubTicks = store.onTicks((ticks) => {
        for (const tk of ticks) {
          if (tk.instrument_id !== instrumentId) continue;
          const sec = Math.floor(tk.t / 1000) + IST;
          const bucket = Math.floor(sec / tf.tf) * tf.tf;
          const last = lastRef.current;
          if (last && bucket < last.time) continue;
          const next: Candle =
            last && bucket === last.time
              ? { ...last, high: Math.max(last.high, tk.price), low: Math.min(last.low, tk.price), close: tk.price }
              : { time: bucket, open: last?.close ?? tk.price, high: tk.price, low: tk.price, close: tk.price };
          next.high = Math.max(next.high, next.open);
          next.low = Math.min(next.low, next.open);
          lastRef.current = next;
          if (tf.tf === 1) series.update({ time: next.time as UTCTimestamp, value: next.close } as never);
          else series.update({ ...next, time: next.time as UTCTimestamp } as never);
        }
        showLegend(lastRef.current);
      });
    })();

    return () => {
      disposed = true;
      unsubTicks?.();
      chartRef.current?.remove();
      chartRef.current = null;
      seriesRef.current = null;
    };
    // Rebuild only when the instrument or timeframe changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [instrumentId, tfKey]);

  return (
    <div className="flex h-full flex-col">
      <div className="flex items-center justify-between gap-2 px-3 pt-3 sm:px-4">
        <div className="seg no-scrollbar max-w-full overflow-x-auto" role="tablist" aria-label="Chart timeframe">
          {TIMEFRAMES.map((t) => (
            <button
              key={t.key}
              role="tab"
              aria-selected={t.key === tfKey}
              onClick={() => setTfKey(t.key)}
            >
              {t.label}
            </button>
          ))}
        </div>
        {loading && <span className="text-xs text-muted">Loading…</span>}
      </div>
      <div
        ref={legend}
        className="num pointer-events-none mt-2 min-h-4 truncate px-3 text-[11px] text-muted sm:px-4"
        aria-hidden
      />
      <div
        ref={box}
        className="relative min-h-0 flex-1"
        role="img"
        aria-label={`${symbol} price chart, ${tf.label} candles, simulated prices`}
      />
    </div>
  );
}
