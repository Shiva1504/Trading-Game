"use client";

import { useActionState, useEffect, useRef, useState } from "react";
import { GameMoneyTag } from "@/components/Money";
import { LivePrice } from "@/components/market/Live";
import { formatInr, formatPriceNum, formatQty } from "@/lib/format";
import { useQuote } from "@/lib/market/hooks";
import { placeOrder, placePendingOrder } from "../actions";

type Side = "buy" | "sell";
type Props = {
  instrumentId: number;
  symbol: string;
  cash: number;
  held: string;
  feeRate: number;
  minFee: number;
  expiryDays: number;
  closedReason: string | null;
};

/**
 * Order panel. On wide screens it sits beside the chart; on phones it is a bottom sheet
 * opened from the sticky Buy / Sell bar. One form instance either way.
 */
export function TradeDock(props: Props) {
  const [side, setSide] = useState<Side>("buy");
  const [open, setOpen] = useState(false);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [open]);

  const openSheet = (s: Side) => {
    setSide(s);
    setOpen(true);
  };

  return (
    <>
      {/* Phone: sticky action bar above the tab bar */}
      <div className="fixed inset-x-0 bottom-[calc(var(--tab-h)+env(safe-area-inset-bottom))] z-30 border-t border-line bg-background/95 px-3 py-2.5 backdrop-blur lg:hidden">
        {props.closedReason ? (
          <p className="text-center text-sm text-muted">{props.closedReason}</p>
        ) : (
          <div className="grid grid-cols-2 gap-2">
            <button className="btn btn-buy h-12 text-base" onClick={() => openSheet("buy")}>Buy {props.symbol}</button>
            <button className="btn btn-sell h-12 text-base" onClick={() => openSheet("sell")}>Sell {props.symbol}</button>
          </div>
        )}
      </div>

      {open && (
        <button
          aria-label="Close order panel"
          className="fixed inset-0 z-40 bg-black/55 lg:hidden"
          onClick={() => setOpen(false)}
        />
      )}

      <aside
        className={`${open ? "sheet-in flex" : "hidden"} pb-safe fixed inset-x-0 bottom-0 z-50 max-h-[92dvh] flex-col overflow-y-auto rounded-t-2xl border-t border-line-strong bg-surface lg:static lg:z-auto lg:flex lg:max-h-none lg:self-start lg:rounded-2xl lg:border lg:border-line lg:pb-0`}
        role={open ? "dialog" : undefined}
        aria-modal={open ? true : undefined}
        aria-label={`Trade ${props.symbol}`}
      >
        <div className="mx-auto mt-2 h-1 w-10 rounded-full bg-line-strong lg:hidden" aria-hidden />
        <div className="p-4">
          {props.closedReason ? (
            <p className="text-sm text-muted">{props.closedReason}</p>
          ) : (
            <OrderForm {...props} side={side} setSide={setSide} onDone={() => setOpen(false)} />
          )}
        </div>
      </aside>
    </>
  );
}

const PCTS = [25, 50, 75, 100];

type Kind = "market" | "limit" | "stop";

/** What a resting order does, in one line, for the side and type chosen. */
function explain(kind: Kind, side: Side) {
  if (kind === "limit") {
    return side === "buy"
      ? "Buys when the price falls to your limit or lower."
      : "Sells when the price rises to your limit or higher.";
  }
  return side === "buy"
    ? "Buys when the price rises to your stop. If it jumps past, it fills at the next price."
    : "Stop-loss: sells when the price falls to your stop. If it drops past, it can fill lower.";
}

function orderName(kind: Kind, side: Side) {
  if (kind === "market") return side === "buy" ? "Buy" : "Sell";
  if (kind === "limit") return side === "buy" ? "Buy limit" : "Sell limit";
  return side === "buy" ? "Buy stop" : "Stop-loss";
}

function OrderForm({
  instrumentId,
  symbol,
  cash,
  held,
  feeRate,
  minFee,
  expiryDays,
  side,
  setSide,
  onDone,
}: Props & { side: Side; setSide: (s: Side) => void; onDone: () => void }) {
  const [kind, setKind] = useState<Kind>("market");
  const [amount, setAmount] = useState("");
  const [trigger, setTrigger] = useState("");
  const [marketState, marketAction, marketPending] = useActionState(placeOrder, undefined);
  const [restState, restAction, restPending] = useActionState(placePendingOrder, undefined);
  const state = kind === "market" ? marketState : restState;
  const pending = marketPending || restPending;
  const q = useQuote(instrumentId);
  const live = q?.price ?? 0;
  const lastOk = useRef<string | undefined>(undefined);

  // Clear the form after a fill or a placed order so the next one starts fresh.
  useEffect(() => {
    if (state?.ok && state.ok !== lastOk.current) {
      lastOk.current = state.ok;
      setAmount("");
      setTrigger("");
    }
  }, [state]);

  const trig = Number(trigger) || 0;
  const price = kind === "market" ? live : trig;
  const n = Number(amount) || 0;
  // Estimate only; the server fills at its own price.
  const units = side === "buy" ? (price ? Math.floor((n / price) * 1e8) / 1e8 : 0) : n;
  const gross = Math.round(units * price * 100) / 100;
  const fee = gross > 0 ? Math.max(Math.round(gross * feeRate * 100) / 100, minFee) : 0;
  const total = side === "buy" ? gross + fee : Math.max(gross - fee, 0);
  const maxBuy = Math.max(Math.floor(((cash - minFee) / (1 + feeRate)) * 100) / 100, 0);
  const heldN = Number(held) || 0;
  const over = side === "buy" ? n > maxBuy + 1e-9 : n > heldN + 1e-12;

  // Buy limits and stop-losses wait for a fall; sell limits and buy stops for a rise.
  const falling = (side === "buy") === (kind === "limit");
  const wrongSide = kind !== "market" && trig > 0 && live > 0 && (falling ? trig >= live : trig <= live);

  const fill = (pct: number) => {
    if (side === "buy") setAmount(String(Math.floor(maxBuy * pct) / 100));
    else setAmount(pct === 100 ? held : String(Math.floor(heldN * pct * 1e6) / 1e8));
  };

  const name = orderName(kind, side);

  return (
    <form action={kind === "market" ? marketAction : restAction} className="space-y-4">
      <input type="hidden" name="instrument_id" value={instrumentId} />
      <input type="hidden" name="side" value={side} />
      <input type="hidden" name="order_type" value={kind} />

      <div className="grid grid-cols-2 gap-1 rounded-xl bg-background p-1" role="tablist" aria-label="Order side">
        {(["buy", "sell"] as const).map((s) => (
          <button
            key={s}
            type="button"
            role="tab"
            aria-selected={side === s}
            onClick={() => {
              setSide(s);
              setAmount("");
            }}
            className={`rounded-lg py-2 text-sm font-semibold capitalize transition-colors ${
              side === s ? (s === "buy" ? "bg-gain text-[#03170f]" : "bg-loss text-[#210406]") : "text-muted hover:text-foreground"
            }`}
          >
            {s}
          </button>
        ))}
      </div>

      <div className="flex items-center justify-between gap-2">
        <div className="seg" role="tablist" aria-label="Order type">
          {(["market", "limit", "stop"] as const).map((k) => (
            <button key={k} type="button" role="tab" aria-selected={kind === k} onClick={() => setKind(k)} className="capitalize">
              {k}
            </button>
          ))}
        </div>
        <span className="flex items-baseline gap-1 text-sm">
          <span className="text-muted">Now</span>
          <LivePrice id={instrumentId} className="px-1 font-semibold" />
        </span>
      </div>

      {kind !== "market" && (
        <div>
          <label className="label" htmlFor="trigger">{kind === "limit" ? "Limit price (₹)" : "Stop price (₹)"}</label>
          <div className="relative">
            <input
              id="trigger"
              name="trigger"
              className="input num pr-24 text-lg"
              inputMode="decimal"
              autoComplete="off"
              value={trigger}
              onChange={(e) => setTrigger(e.target.value.replace(/[^\d.]/g, ""))}
              placeholder={live ? formatPriceNum(live).replaceAll(",", "") : "0.00"}
              aria-invalid={wrongSide || undefined}
              aria-describedby="trigger-help"
              required
            />
            <button
              type="button"
              className="absolute inset-y-1.5 right-1.5 rounded-md px-2 text-xs font-medium text-muted hover:bg-surface-2 hover:text-foreground"
              onClick={() => live && setTrigger(formatPriceNum(live).replaceAll(",", ""))}
            >
              Use now
            </button>
          </div>
          <p id="trigger-help" className={`mt-1.5 text-xs ${wrongSide ? "text-loss" : "text-muted"}`}>
            {wrongSide
              ? `Set it ${falling ? "below" : "above"} the current price, or use a market order.`
              : explain(kind, side)}
          </p>
        </div>
      )}

      <div>
        <label className="label" htmlFor="amount">
          {side === "buy" ? "Amount to spend (₹, before fee)" : `Units of ${symbol} to sell`}
        </label>
        <div className="relative">
          <input
            id="amount"
            name="amount"
            className="input num pr-14 text-lg"
            inputMode="decimal"
            autoComplete="off"
            value={amount}
            onChange={(e) => setAmount(e.target.value.replace(/[^\d.]/g, ""))}
            placeholder={side === "buy" ? "0.00" : "0.00000000"}
            aria-invalid={over || undefined}
            required
          />
          <span className="pointer-events-none absolute inset-y-0 right-3 flex items-center text-sm text-muted">
            {side === "buy" ? "INR" : symbol}
          </span>
        </div>
        <div className="mt-2 grid grid-cols-4 gap-1.5">
          {PCTS.map((p) => (
            <button
              key={p}
              type="button"
              onClick={() => fill(p)}
              className="rounded-lg border border-line py-1.5 text-xs font-medium text-muted hover:border-line-strong hover:text-foreground"
            >
              {p === 100 ? "Max" : `${p}%`}
            </button>
          ))}
        </div>
        <p className="mt-2 flex items-center gap-1.5 text-xs text-muted">
          {side === "buy" ? (
            <>Available {formatInr(cash)} <GameMoneyTag compact /></>
          ) : (
            <>You hold {formatQty(held)} {symbol}</>
          )}
        </p>
      </div>

      <dl className="space-y-1.5 rounded-xl bg-background p-3 text-sm">
        <Row label={side === "buy" ? "You get about" : "Units"} value={`${formatQty(units)} ${symbol}`} />
        <Row label={kind === "market" ? "Order value" : "Value at trigger"} value={formatInr(gross)} />
        <Row label={`Fee (${(feeRate * 100).toFixed(1)}%)`} value={formatInr(fee)} />
        <div className="my-1 border-t border-line" />
        <Row strong label={side === "buy" ? "Total cost" : "You receive"} value={formatInr(total)} />
      </dl>

      {over && (
        <p className="text-sm text-loss" role="alert">
          {side === "buy" ? "That is more game cash than you have." : `You only hold ${formatQty(held)} ${symbol}.`}
        </p>
      )}
      {state?.error && <p className="text-sm text-loss" role="alert">{state.error}</p>}
      {state?.ok && (
        <p className="rounded-lg bg-gain-soft px-3 py-2 text-sm text-gain" role="status">
          {state.ok}{" "}
          <button type="button" className="underline lg:hidden" onClick={onDone}>Close</button>
        </p>
      )}

      <button
        className={`btn h-12 w-full text-base ${side === "buy" ? "btn-buy" : "btn-sell"}`}
        disabled={pending || n <= 0 || over || !price || wrongSide}
      >
        {pending ? "Placing order…" : kind === "market" ? `${name} ${symbol}` : `Place ${name.toLowerCase()}`}
      </button>
      <p className="text-xs leading-relaxed text-faint">
        {kind === "market"
          ? "Market order: it fills at the simulated price when it reaches the server, which can differ slightly from this estimate."
          : `Nothing is set aside while it waits: your cash or coins are checked again when it fills. Unfilled orders expire after ${expiryDays} days.`}{" "}
        Game money only.
      </p>
    </form>
  );
}

function Row({ label, value, strong }: { label: string; value: string; strong?: boolean }) {
  return (
    <div className="flex justify-between gap-3">
      <dt className={strong ? "font-medium" : "text-muted"}>{label}</dt>
      <dd className={`num text-right ${strong ? "font-semibold" : ""}`}>{value}</dd>
    </div>
  );
}
