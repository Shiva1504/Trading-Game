"use client";

import { useEffect, useRef } from "react";
import type { UTCTimestamp } from "lightweight-charts";
import { formatPriceNum } from "@/lib/format";

// The chart library draws times as UTC; shifting by +5:30 makes its labels IST.
const IST = 19800;

const css = (name: string) => getComputedStyle(document.documentElement).getPropertyValue(name).trim();

/** Debt after each change this season, drawn as steps (debt jumps, it does not glide). */
export function DebtChart({ points }: { points: { t: string; debt: number }[] }) {
  const box = useRef<HTMLDivElement>(null);

  useEffect(() => {
    let disposed = false;
    let remove: (() => void) | undefined;
    (async () => {
      const lc = await import("lightweight-charts");
      if (disposed || !box.current) return;
      const chart = lc.createChart(box.current, {
        autoSize: true,
        layout: {
          background: { type: lc.ColorType.Solid, color: "transparent" },
          textColor: css("--muted"),
          fontFamily: getComputedStyle(document.body).fontFamily,
          fontSize: 11,
          attributionLogo: true,
        },
        grid: { vertLines: { visible: false }, horzLines: { color: "rgba(136,146,168,0.07)" } },
        rightPriceScale: { borderColor: css("--line"), scaleMargins: { top: 0.15, bottom: 0.05 } },
        timeScale: { borderColor: css("--line"), timeVisible: true },
        localization: { priceFormatter: (p: number) => `₹${formatPriceNum(p)}`, locale: "en-IN" },
        handleScroll: false,
        handleScale: false,
      });
      remove = () => chart.remove();
      const series = chart.addSeries(lc.AreaSeries, {
        lineColor: css("--accent"),
        topColor: "rgba(245,165,36,0.22)",
        bottomColor: "rgba(245,165,36,0.02)",
        lineWidth: 2,
        lineType: lc.LineType.WithSteps,
        priceFormat: { type: "price", precision: 2, minMove: 0.01 },
      });
      // One point per second at most: several ledger rows in the same second keep the last.
      const bySec = new Map<number, number>();
      for (const p of points) bySec.set(Math.floor(Date.parse(p.t) / 1000) + IST, p.debt);
      const now = Math.floor(Date.now() / 1000) + IST;
      const last = points.at(-1);
      if (last && !bySec.has(now)) bySec.set(now, last.debt);
      series.setData(
        [...bySec].sort((a, b) => a[0] - b[0]).map(([time, value]) => ({ time: time as UTCTimestamp, value })),
      );
      chart.timeScale().fitContent();
    })();
    return () => {
      disposed = true;
      remove?.();
    };
  }, [points]);

  return <div ref={box} className="h-56 w-full" role="img" aria-label="Debt over this season" />;
}
