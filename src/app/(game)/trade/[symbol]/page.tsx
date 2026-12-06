import Link from "next/link";
import { notFound } from "next/navigation";
import { Money } from "@/components/Money";
import { getPlayer, getSettings } from "@/lib/game";
import { ageLabel, formatDateTime, formatPrice, formatQty } from "@/lib/format";
import type { Holding, Instrument, LatestPrice } from "@/lib/types";
import { PriceChart, type Point } from "@/components/PriceChart";
import { OrderForm } from "./OrderForm";

const RANGES = { "1h": 1, "24h": 24, "7d": 24 * 7, "30d": 24 * 30 } as const;
type Range = keyof typeof RANGES;

export default async function InstrumentPage({ params, searchParams }: PageProps<"/trade/[symbol]">) {
  const { symbol } = await params;
  const { range: rawRange } = await searchParams;
  const range: Range = typeof rawRange === "string" && rawRange in RANGES ? (rawRange as Range) : "24h";
  const { supabase, account } = await getPlayer();
  const settings = await getSettings();

  const { data: inst } = await supabase
    .from("instruments")
    .select("*")
    .eq("symbol", symbol.toUpperCase())
    .maybeSingle<Instrument>();
  if (!inst) notFound();

  const [{ data: price }, { data: holding }, { data: history }] = await Promise.all([
    supabase.from("latest_prices").select("*").eq("instrument_id", inst.id).maybeSingle<LatestPrice>(),
    supabase
      .from("holdings")
      .select("*")
      .eq("account_id", account.id)
      .eq("instrument_id", inst.id)
      .maybeSingle<Holding>(),
    supabase.rpc("price_history", { p_instrument_id: inst.id, p_hours: RANGES[range], p_points: 120 }),
  ]);
  const points: Point[] = ((history ?? []) as { bucket: string; price: number | string }[]).map((r) => ({
    t: r.bucket,
    p: Number(r.price),
  }));

  const now = Date.now();
  const maxAge = settings.max_price_age_seconds ?? 300;
  const stale = !price || now - new Date(price.fetched_at).getTime() > maxAge * 1000;
  const delaySec =
    price?.source_time != null
      ? Math.max(0, Math.round((new Date(price.fetched_at).getTime() - new Date(price.source_time).getTime()) / 1000))
      : null;

  return (
    <div className="space-y-6">
      <Link href="/trade" className="text-sm text-muted">← Markets</Link>
      <div className="flex flex-wrap items-end gap-x-6 gap-y-2">
        <div>
          <h1 className="text-2xl font-semibold">
            {inst.symbol} <span className="text-muted font-normal">{inst.name}</span>
          </h1>
          <p className="text-3xl font-semibold tabular-nums mt-1">
            {price ? formatPrice(price.price_inr) : "No price yet"}
          </p>
        </div>
        {price && (
          <p className="text-xs text-muted pb-1">
            Stored {formatDateTime(price.fetched_at)} IST ({ageLabel(price.fetched_at, now)}) · source{" "}
            {price.source}
            {delaySec != null && <> · provider data delay ~{delaySec}s</>}
          </p>
        )}
      </div>

      <section className="card p-5">
        <div className="mb-3 flex items-center justify-between">
          <h2 className="font-semibold">Price (INR)</h2>
          <nav className="flex gap-1 text-xs" aria-label="Chart range">
            {(Object.keys(RANGES) as Range[]).map((r) => (
              <Link
                key={r}
                href={`/trade/${inst.symbol}?range=${r}`}
                scroll={false}
                className={`rounded px-2 py-1 ${r === range ? "bg-surface-2 text-foreground" : "text-muted"}`}
              >
                {r}
              </Link>
            ))}
          </nav>
        </div>
        <PriceChart points={points} label={inst.symbol} />
      </section>

      <div className="grid gap-6 md:grid-cols-[1fr_360px]">
        <section className="card p-5 space-y-3 text-sm">
          <h2 className="font-semibold">Your position</h2>
          {holding ? (
            <dl className="grid grid-cols-2 gap-y-2">
              <dt className="text-muted">Units</dt>
              <dd className="tabular-nums">{formatQty(holding.quantity)}</dd>
              <dt className="text-muted">Cost (incl. fees)</dt>
              <dd><Money value={holding.cost_basis} compact /></dd>
              {price && (
                <>
                  <dt className="text-muted">Value now</dt>
                  <dd><Money value={Number(holding.quantity) * Number(price.price_inr)} compact /></dd>
                </>
              )}
            </dl>
          ) : (
            <p className="text-muted">You hold no {inst.symbol}.</p>
          )}
          <p className="text-xs text-muted pt-2">
            Prices move both ways. This game never tells you what to buy or sell.
          </p>
        </section>

        <section className="card p-5">
          {!inst.trading_enabled ? (
            <p className="text-loss text-sm">Trading in {inst.symbol} is paused by the game admin.</p>
          ) : stale || !price ? (
            <p className="text-accent text-sm">
              The stored price is older than {Math.round(maxAge / 60)} minutes, so orders are paused
              until the next price update.
            </p>
          ) : (
            <OrderForm
              instrumentId={inst.id}
              symbol={inst.symbol}
              price={Number(price.price_inr)}
              cash={Number(account.cash)}
              held={holding ? String(holding.quantity) : "0"}
              feeRate={settings.trade_fee_rate ?? 0.001}
              minFee={settings.min_fee ?? 0.01}
            />
          )}
        </section>
      </div>
    </div>
  );
}
