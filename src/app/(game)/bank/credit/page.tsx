import Link from "next/link";
import { Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";
import { formatDateTime, formatInr } from "@/lib/format";
import { DebtChart } from "./DebtChart";

type Num = number | string;

type Credit = {
  trust_level: number;
  max_trust: Num;
  cap_per_trust: Num;
  record: {
    loans: number;
    open: number;
    repaid_clean: number;
    repaid_late: number;
    defaulted: number;
    season_closed: number;
    missed_payments: number;
    liquidations: number;
    borrowed: Num;
    interest: Num;
  };
  events: { old: number; new: number; reason: "repaid" | "liquidation" | "bankruptcy"; at: string }[];
  loans: {
    id: number;
    season: string;
    tier: string;
    principal: Num;
    interest: Num;
    status: string;
    missed: number;
    opened_on: string;
  }[];
  debt_series: { t: string; debt: Num }[];
};

const REASON: Record<Credit["events"][number]["reason"], string> = {
  repaid: "Loan repaid with no missed payment",
  liquidation: "Coins were sold to cover a missed payment",
  bankruptcy: "Net worth reached zero",
};

const STATUS: Record<string, string> = {
  active: "Open",
  repaid: "Repaid",
  defaulted: "Defaulted",
  season_closed: "Closed at season end",
};

export default async function CreditPage() {
  const { supabase } = await getPlayer();
  const { data, error } = await supabase.rpc("my_credit");
  if (error) throw new Error(error.message);
  const c = data as Credit;
  const max = Number(c.max_trust) || 10;
  const per = Number(c.cap_per_trust) || 1000;
  const rec = c.record;
  const series = c.debt_series.map((p) => ({ t: p.t, debt: Number(p.debt) }));

  return (
    <div className="max-w-4xl space-y-4">
      <div>
        <Link href="/bank" className="text-sm text-muted hover:text-foreground">‹ Bank</Link>
        <h1 className="text-xl font-semibold">Credit record</h1>
        <p className="text-sm text-muted">
          How the game&apos;s bank sees you. This is a game score only: it is not a real credit
          score and is never shared outside the game.
        </p>
      </div>

      <section className="card p-5" aria-labelledby="ladder">
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <h2 id="ladder" className="panel-title">Trust level {c.trust_level} of {max}</h2>
          <p className="text-sm text-muted">
            Debt cap now <Money value={c.trust_level * per} compact />
          </p>
        </div>
        <ol className="mt-4 grid gap-1" style={{ gridTemplateColumns: `repeat(${max}, minmax(0, 1fr))` }}>
          {Array.from({ length: max }, (_, i) => i + 1).map((lvl) => {
            const reached = lvl <= c.trust_level;
            const here = lvl === c.trust_level;
            return (
              <li key={lvl} className="flex flex-col items-center gap-1.5" aria-current={here ? "step" : undefined}>
                <span
                  className={`block w-full rounded-sm ${reached ? "bg-accent" : "bg-surface-3"} ${here ? "h-3" : "h-2"}`}
                  style={{ opacity: reached && !here ? 0.55 : 1 }}
                />
                <span className={`num text-[11px] ${here ? "font-semibold text-foreground" : "text-faint"}`}>{lvl}</span>
                <span className="num hidden text-[10px] text-faint sm:block">₹{((lvl * per) / 1000).toLocaleString("en-IN")}k</span>
              </li>
            );
          })}
        </ol>
        <p className="mt-4 text-xs text-muted">
          Each loan repaid with no missed payment adds one level. A liquidation takes two away, and
          bankruptcy resets you to level 1. Total debt is also limited to 2× your net worth.
        </p>
      </section>

      <section className="card grid grid-cols-2 gap-px overflow-hidden bg-line sm:grid-cols-4" aria-label="Repayment record">
        <Stat label="Loans taken" value={rec.loans} note={`${formatInr(rec.borrowed)} borrowed`} />
        <Stat label="Repaid on time" value={rec.repaid_clean} note={rec.repaid_late ? `${rec.repaid_late} repaid late` : "No late repayments"} />
        <Stat label="Missed payments" value={rec.missed_payments} note={`${rec.liquidations} led to a forced sale`} warn={rec.missed_payments > 0} />
        <Stat label="Interest paid" value={formatInr(rec.interest)} note={rec.defaulted ? `${rec.defaulted} defaulted` : "No defaults"} warn={rec.defaulted > 0} />
      </section>

      <section className="card p-5">
        <h2 className="panel-title">Debt this season</h2>
        {series.length === 0 ? (
          <p className="mt-2 text-sm text-muted">You have not borrowed this season.</p>
        ) : (
          <div className="mt-3">
            <DebtChart points={series} />
          </div>
        )}
      </section>

      <div className="grid gap-4 md:grid-cols-2">
        <section className="card overflow-hidden">
          <h2 className="panel-title px-5 pt-4">Trust changes</h2>
          {c.events.length === 0 ? (
            <p className="px-5 pt-2 pb-5 text-sm text-muted">No changes recorded yet.</p>
          ) : (
            <ul className="mt-2 divide-y divide-line">
              {c.events.map((e, i) => (
                <li key={i} className="flex items-center justify-between gap-3 px-5 py-2.5 text-sm">
                  <div className="min-w-0">
                    <p>{REASON[e.reason]}</p>
                    <p className="text-xs text-faint">{formatDateTime(e.at)}</p>
                  </div>
                  <span className={`num shrink-0 ${e.new > e.old ? "text-gain" : "text-loss"}`}>
                    {e.old} → {e.new}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </section>

        <section className="card overflow-hidden">
          <h2 className="panel-title px-5 pt-4">All loans</h2>
          {c.loans.length === 0 ? (
            <p className="px-5 pt-2 pb-5 text-sm text-muted">No loans yet.</p>
          ) : (
            <ul className="mt-2 divide-y divide-line">
              {c.loans.map((l) => (
                <li key={l.id} className="flex items-center justify-between gap-3 px-5 py-2.5 text-sm">
                  <div className="min-w-0">
                    <Link href={`/bank/${l.id}`} className="text-accent">
                      #{l.id} <span className="capitalize">{l.tier}</span>
                    </Link>
                    <p className="text-xs text-faint">
                      {l.season.replace(/^Season /, "")}, opened {l.opened_on}
                    </p>
                  </div>
                  <div className="text-right">
                    <Money value={l.principal} compact />
                    <p className={`text-xs ${l.status === "defaulted" || l.missed > 0 ? "text-loss" : "text-muted"}`}>
                      {STATUS[l.status] ?? l.status}
                      {l.missed > 0 ? `, ${l.missed} missed` : ""}, interest {formatInr(l.interest)}
                    </p>
                  </div>
                </li>
              ))}
            </ul>
          )}
        </section>
      </div>
    </div>
  );
}

function Stat({ label, value, note, warn }: { label: string; value: React.ReactNode; note: string; warn?: boolean }) {
  return (
    <div className="bg-surface px-4 py-3">
      <p className="text-xs text-muted">{label}</p>
      <p className="num mt-0.5 text-lg font-semibold">{value}</p>
      <p className={`mt-0.5 text-xs ${warn ? "text-loss" : "text-muted"}`}>{note}</p>
    </div>
  );
}
