import Link from "next/link";
import { getMarket, getPlayer, getSettings } from "@/lib/game";
import type { PendingOrder } from "@/lib/types";
import { AccountStrip } from "../trade/AccountStrip";
import { OpenOrders } from "../trade/OpenOrders";
import { Positions } from "../trade/Positions";
import { Holdings } from "./Holdings";

export default async function PortfolioPage() {
  const [{ supabase, account, summary, holdings, positions }, settings, market] = await Promise.all([
    getPlayer(),
    getSettings(),
    getMarket(),
  ]);
  const { data: pending } = await supabase
    .from("pending_orders")
    .select("*")
    .eq("account_id", account.id)
    .order("id", { ascending: false })
    .limit(20)
    .returns<PendingOrder[]>();
  const symbols = Object.fromEntries(market.map((m) => [m.instrument_id, m.symbol]));
  const debt = Number(summary.debt);
  return (
    <div className="space-y-4">
      <div className="flex items-end justify-between gap-3">
        <h1 className="text-xl font-semibold">Portfolio</h1>
        <Link href="/history" className="text-sm text-muted hover:text-foreground">Order history</Link>
      </div>
      <AccountStrip
        cash={Number(summary.cash)}
        debt={debt}
        startingCash={settings.starting_cash ?? 1000}
        holdings={holdings.map((h) => ({ instrument_id: h.instrument_id, quantity: h.quantity, cost_basis: h.cost_basis }))}
        positions={positions}
      />
      {debt > 0 && (
        <p className="card px-4 py-3 text-sm">
          You owe <span className="num font-semibold">₹{debt.toLocaleString("en-IN", { minimumFractionDigits: 2 })}</span>{" "}
          to the game bank; it is already subtracted from your net worth.{" "}
          <Link href="/bank" className="text-accent">See loans</Link>
        </p>
      )}
      <Holdings holdings={holdings} />
      <Positions positions={positions} />
      <OpenOrders orders={pending ?? []} symbols={symbols} title="Limit and stop orders" />
      <p className="text-xs text-faint">
        Values use the live simulated price. Results in this game say nothing about real markets.
      </p>
    </div>
  );
}
