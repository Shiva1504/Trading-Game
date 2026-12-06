import Link from "next/link";
import { Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";
import { formatDateTime } from "@/lib/format";
import type { BorrowLimit, Loan, LoanTier, ScheduleRow } from "@/lib/types";
import { LoanForm } from "./LoanForm";
import { RepayForm } from "./RepayForm";

type Notice = { id: number; kind: string; message: string; created_at: string };

export default async function BankPage() {
  const { supabase, account } = await getPlayer();
  const [{ data: limit }, { data: tiers }, { data: loans }, { data: notices }] = await Promise.all([
    supabase.rpc("my_borrow_limit").returns<BorrowLimit>(),
    supabase.from("loan_tiers").select("*").order("sort").returns<LoanTier[]>(),
    supabase.from("loans").select("*").eq("account_id", account.id).order("id", { ascending: false }).returns<Loan[]>(),
    supabase.from("notices").select("*").eq("account_id", account.id).order("id", { ascending: false }).limit(10).returns<Notice[]>(),
  ]);
  const lim = limit as BorrowLimit | null;
  const active = (loans ?? []).filter((l) => l.status === "active");
  const closed = (loans ?? []).filter((l) => l.status !== "active");

  const { data: nextRows } = active.length
    ? await supabase
        .from("loan_schedule")
        .select("loan_id, due_on, amount, paid_amount, status")
        .in("loan_id", active.map((l) => l.id))
        .in("status", ["scheduled", "missed"])
        .order("due_on")
        .returns<(ScheduleRow & { loan_id: number })[]>()
    : { data: [] };
  const nextDue = new Map<number, ScheduleRow & { loan_id: number }>();
  for (const r of nextRows ?? []) if (!nextDue.has(r.loan_id)) nextDue.set(r.loan_id, r);

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">Bank</h1>
        <p className="text-sm text-muted">
          Borrow game money to trade with. Loans here are part of the game: they are not real
          lending, and these rates are game settings, not real-world rates.
        </p>
      </div>

      {notices && notices.length > 0 && (
        <section className="card divide-y divide-line">
          {notices.map((n) => (
            <p key={n.id} className="px-4 py-2 text-sm">
              <span className="text-muted mr-2">{formatDateTime(n.created_at)}</span>
              {n.message}
            </p>
          ))}
        </section>
      )}

      {lim && (
        <section className="grid gap-4 sm:grid-cols-4">
          <div className="card p-4">
            <p className="text-xs uppercase tracking-wider text-muted">Trust level</p>
            <p className="mt-1 text-xl font-semibold">{lim.trust_level}</p>
            <p className="text-xs text-muted">Rises by one with each loan repaid on time</p>
          </div>
          <div className="card p-4">
            <p className="text-xs uppercase tracking-wider text-muted">Debt cap at this level</p>
            <p className="mt-1 text-xl font-semibold"><Money value={lim.trust_cap} compact /></p>
            <p className="text-xs text-muted">Also capped at 2× net worth</p>
          </div>
          <div className="card p-4">
            <p className="text-xs uppercase tracking-wider text-muted">Current debt</p>
            <p className="mt-1 text-xl font-semibold"><Money value={lim.debt} /></p>
          </div>
          <div className="card p-4">
            <p className="text-xs uppercase tracking-wider text-muted">Can borrow now</p>
            <p className="mt-1 text-xl font-semibold"><Money value={lim.max_amount} /></p>
            {lim.reason && <p className="text-xs text-accent">{lim.reason}</p>}
          </div>
        </section>
      )}

      {active.length > 0 && (
        <section className="card overflow-x-auto">
          <h2 className="px-4 pt-4 font-semibold">Open loans</h2>
          <table className="data">
            <thead>
              <tr>
                <th>Loan</th>
                <th className="text-right">Balance</th>
                <th>Next payment</th>
                <th>Status</th>
                <th>Repay early</th>
              </tr>
            </thead>
            <tbody>
              {active.map((l) => {
                const n = nextDue.get(l.id);
                return (
                  <tr key={l.id}>
                    <td>
                      <Link href={`/bank/${l.id}`} className="text-accent">#{l.id}</Link>{" "}
                      <span className="capitalize">{l.tier}</span>{" "}
                      <span className="text-muted">· {l.term_days}d · {l.repayment === "emi" ? "EMI" : "lump sum"}</span>
                    </td>
                    <td className="text-right"><Money value={l.balance} compact /></td>
                    <td>
                      {n ? (
                        <>
                          <Money value={Number(n.amount) - Number(n.paid_amount)} compact /> on {n.due_on}
                        </>
                      ) : "—"}
                    </td>
                    <td>
                      {l.overdue_since ? (
                        <span className="text-loss">Overdue since {l.overdue_since}</span>
                      ) : (
                        <span className="text-gain">On time</span>
                      )}
                    </td>
                    <td><RepayForm loanId={l.id} /></td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </section>
      )}

      <section className="card p-5">
        <h2 className="mb-4 font-semibold">New loan</h2>
        {lim && lim.max_amount > 0 ? (
          <LoanForm tiers={tiers ?? []} maxAmount={Number(lim.max_amount)} />
        ) : (
          <p className="text-sm text-muted">{lim?.reason ?? "You cannot borrow right now."}</p>
        )}
      </section>

      <section className="card overflow-x-auto">
        <h2 className="px-4 pt-4 font-semibold">Loan types</h2>
        <table className="data">
          <thead>
            <tr><th>Loan</th><th>Term</th><th>Daily rate</th><th>Repayment</th><th>If late</th></tr>
          </thead>
          <tbody>
            {(tiers ?? []).map((t) => (
              <tr key={t.tier}>
                <td className="capitalize">{t.tier}</td>
                <td>{t.min_days === t.max_days ? `${t.min_days} day` : `${t.min_days}–${t.max_days} days`}</td>
                <td className="tabular-nums">{(Number(t.daily_rate) * 100).toFixed(2)}%</td>
                <td>{[t.allow_lump && "Lump sum", t.allow_emi && "Daily EMI"].filter(Boolean).join(" or ")}</td>
                <td>{t.late_policy === "penalty" ? "Penalty rate 2× per day, then liquidation" : "Warning, then liquidation"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {closed.length > 0 && (
        <section className="card overflow-x-auto">
          <h2 className="px-4 pt-4 font-semibold">Closed loans</h2>
          <table className="data">
            <thead>
              <tr><th>Loan</th><th className="text-right">Borrowed</th><th className="text-right">Interest charged</th><th>Result</th></tr>
            </thead>
            <tbody>
              {closed.map((l) => (
                <tr key={l.id}>
                  <td><Link href={`/bank/${l.id}`} className="text-accent">#{l.id}</Link> <span className="capitalize">{l.tier}</span></td>
                  <td className="text-right"><Money value={l.principal} compact /></td>
                  <td className="text-right"><Money value={l.interest_charged} compact /></td>
                  <td>{l.status === "repaid" ? (l.missed_count ? "Repaid late" : "Repaid on time") : "Defaulted"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </div>
  );
}
