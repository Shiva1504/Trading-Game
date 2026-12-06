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
    <div className="space-y-4">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div className="max-w-2xl">
          <h1 className="text-xl font-semibold">Bank</h1>
          <p className="text-sm text-muted">
            Borrow game money to trade with. Loans here are part of the game: they are not real
            lending, and these rates are game settings, not real-world rates.
          </p>
        </div>
        <Link href="/bank/credit" className="btn btn-ghost text-sm">Credit record</Link>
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
        <section className="card grid grid-cols-2 gap-px overflow-hidden bg-line lg:grid-cols-4" aria-label="Borrowing">
          <Tile label="Can borrow now" value={<Money value={lim.max_amount} compact />} note={lim.reason ?? "Within your limits"} warn={Boolean(lim.reason)} />
          <Tile label="Current debt" value={<Money value={lim.debt} compact />} note="Already in your net worth" />
          <Tile label="Trust level" value={String(lim.trust_level)} note="+1 for each loan repaid on time" />
          <Tile label="Debt cap" value={<Money value={lim.trust_cap} compact />} note="Also at most 2× net worth" />
        </section>
      )}

      {active.length > 0 && (
        <section className="card overflow-hidden">
          <h2 className="panel-title px-4 pt-4">Open loans</h2>
          <ul className="mt-2 divide-y divide-line">
            {active.map((l) => {
              const n = nextDue.get(l.id);
              return (
                <li key={l.id} className="grid gap-3 px-4 py-3 text-sm md:grid-cols-[minmax(0,1.2fr)_1fr_1fr_auto] md:items-center">
                  <div>
                    <Link href={`/bank/${l.id}`} className="font-medium text-accent">
                      Loan #{l.id}, <span className="capitalize">{l.tier}</span>
                    </Link>
                    <p className="text-xs text-muted">
                      {l.term_days} days, {l.repayment === "emi" ? "daily EMI" : "lump sum"}
                    </p>
                  </div>
                  <div>
                    <p className="text-xs text-muted">Balance</p>
                    <Money value={l.balance} compact className="font-medium" />
                  </div>
                  <div>
                    <p className="text-xs text-muted">Next payment</p>
                    {n ? (
                      <span className="num">
                        ₹{(Number(n.amount) - Number(n.paid_amount)).toFixed(2)} on {n.due_on}
                      </span>
                    ) : (
                      "—"
                    )}
                    <p className={`text-xs ${l.overdue_since ? "text-loss" : "text-gain"}`}>
                      {l.overdue_since ? `Overdue since ${l.overdue_since}` : "On time"}
                    </p>
                  </div>
                  <RepayForm loanId={l.id} />
                </li>
              );
            })}
          </ul>
        </section>
      )}

      <section className="card p-5">
        <h2 className="panel-title mb-4">New loan</h2>
        {lim && lim.max_amount > 0 ? (
          <LoanForm tiers={tiers ?? []} maxAmount={Number(lim.max_amount)} />
        ) : (
          <p className="text-sm text-muted">{lim?.reason ?? "You cannot borrow right now."}</p>
        )}
      </section>

      <section className="card overflow-x-auto">
        <h2 className="panel-title px-4 pt-4">Loan types</h2>
        <table className="data min-w-[36rem]">
          <thead>
            <tr><th>Loan</th><th>Term</th><th>Daily rate</th><th>Repayment</th><th>If late</th></tr>
          </thead>
          <tbody>
            {(tiers ?? []).map((t) => (
              <tr key={t.tier}>
                <td className="capitalize">{t.tier}</td>
                <td>{t.min_days === t.max_days ? `${t.min_days} day` : `${t.min_days}–${t.max_days} days`}</td>
                <td className="num">{(Number(t.daily_rate) * 100).toFixed(2)}%</td>
                <td>{[t.allow_lump && "Lump sum", t.allow_emi && "Daily EMI"].filter(Boolean).join(" or ")}</td>
                <td>{t.late_policy === "penalty" ? "Penalty rate 2× per day, then liquidation" : "Warning, then liquidation"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {closed.length > 0 && (
        <section className="card overflow-x-auto">
          <h2 className="panel-title px-4 pt-4">Closed loans</h2>
          <table className="data min-w-[36rem]">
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

function Tile({ label, value, note, warn }: { label: string; value: React.ReactNode; note: string; warn?: boolean }) {
  return (
    <div className="bg-surface px-4 py-3">
      <p className="text-xs text-muted">{label}</p>
      <p className="mt-0.5 text-lg font-semibold">{value}</p>
      <p className={`mt-0.5 text-xs ${warn ? "text-accent" : "text-muted"}`}>{note}</p>
    </div>
  );
}
