"use client";

import { useActionState, useEffect, useState, useTransition } from "react";
import { GameMoneyTag } from "@/components/Money";
import { formatInr } from "@/lib/format";
import type { LoanTier, Quote } from "@/lib/types";
import { getQuote, takeLoan } from "./actions";

const pct = (r: number, digits = 2) => `${(r * 100).toFixed(digits)}%`;

export function LoanForm({ tiers, maxAmount }: { tiers: LoanTier[]; maxAmount: number }) {
  const [principal, setPrincipal] = useState(String(Math.min(maxAmount, 500) || ""));
  const [term, setTerm] = useState(7);
  const [repayment, setRepayment] = useState<"lump" | "emi">("emi");
  const [quote, setQuote] = useState<Quote | null>(null);
  const [quoteError, setQuoteError] = useState<string | null>(null);
  const [understood, setUnderstood] = useState(false);
  const [quoting, startQuote] = useTransition();
  const [state, action, pending] = useActionState(takeLoan, undefined);

  const tier = tiers.find((t) => term >= t.min_days && term <= t.max_days);
  // Keep the repayment choice valid for the tier.
  const effectiveRepayment: "lump" | "emi" =
    tier && !tier.allow_emi ? "lump" : tier && !tier.allow_lump ? "emi" : repayment;

  useEffect(() => {
    setUnderstood(false);
    if (!principal || Number(principal) <= 0) {
      setQuote(null);
      return;
    }
    const t = setTimeout(() => {
      startQuote(async () => {
        const res = await getQuote(principal, term, effectiveRepayment);
        setQuote(res.quote ?? null);
        setQuoteError(res.error ?? null);
      });
    }, 250);
    return () => clearTimeout(t);
  }, [principal, term, effectiveRepayment, state]);

  const blocked = !quote || quote.errors.length > 0;

  return (
    <form action={action} className="grid gap-6 lg:grid-cols-2">
      <input type="hidden" name="repayment" value={effectiveRepayment} />
      <div className="space-y-4">
        <div>
          <label className="label" htmlFor="principal">Amount to borrow (₹)</label>
          <input
            id="principal"
            name="principal"
            className="input"
            inputMode="decimal"
            value={principal}
            onChange={(e) => setPrincipal(e.target.value.replace(/[^\d.]/g, ""))}
          />
          <p className="mt-1 text-xs text-muted">
            You can borrow up to {formatInr(maxAmount)} right now <GameMoneyTag compact />
          </p>
        </div>
        <div>
          <label className="label" htmlFor="term">
            Term: <strong className="text-foreground">{term} day{term > 1 ? "s" : ""}</strong>
            {tier && <span className="ml-2 capitalize">({tier.tier} loan, {pct(Number(tier.daily_rate))} a day)</span>}
          </label>
          <input
            id="term"
            name="term"
            type="range"
            min={1}
            max={90}
            value={term}
            onChange={(e) => setTerm(Number(e.target.value))}
            className="w-full accent-[var(--accent)]"
          />
        </div>
        <fieldset>
          <legend className="label">Repayment</legend>
          <div className="flex gap-2">
            {(["emi", "lump"] as const).map((r) => {
              const allowed = r === "emi" ? tier?.allow_emi : tier?.allow_lump;
              return (
                <button
                  key={r}
                  type="button"
                  disabled={!allowed}
                  onClick={() => setRepayment(r)}
                  className={`btn flex-1 ${effectiveRepayment === r ? "bg-surface-2 border border-accent" : "btn-ghost"}`}
                >
                  {r === "emi" ? "Daily EMI" : "Lump sum at the end"}
                </button>
              );
            })}
          </div>
        </fieldset>
      </div>

      <div className="rounded-lg border border-line bg-background p-4 text-sm">
        <h3 className="mb-3 font-semibold">What this loan costs {quoting && <span className="text-muted font-normal">· updating…</span>}</h3>
        {quoteError && <p className="text-loss">{quoteError}</p>}
        {quote && (
          <div className="space-y-3">
            <dl className="grid grid-cols-2 gap-y-1.5">
              <dt className="text-muted">You receive now</dt>
              <dd className="text-right tabular-nums">{formatInr(quote.principal)}</dd>
              <dt className="text-muted">Daily interest rate</dt>
              <dd className="text-right tabular-nums">{pct(quote.daily_rate)}</dd>
              <dt className="text-muted">Effective annual rate</dt>
              <dd className="text-right tabular-nums font-semibold text-accent">{quote.effective_annual_rate.toFixed(2)}%</dd>
              {quote.emi != null && (
                <>
                  <dt className="text-muted">Daily EMI (auto-deducted)</dt>
                  <dd className="text-right tabular-nums">{formatInr(quote.emi)}</dd>
                </>
              )}
              <dt className="text-muted">Total interest</dt>
              <dd className="text-right tabular-nums text-loss">{formatInr(quote.total_interest)}</dd>
              <dt className="font-semibold">Total repayable</dt>
              <dd className="text-right tabular-nums font-semibold">
                {formatInr(quote.total_repayable)} <GameMoneyTag compact />
              </dd>
              <dt className="text-muted">Final due date</dt>
              <dd className="text-right">{quote.due_on}</dd>
            </dl>
            <p className="text-xs text-muted">
              Interest is charged for each day the loan is outstanding (at least one day). Repaying
              early lowers the cost.{" "}
              {quote.late_policy === "liquidate"
                ? "If an EMI is missed you get a warning; if it is still unpaid after the grace period, your largest holdings are sold to cover it."
                : `If a payment is late it accrues the penalty rate of ${pct(quote.penalty_rate)} a day, and after a few days your holdings are sold to cover it.`}
            </p>
            {quote.errors.length > 0 && (
              <ul className="text-loss">
                {quote.errors.map((e) => <li key={e}>{e}</li>)}
              </ul>
            )}
            <label className="flex items-start gap-2">
              <input
                type="checkbox"
                name="understood"
                checked={understood}
                onChange={(e) => setUnderstood(e.target.checked)}
                disabled={blocked}
                className="mt-1"
              />
              <span>
                I have read the total cost of {formatInr(quote.total_repayable)} and the late-payment
                rules.
              </span>
            </label>
          </div>
        )}
        {state?.error && <p className="mt-2 text-loss" role="alert">{state.error}</p>}
        {state?.ok && <p className="mt-2 text-gain" role="status">{state.ok}</p>}
        <button className="btn btn-primary mt-4 w-full" disabled={blocked || !understood || pending}>
          {pending ? "Opening loan…" : "Take this loan"}
        </button>
      </div>
    </form>
  );
}
