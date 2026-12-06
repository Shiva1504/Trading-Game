"use client";

import { useActionState, useState } from "react";
import { repayLoan } from "./actions";

export function RepayForm({ loanId }: { loanId: number }) {
  const [mode, setMode] = useState<"full" | "part">("full");
  const [state, action, pending] = useActionState(repayLoan, undefined);
  return (
    <form action={action} className="flex flex-wrap items-center gap-2 text-sm">
      <input type="hidden" name="loan_id" value={loanId} />
      <input type="hidden" name="mode" value={mode} />
      <select
        className="input w-auto"
        value={mode}
        onChange={(e) => setMode(e.target.value as "full" | "part")}
        aria-label="Repayment amount"
      >
        <option value="full">Repay in full</option>
        <option value="part">Repay part</option>
      </select>
      {mode === "part" && (
        <input name="amount" className="input w-28" inputMode="decimal" placeholder="₹ amount" required />
      )}
      <button className="btn btn-ghost" disabled={pending}>
        {pending ? "Paying…" : "Pay now"}
      </button>
      {state?.error && <span className="text-loss" role="alert">{state.error}</span>}
      {state?.ok && <span className="text-gain" role="status">{state.ok}</span>}
    </form>
  );
}
