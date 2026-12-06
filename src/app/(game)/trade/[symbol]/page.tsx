import { notFound } from "next/navigation";
import { getMarket, getPlayer, getSettings } from "@/lib/game";
import { CandleChart } from "@/components/market/CandleChart";
import { TickerStrip } from "../MarketList";
import { OpenOrders } from "../OpenOrders";
import { Positions } from "../Positions";
import type { PendingOrder } from "@/lib/types";
import { PairHeader } from "./PairHeader";
import { Position } from "./Position";
import { TradeDock } from "./TradeDock";

export default async function InstrumentPage({ params }: PageProps<"/trade/[symbol]">) {
  const { symbol: raw } = await params;
  const symbol = raw.toUpperCase();
  const [{ supabase, account, summary, holdings, positions }, market, settings] = await Promise.all([
    getPlayer(),
    getMarket(),
    getSettings(),
  ]);
  const inst = market.find((m) => m.symbol === symbol);
  if (!inst) notFound();

  const { data: pending } = await supabase
    .from("pending_orders")
    .select("*")
    .eq("account_id", account.id)
    .eq("instrument_id", inst.instrument_id)
    .order("id", { ascending: false })
    .limit(20)
    .returns<PendingOrder[]>();

  const holding = holdings.find((h) => h.instrument_id === inst.instrument_id);
  const tradable = inst.trading_enabled && summary.status === "active";

  return (
    <div className="space-y-3">
      <TickerStrip current={inst.symbol} />
      <div className="grid gap-3 lg:grid-cols-[minmax(0,1fr)_340px]">
        <div className="min-w-0 space-y-3">
          <section className="card overflow-hidden">
            <PairHeader id={inst.instrument_id} symbol={inst.symbol} name={inst.name} />
            <div className="h-[340px] border-t border-line sm:h-[420px] lg:h-[460px]">
              <CandleChart
                instrumentId={inst.instrument_id}
                symbol={inst.symbol}
                initial={[]}
                initialTf="1m"
              />
            </div>
          </section>
          <Position
            id={inst.instrument_id}
            symbol={inst.symbol}
            quantity={holding?.quantity ?? 0}
            costBasis={holding?.cost_basis ?? 0}
          />
          <Positions
            positions={positions.filter((p) => p.instrument_id === inst.instrument_id)}
            title={`Leveraged ${inst.symbol} positions`}
          />
          <OpenOrders
            orders={pending ?? []}
            symbols={{ [inst.instrument_id]: inst.symbol }}
            title={`Limit and stop orders, ${inst.symbol}`}
          />
        </div>
        <TradeDock
          instrumentId={inst.instrument_id}
          symbol={inst.symbol}
          cash={Number(account.cash)}
          held={holding ? String(holding.quantity) : "0"}
          feeRate={settings.trade_fee_rate ?? 0.001}
          minFee={settings.min_fee ?? 0.01}
          expiryDays={settings.order_expiry_days ?? 7}
          minLeverage={settings.min_leverage ?? 2}
          maxLeverage={settings.max_leverage ?? 5}
          closedReason={
            !inst.trading_enabled
              ? `Trading in ${inst.symbol} is paused by the game admin.`
              : !tradable
                ? "Your season has ended, so trading is closed until the next season."
                : null
          }
        />
      </div>
    </div>
  );
}
