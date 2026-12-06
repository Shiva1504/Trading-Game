import Link from "next/link";
import { getPlayer, getSettings } from "@/lib/game";
import { ageLabel, formatPrice } from "@/lib/format";
import type { Instrument, LatestPrice } from "@/lib/types";

export default async function TradePage() {
  const { supabase } = await getPlayer();
  const settings = await getSettings();
  const [{ data: instruments }, { data: prices }] = await Promise.all([
    supabase.from("instruments").select("*").order("id").returns<Instrument[]>(),
    supabase.from("latest_prices").select("*").returns<LatestPrice[]>(),
  ]);
  const byId = new Map((prices ?? []).map((p) => [p.instrument_id, p]));
  const maxAgeMs = (settings.max_price_age_seconds ?? 300) * 1000;
  const now = Date.now();

  return (
    <div className="space-y-4">
      <div>
        <h1 className="text-2xl font-semibold">Markets</h1>
        <p className="text-sm text-muted">
          Real crypto prices in INR, refreshed by the server. Orders fill at the stored price with a{" "}
          {((settings.trade_fee_rate ?? 0.001) * 100).toFixed(1)}% simulated fee.
        </p>
      </div>
      <div className="card overflow-x-auto">
        <table className="data">
          <thead>
            <tr>
              <th>Instrument</th>
              <th className="text-right">Price (INR)</th>
              <th>Updated</th>
              <th>Status</th>
            </tr>
          </thead>
          <tbody>
            {(instruments ?? []).map((i) => {
              const p = byId.get(i.id);
              const stale = !p || now - new Date(p.fetched_at).getTime() > maxAgeMs;
              return (
                <tr key={i.id} className="hover:bg-surface-2">
                  <td>
                    <Link href={`/trade/${i.symbol}`} className="font-medium">
                      {i.symbol} <span className="text-muted font-normal">{i.name}</span>
                    </Link>
                  </td>
                  <td className="text-right tabular-nums">{p ? formatPrice(p.price_inr) : "—"}</td>
                  <td className="text-muted">{p ? ageLabel(p.fetched_at, now) : "no price yet"}</td>
                  <td>
                    {!i.trading_enabled ? (
                      <span className="text-loss">Paused</span>
                    ) : stale ? (
                      <span className="text-accent">Waiting for fresh price</span>
                    ) : (
                      <Link href={`/trade/${i.symbol}`} className="text-gain">Trade →</Link>
                    )}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </div>
  );
}
