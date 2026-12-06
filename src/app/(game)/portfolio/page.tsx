import Link from "next/link";
import { getPlayer, getSettings } from "@/lib/game";
import { AccountStrip } from "../trade/AccountStrip";
import { Holdings } from "./Holdings";

export default async function PortfolioPage() {
  const [{ summary, holdings }, settings] = await Promise.all([getPlayer(), getSettings()]);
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
      />
      {debt > 0 && (
        <p className="card px-4 py-3 text-sm">
          You owe <span className="num font-semibold">₹{debt.toLocaleString("en-IN", { minimumFractionDigits: 2 })}</span>{" "}
          to the game bank; it is already subtracted from your net worth.{" "}
          <Link href="/bank" className="text-accent">See loans</Link>
        </p>
      )}
      <Holdings holdings={holdings} />
      <p className="text-xs text-faint">
        Values use the live simulated price. Results in this game say nothing about real markets.
      </p>
    </div>
  );
}
