import Link from "next/link";
import { GameMoneyTag, Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";
import { formatDateTime, formatPrice, formatQty } from "@/lib/format";
import type { Instrument, Order } from "@/lib/types";

type LedgerRow = {
  id: number;
  kind: "cash" | "debt";
  type: string;
  amount: number | string;
  ref_type: string | null;
  ref_id: string | null;
  created_at: string;
};

const LEDGER_LABELS: Record<string, string> = {
  season_credit: "Season starting cash",
  buy: "Bought",
  sell: "Sold",
  fee: "Trading fee",
  loan_disbursal: "Loan received",
  loan_principal: "Loan principal",
  interest: "Interest",
  loan_repayment: "Loan repayment",
  emi_payment: "EMI (auto-deducted)",
  liquidation_payment: "Paid from liquidation",
  margin_lock: "Margin set aside (leveraged position)",
  margin_release: "Margin returned (position closed)",
};

export default async function HistoryPage({ searchParams }: PageProps<"/history">) {
  const { tab } = await searchParams;
  const view = tab === "ledger" ? "ledger" : "orders";
  const { supabase, account } = await getPlayer();

  const [{ data: orders }, { data: ledger }, { data: instruments }] = await Promise.all([
    view === "orders"
      ? supabase.from("orders").select("*").eq("account_id", account.id).order("created_at", { ascending: false }).limit(200).returns<Order[]>()
      : Promise.resolve({ data: [] as Order[] }),
    view === "ledger"
      ? supabase.from("ledger_entries").select("*").eq("account_id", account.id).order("id", { ascending: false }).limit(300).returns<LedgerRow[]>()
      : Promise.resolve({ data: [] as LedgerRow[] }),
    supabase.from("instruments").select("id, symbol").returns<Pick<Instrument, "id" | "symbol">[]>(),
  ]);
  const sym = new Map((instruments ?? []).map((i) => [i.id, i.symbol]));

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-end justify-between gap-2">
        <div>
          <h1 className="text-xl font-semibold">History</h1>
          <p className="text-sm text-muted">
            This season only. Amounts are game money, not real <GameMoneyTag compact />
          </p>
        </div>
        <nav className="seg" aria-label="History view">
          {(["orders", "ledger"] as const).map((t) => (
            <Link key={t} href={`/history?tab=${t}`} aria-current={view === t ? "true" : undefined}>
              {t === "orders" ? "Orders" : "Cash & debt ledger"}
            </Link>
          ))}
        </nav>
      </div>

      {view === "orders" && (
        <ul className="card divide-y divide-line md:hidden">
          {(orders ?? []).length === 0 && <li className="px-4 py-6 text-center text-sm text-muted">No orders yet.</li>}
          {(orders ?? []).map((o) => (
            <li key={o.id} className="flex items-center justify-between gap-3 px-4 py-3 text-sm">
              <div className="min-w-0">
                <p className="font-medium">
                  <span className={o.side === "buy" ? "text-gain" : "text-loss"}>{o.side === "buy" ? "Buy" : "Sell"}</span>{" "}
                  {sym.get(o.instrument_id)}
                  {o.reason === "liquidation" && <span className="ml-1 text-xs text-accent">(liquidation)</span>}
                  {o.order_type && o.order_type !== "market" && <span className="ml-1 text-xs text-muted">({o.order_type})</span>}
                </p>
                <p className="num text-xs text-muted">
                  {formatQty(o.quantity)} at {formatPrice(o.price)}
                </p>
                <p className="text-xs text-faint">{formatDateTime(o.created_at)}</p>
              </div>
              <div className="text-right">
                <Money value={o.gross} compact className="font-medium" />
                <p className="num text-xs text-muted">fee ₹{Number(o.fee).toFixed(2)}</p>
              </div>
            </li>
          ))}
        </ul>
      )}
      {view === "ledger" && (
        <ul className="card divide-y divide-line md:hidden">
          {(ledger ?? []).map((l) => (
            <li key={l.id} className="flex items-center justify-between gap-3 px-4 py-3 text-sm">
              <div className="min-w-0">
                <p>{LEDGER_LABELS[l.type] ?? l.type.replaceAll("_", " ")}</p>
                <p className="text-xs text-faint">{formatDateTime(l.created_at)} ({l.kind})</p>
              </div>
              <Money value={l.amount} signed compact />
            </li>
          ))}
        </ul>
      )}

      <div className="card hidden overflow-x-auto md:block">
        {view === "orders" ? (
          <table className="data">
            <thead>
              <tr>
                <th>Time (IST)</th>
                <th>Side</th>
                <th>Instrument</th>
                <th className="text-right">Units</th>
                <th className="text-right">Fill price</th>
                <th className="text-right">Value</th>
                <th className="text-right">Fee</th>
                <th>Price as of</th>
              </tr>
            </thead>
            <tbody>
              {(orders ?? []).length === 0 && (
                <tr><td colSpan={8} className="text-center text-muted">No orders yet.</td></tr>
              )}
              {(orders ?? []).map((o) => (
                <tr key={o.id}>
                  <td className="whitespace-nowrap">{formatDateTime(o.created_at)}</td>
                  <td className={o.side === "buy" ? "text-gain" : "text-loss"}>
                    {o.side}
                    {o.reason === "liquidation" && <span className="ml-1 text-xs text-accent">(liquidation)</span>}
                    {o.order_type && o.order_type !== "market" && <span className="ml-1 text-xs text-muted">({o.order_type})</span>}
                  </td>
                  <td>{sym.get(o.instrument_id)}</td>
                  <td className="num text-right">{formatQty(o.quantity)}</td>
                  <td className="num text-right">{formatPrice(o.price)}</td>
                  <td className="text-right"><Money value={o.gross} compact /></td>
                  <td className="text-right"><Money value={o.fee} compact /></td>
                  <td className="whitespace-nowrap text-muted">{formatDateTime(o.price_time)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        ) : (
          <table className="data">
            <thead>
              <tr>
                <th>Time (IST)</th>
                <th>Entry</th>
                <th>Affects</th>
                <th className="text-right">Amount</th>
                <th>Reference</th>
              </tr>
            </thead>
            <tbody>
              {(ledger ?? []).map((l) => (
                <tr key={l.id}>
                  <td className="whitespace-nowrap">{formatDateTime(l.created_at)}</td>
                  <td>{LEDGER_LABELS[l.type] ?? l.type.replaceAll("_", " ")}</td>
                  <td className="text-muted">{l.kind}</td>
                  <td className="text-right"><Money value={l.amount} signed compact /></td>
                  <td className="text-muted">{l.ref_type ? `${l.ref_type} #${l.ref_id}` : ""}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </div>
  );
}
