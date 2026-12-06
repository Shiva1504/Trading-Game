import { notFound } from "next/navigation";
import { Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";
import { formatDateTime } from "@/lib/format";
import type { Instrument } from "@/lib/types";
import { runAudit, setTrading } from "./actions";

type AuditRun = { id: number; ran_at: string; accounts: number; mismatches: unknown[] };
type LedgerRow = {
  id: number; display_name: string; season_id: number; kind: string; type: string;
  amount: number | string; ref_type: string | null; ref_id: string | null; created_at: string;
};

export default async function AdminPage({ searchParams }: PageProps<"/admin">) {
  const { supabase, profile } = await getPlayer();
  if (!profile.is_admin) notFound();
  const { player } = await searchParams;
  const name = typeof player === "string" ? player.trim() : "";

  const [{ data: instruments }, { data: runs }, { data: ledger }] = await Promise.all([
    supabase.from("instruments").select("*").order("id").returns<Instrument[]>(),
    supabase.rpc("admin_audit_runs", { p_limit: 10 }).returns<AuditRun[]>(),
    name
      ? supabase.rpc("admin_ledger", { p_display_name: name, p_limit: 300 }).returns<LedgerRow[]>()
      : Promise.resolve({ data: [] as LedgerRow[] }),
  ]);

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold">Admin</h1>

      <section className="card overflow-x-auto">
        <h2 className="px-4 pt-4 font-semibold">Trading status</h2>
        <table className="data">
          <thead><tr><th>Instrument</th><th>Status</th><th></th></tr></thead>
          <tbody>
            {(instruments ?? []).map((i) => (
              <tr key={i.id}>
                <td>{i.symbol} <span className="text-muted">{i.name}</span></td>
                <td className={i.trading_enabled ? "text-gain" : "text-loss"}>{i.trading_enabled ? "Trading" : "Paused"}</td>
                <td className="text-right">
                  <form action={setTrading}>
                    <input type="hidden" name="instrument_id" value={i.id} />
                    <input type="hidden" name="enabled" value={String(!i.trading_enabled)} />
                    <button className="btn btn-ghost">{i.trading_enabled ? "Pause" : "Resume"}</button>
                  </form>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      <section className="card p-5">
        <div className="mb-3 flex items-center justify-between">
          <h2 className="font-semibold">Ledger audit</h2>
          <form action={runAudit}><button className="btn btn-ghost">Run audit now</button></form>
        </div>
        <p className="mb-3 text-xs text-muted">
          Checks that every account&apos;s cash and debt equal the sum of its ledger entries, and that
          debt equals open loan balances. Runs nightly.
        </p>
        <table className="data">
          <thead><tr><th>Ran at (IST)</th><th className="text-right">Accounts</th><th className="text-right">Mismatches</th></tr></thead>
          <tbody>
            {((runs as AuditRun[] | null) ?? []).map((r) => (
              <tr key={r.id}>
                <td>{formatDateTime(r.ran_at)}</td>
                <td className="text-right tabular-nums">{r.accounts}</td>
                <td className={`text-right tabular-nums ${r.mismatches.length ? "text-loss font-semibold" : "text-gain"}`}>
                  {r.mismatches.length}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        {((runs as AuditRun[] | null) ?? []).some((r) => r.mismatches.length) && (
          <pre className="mt-3 overflow-x-auto rounded bg-background p-3 text-xs">
            {JSON.stringify(((runs as AuditRun[]) ?? []).find((r) => r.mismatches.length)?.mismatches, null, 2)}
          </pre>
        )}
      </section>

      <section className="card overflow-x-auto p-5">
        <h2 className="mb-3 font-semibold">Ledger by player</h2>
        <form className="mb-3 flex gap-2">
          <input name="player" defaultValue={name} placeholder="Display name" className="input max-w-xs" />
          <button className="btn btn-ghost">Show</button>
        </form>
        {name && (
          <table className="data">
            <thead><tr><th>#</th><th>Time (IST)</th><th>Season</th><th>Kind</th><th>Type</th><th className="text-right">Amount</th><th>Ref</th></tr></thead>
            <tbody>
              {((ledger as LedgerRow[] | null) ?? []).map((l) => (
                <tr key={l.id}>
                  <td className="tabular-nums">{l.id}</td>
                  <td className="whitespace-nowrap">{formatDateTime(l.created_at)}</td>
                  <td>{l.season_id}</td>
                  <td>{l.kind}</td>
                  <td>{l.type}</td>
                  <td className="text-right"><Money value={l.amount} signed compact /></td>
                  <td className="text-muted">{l.ref_type ? `${l.ref_type} #${l.ref_id}` : ""}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
