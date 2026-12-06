import { notFound } from "next/navigation";
import { getMarket, getPlayer, getSettings } from "@/lib/game";
import { CandleChart } from "@/components/market/CandleChart";
import { TickerStrip } from "../MarketList";
import { PairHeader } from "./PairHeader";
import { Position } from "./Position";
import { TradeDock } from "./TradeDock";

export default async function InstrumentPage({ params }: PageProps<"/trade/[symbol]">) {
  const { symbol: raw } = await params;
  const symbol = raw.toUpperCase();
  const [{ account, summary, holdings }, market, settings] = await Promise.all([
    getPlayer(),
    getMarket(),
    getSettings(),
  ]);
  const inst = market.find((m) => m.symbol === symbol);
  if (!inst) notFound();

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
        </div>
        <TradeDock
          instrumentId={inst.instrument_id}
          symbol={inst.symbol}
          cash={Number(account.cash)}
          held={holding ? String(holding.quantity) : "0"}
          feeRate={settings.trade_fee_rate ?? 0.001}
          minFee={settings.min_fee ?? 0.01}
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
