"use client";

import { formatInr, formatPct } from "@/lib/format";
import { useHoldingsValue, usePositionsValue } from "@/lib/market/hooks";
import { GameMoneyTag } from "@/components/Money";

type Props = {
  cash: number;
  debt: number;
  startingCash: number;
  holdings: { instrument_id: number; quantity: number; cost_basis: number }[];
  positions?: { instrument_id: number; margin: number; quantity: number; entry_price: number }[];
};

/** Net worth, cash and open profit, all moving with live prices. */
export function AccountStrip({ cash, debt, startingCash, holdings, positions = [] }: Props) {
  const value = useHoldingsValue(holdings);
  const lev = usePositionsValue(positions);
  const netWorth = cash + value + lev - debt;
  const season = netWorth - startingCash;
  const cost = holdings.reduce((s, h) => s + h.cost_basis, 0);
  const open = value - cost;
  return (
    <section className="card grid grid-cols-2 gap-px overflow-hidden bg-line sm:grid-cols-4" aria-label="Your account">
      <Stat label="Net worth" value={formatInr(netWorth)} sub={<span className={season >= 0 ? "text-gain" : "text-loss"}>{formatPct((season / startingCash) * 100)} this season</span>} big />
      <Stat label="Cash" value={formatInr(cash)} sub={<GameMoneyTag compact />} />
      <Stat
        label="Holdings"
        value={formatInr(value)}
        sub={
          <span className="text-muted">
            {holdings.length} coin{holdings.length === 1 ? "" : "s"}
            {positions.length > 0 && <>, plus {formatInr(lev)} in {positions.length} leveraged</>}
          </span>
        }
      />
      <Stat
        label="Open profit / loss"
        value={`${open > 0 ? "+" : ""}${formatInr(open)}`}
        tone={open > 0 ? "text-gain" : open < 0 ? "text-loss" : ""}
        sub={<span className="text-muted">{cost ? formatPct((open / cost) * 100) : "No holdings"}</span>}
      />
    </section>
  );
}

function Stat({
  label,
  value,
  sub,
  tone = "",
  big,
}: {
  label: string;
  value: string;
  sub?: React.ReactNode;
  tone?: string;
  big?: boolean;
}) {
  return (
    <div className="bg-surface px-4 py-3">
      <div className="text-xs text-muted">{label}</div>
      <div className={`num mt-0.5 font-semibold ${big ? "text-lg" : "text-base"} ${tone}`}>{value}</div>
      <div className="mt-0.5 text-xs">{sub}</div>
    </div>
  );
}
