import Link from "next/link";
import { Money } from "@/components/Money";
import { getPlayer, getSummary } from "@/lib/game";
import { formatPrice, formatQty, toNum } from "@/lib/format";
import type { Holding, Instrument, LatestPrice } from "@/lib/types";

export default async function PortfolioPage() {
  const { supabase, account } = await getPlayer();
  const summary = await getSummary();
  const [{ data: holdings }, { data: instruments }, { data: prices }] = await Promise.all([
    supabase.from("holdings").select("*").eq("account_id", account.id).returns<Holding[]>(),
    supabase.from("instruments").select("*").returns<Instrument[]>(),
    supabase.from("latest_prices").select("*").returns<LatestPrice[]>(),
  ]);
  const inst = new Map((instruments ?? []).map((i) => [i.id, i]));
  const price = new Map((prices ?? []).map((p) => [p.instrument_id, toNum(p.price_inr)]));

  const rows = (holdings ?? [])
    .map((h) => {
      const p = price.get(h.instrument_id) ?? 0;
      const value = toNum(h.quantity) * p;
      return { h, i: inst.get(h.instrument_id)!, p, value, pl: value - toNum(h.cost_basis) };
    })
    .sort((a, b) => b.value - a.value);

  const tiles: [string, number | string, string][] = [
    ["Cash", summary.cash, "Spendable game cash"],
    ["Holdings", summary.holdings_value, "At the latest stored prices"],
    ["Debt", summary.debt, "Owed to the in-game bank"],
    ["Net worth", summary.net_worth, "Cash + holdings − debt"],
  ];

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold">Portfolio</h1>
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {tiles.map(([label, value, hint]) => (
          <div key={label} className="card p-4">
            <p className="text-xs uppercase tracking-wider text-muted">{label}</p>
            <p className="mt-1 text-xl font-semibold">
              <Money value={value} />
            </p>
            <p className="mt-1 text-xs text-muted">{hint}</p>
          </div>
        ))}
      </div>

      <section className="card overflow-x-auto">
        <table className="data">
          <thead>
            <tr>
              <th>Instrument</th>
              <th className="text-right">Units</th>
              <th className="text-right">Price</th>
              <th className="text-right">Cost (incl. fees)</th>
              <th className="text-right">Value</th>
              <th className="text-right">Profit / loss</th>
            </tr>
          </thead>
          <tbody>
            {rows.length === 0 && (
              <tr>
                <td colSpan={6} className="text-center text-muted">
                  No holdings yet. <Link href="/trade" className="text-accent">Browse markets</Link>
                </td>
              </tr>
            )}
            {rows.map(({ h, i, p, value, pl }) => (
              <tr key={h.instrument_id}>
                <td>
                  <Link href={`/trade/${i.symbol}`} className="font-medium">{i.symbol}</Link>{" "}
                  <span className="text-muted">{i.name}</span>
                </td>
                <td className="text-right tabular-nums">{formatQty(h.quantity)}</td>
                <td className="text-right tabular-nums">{formatPrice(p)}</td>
                <td className="text-right"><Money value={h.cost_basis} compact /></td>
                <td className="text-right"><Money value={value} compact /></td>
                <td className="text-right">
                  <Money value={pl} signed compact />
                  <span className="ml-1 text-xs text-muted">
                    {toNum(h.cost_basis) > 0 ? `${((pl / toNum(h.cost_basis)) * 100).toFixed(1)}%` : ""}
                  </span>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
      <p className="text-xs text-muted">
        Values use the latest stored price and move with the market. Past results in this game say
        nothing about real markets.
      </p>
    </div>
  );
}
