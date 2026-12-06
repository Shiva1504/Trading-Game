"use client";

import { useActionState, useState } from "react";
import { GameMoneyTag } from "@/components/Money";
import { formatInr, formatQty } from "@/lib/format";
import { placeOrder } from "../actions";

type Props = {
  instrumentId: number;
  symbol: string;
  price: number;
  cash: number;
  held: string;
  feeRate: number;
  minFee: number;
};

export function OrderForm({ instrumentId, symbol, price, cash, held, feeRate, minFee }: Props) {
  const [side, setSide] = useState<"buy" | "sell">("buy");
  const [amount, setAmount] = useState("");
  const [state, action, pending] = useActionState(placeOrder, undefined);

  const n = Number(amount) || 0;
  // Estimate only; the server recomputes everything at its stored price.
  const units = side === "buy" ? Math.floor((n / price) * 1e8) / 1e8 : n;
  const gross = Math.round(units * price * 100) / 100;
  const fee = gross > 0 ? Math.max(Math.round(gross * feeRate * 100) / 100, minFee) : 0;
  const total = side === "buy" ? gross + fee : Math.max(gross - fee, 0);

  return (
    <form action={action} className="space-y-4">
      <input type="hidden" name="instrument_id" value={instrumentId} />
      <input type="hidden" name="side" value={side} />
      <div className="grid grid-cols-2 gap-1 rounded-lg bg-background p-1">
        {(["buy", "sell"] as const).map((s) => (
          <button
            key={s}
            type="button"
            onClick={() => {
              setSide(s);
              setAmount("");
            }}
            className={`rounded-md py-1.5 text-sm font-semibold capitalize ${
              side === s ? (s === "buy" ? "bg-gain text-black" : "bg-loss text-black") : "text-muted"
            }`}
          >
            {s}
          </button>
        ))}
      </div>

      <div>
        <label className="label" htmlFor="amount">
          {side === "buy" ? "Amount to spend (₹, before fee)" : `Units of ${symbol} to sell`}
        </label>
        <div className="flex gap-2">
          <input
            id="amount"
            name="amount"
            className="input"
            inputMode="decimal"
            autoComplete="off"
            value={amount}
            onChange={(e) => setAmount(e.target.value.replace(/[^\d.]/g, ""))}
            placeholder={side === "buy" ? "500" : "0.001"}
            required
          />
          <button
            type="button"
            className="btn btn-ghost"
            onClick={() =>
              setAmount(
                side === "buy"
                  ? String(Math.max(Math.floor(((cash - minFee) / (1 + feeRate)) * 100) / 100, 0))
                  : held,
              )
            }
          >
            Max
          </button>
        </div>
        <p className="mt-1 text-xs text-muted">
          {side === "buy" ? (
            <>Cash available {formatInr(cash)} <GameMoneyTag compact /></>
          ) : (
            <>You hold {formatQty(held)} {symbol}</>
          )}
        </p>
      </div>

      <dl className="grid grid-cols-2 gap-y-1 text-sm">
        <dt className="text-muted">Est. units</dt>
        <dd className="text-right tabular-nums">{formatQty(units)}</dd>
        <dt className="text-muted">Order value</dt>
        <dd className="text-right tabular-nums">{formatInr(gross)}</dd>
        <dt className="text-muted">Fee ({(feeRate * 100).toFixed(1)}%)</dt>
        <dd className="text-right tabular-nums">{formatInr(fee)}</dd>
        <dt className="font-medium">{side === "buy" ? "Total cost" : "You receive"}</dt>
        <dd className="text-right font-medium tabular-nums">
          {formatInr(total)} <GameMoneyTag compact />
        </dd>
      </dl>

      {state?.error && <p className="text-sm text-loss" role="alert">{state.error}</p>}
      {state?.ok && <p className="text-sm text-gain" role="status">{state.ok}</p>}

      <button
        className={`btn w-full ${side === "buy" ? "bg-gain text-black" : "bg-loss text-black"}`}
        disabled={pending || n <= 0}
      >
        {pending ? "Placing…" : `${side === "buy" ? "Buy" : "Sell"} ${symbol} at market`}
      </button>
      <p className="text-xs text-muted">
        Fills at the server&apos;s stored price when the order arrives, which may differ slightly from
        this estimate.
      </p>
    </form>
  );
}
