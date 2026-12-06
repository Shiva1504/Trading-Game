import Link from "next/link";
import { notFound } from "next/navigation";
import { Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";
import type { Loan, ScheduleRow } from "@/lib/types";

type Accrual = { accrued_on: string; rate: number | string; interest: number | string };

export default async function LoanPage({ params }: PageProps<"/bank/[id]">) {
  const { id } = await params;
  const loanId = Number(id);
  if (!Number.isInteger(loanId)) notFound();
  const { supabase } = await getPlayer();

  const { data: loan } = await supabase.from("loans").select("*").eq("id", loanId).maybeSingle<Loan>();
  if (!loan) notFound();
  const [{ data: rows }, { data: accruals }] = await Promise.all([
    supabase.from("loan_schedule").select("*").eq("loan_id", loanId).order("seq").returns<ScheduleRow[]>(),
    supabase.from("loan_accruals").select("accrued_on, rate, interest").eq("loan_id", loanId).order("accrued_on").returns<Accrual[]>(),
  ]);

  return (
    <div className="space-y-6">
      <Link href="/bank" className="text-sm text-muted">← Bank</Link>
      <h1 className="text-2xl font-semibold">
        Loan #{loan.id} <span className="capitalize text-muted font-normal">{loan.tier} · {loan.status}</span>
      </h1>
      <dl className="card grid gap-4 p-5 text-sm sm:grid-cols-4">
        <div><dt className="text-muted">Borrowed</dt><dd><Money value={loan.principal} /></dd></div>
        <div><dt className="text-muted">Balance</dt><dd><Money value={loan.balance} /></dd></div>
        <div><dt className="text-muted">Interest charged so far</dt><dd><Money value={loan.interest_charged} /></dd></div>
        <div><dt className="text-muted">Opened / due</dt><dd>{loan.opened_on} → {loan.due_on}</dd></div>
      </dl>

      <div className="grid gap-6 lg:grid-cols-2">
        <section className="card overflow-x-auto">
          <h2 className="px-4 pt-4 font-semibold">Repayment schedule</h2>
          <table className="data">
            <thead><tr><th>#</th><th>Due (IST)</th><th className="text-right">Amount</th><th className="text-right">Paid</th><th>Status</th></tr></thead>
            <tbody>
              {(rows ?? []).filter((r) => r.status !== "cancelled" || Number(r.paid_amount) > 0).map((r) => (
                <tr key={r.id}>
                  <td>{r.seq}</td>
                  <td>{r.due_on}</td>
                  <td className="text-right"><Money value={r.amount} compact /></td>
                  <td className="text-right"><Money value={r.paid_amount} compact /></td>
                  <td className={r.status === "missed" ? "text-loss" : r.status === "paid" ? "text-gain" : "text-muted"}>{r.status}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
        <section className="card overflow-x-auto">
          <h2 className="px-4 pt-4 font-semibold">Daily interest</h2>
          <table className="data">
            <thead><tr><th>Day (IST)</th><th className="text-right">Rate</th><th className="text-right">Interest</th></tr></thead>
            <tbody>
              {(accruals ?? []).length === 0 && <tr><td colSpan={3} className="text-muted text-center">No interest charged yet.</td></tr>}
              {(accruals ?? []).map((a) => (
                <tr key={a.accrued_on}>
                  <td>{a.accrued_on}</td>
                  <td className="text-right tabular-nums">{(Number(a.rate) * 100).toFixed(2)}%</td>
                  <td className="text-right"><Money value={a.interest} compact /></td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      </div>
    </div>
  );
}
