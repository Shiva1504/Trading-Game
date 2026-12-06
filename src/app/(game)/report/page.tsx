import Link from "next/link";
import { GameMoneyTag, Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";
import { formatInr, formatPrice, formatQty, toNum } from "@/lib/format";
import type { PositionRow } from "@/lib/types";

type Num = number | string;

type CoinRow = {
  instrument_id: number;
  symbol: string;
  name: string;
  trades: number;
  bought: Num;
  sold: Num;
  fees: Num;
  realised: Num;
  open_quantity: Num;
  forced_sales: number;
  forced_value: Num;
};

type LoanRow = {
  id: number;
  tier: string;
  repayment: "lump" | "emi";
  principal: Num;
  term_days: number;
  interest: Num;
  penalty: Num;
  status: string;
  missed: number;
  liquidated: boolean;
};

type Report = {
  season: { id: number; name: string; status: string };
  final: boolean;
  status: string;
  rank: number | null;
  players: number | null;
  start: Num;
  net_worth: Num;
  fees: Num;
  interest: Num;
  penalty_interest: Num;
  market_result: Num;
  debt: Num;
  coins: CoinRow[];
  loans: LoanRow[];
  badges: { title: string; description: string }[];
};

type SeasonRow = { season_id: number; name: string; status: string; account_status: string };
type Lev = PositionRow & { instruments: { symbol: string } | null };

export default async function ReportPage({ searchParams }: PageProps<"/report">) {
  const { season } = await searchParams;
  const { supabase, account } = await getPlayer();
  const seasonId = Number(season) || account.season_id;

  const [{ data: report, error }, { data: seasons }, { data: lev }] = await Promise.all([
    supabase.rpc("my_season_report", { p_season_id: seasonId }),
    supabase.rpc("my_seasons"),
    supabase
      .from("positions")
      .select("*, instruments(symbol), accounts!inner(season_id)")
      .eq("accounts.season_id", seasonId)
      .order("id")
      .returns<Lev[]>(),
  ]);
  if (error) throw new Error(error.message);
  const r = report as Report | null;
  const list = (seasons ?? []) as SeasonRow[];

  return (
    <div className="max-w-4xl space-y-4">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="text-xl font-semibold">Season report</h1>
          <p className="text-sm text-muted">
            Where your game money went, and what each decision cost. Game money, not real{" "}
            <GameMoneyTag compact />
          </p>
        </div>
        {list.length > 1 && (
          <nav className="seg max-w-full overflow-x-auto no-scrollbar" aria-label="Season">
            {list.map((s) => (
              <Link
                key={s.season_id}
                href={`/report?season=${s.season_id}`}
                aria-current={s.season_id === seasonId ? "true" : undefined}
              >
                {s.name.replace(/^Season /, "")}
              </Link>
            ))}
          </nav>
        )}
      </div>

      {!r ? (
        <p className="card p-6 text-sm text-muted">You did not play in that season.</p>
      ) : (
        <>
          <Standing r={r} />
          <MoneyTrail r={r} />
          <Decisions r={r} positions={lev ?? []} />
          <Coins coins={r.coins} />
          <Leveraged positions={lev ?? []} />
          {r.badges.length > 0 && (
            <section className="card p-5">
              <h2 className="panel-title mb-3">Badges this season</h2>
              <ul className="grid gap-3 sm:grid-cols-2">
                {r.badges.map((b) => (
                  <li key={b.title} className="rounded-lg border border-line p-3">
                    <p className="font-medium text-accent">{b.title}</p>
                    <p className="text-xs text-muted">{b.description}</p>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </>
      )}
    </div>
  );
}

function Standing({ r }: { r: Report }) {
  const change = toNum(r.net_worth) - toNum(r.start);
  return (
    <section className="card flex flex-wrap items-baseline justify-between gap-x-6 gap-y-2 px-5 py-4">
      <div>
        <p className="text-sm text-muted">
          {r.season.name}, {r.final ? "final result" : "so far (prices are live)"}
        </p>
        <p className="mt-1 text-2xl font-semibold">
          <Money value={r.net_worth} />
        </p>
      </div>
      <div className="text-right text-sm">
        <p className={change >= 0 ? "text-gain" : "text-loss"}>
          <span className="num">{change >= 0 ? "+" : "−"}{formatInr(Math.abs(change))}</span> since the start
        </p>
        <p className="text-muted">
          {r.final && r.rank
            ? `Finished #${r.rank} of ${r.players}${r.status === "bankrupt" ? " (bankrupt)" : ""}`
            : r.status === "bankrupt"
              ? "Bankrupt: season ended early"
              : "Season still running"}
        </p>
      </div>
    </section>
  );
}

/**
 * Waterfall: start, then each thing that moved net worth, ending at net worth. Every bar
 * sits on one shared scale, so the lengths compare directly.
 */
function MoneyTrail({ r }: { r: Report }) {
  const start = toNum(r.start);
  const market = toNum(r.market_result);
  const fees = toNum(r.fees);
  const interest = toNum(r.interest);
  const penalty = toNum(r.penalty_interest);
  const end = toNum(r.net_worth);

  const steps: { label: string; note: string; delta: number; total?: boolean }[] = [
    { label: "Starting cash", note: "Given once at the start of the season", delta: start, total: true },
    { label: "Price moves", note: "What the coins you held did, sold or not", delta: market },
    { label: "Trading fees", note: "0.1% of every buy and sell", delta: -fees },
    {
      label: "Loan interest",
      note: penalty > 0 ? `Includes ${formatInr(penalty)} at the late (penalty) rate` : "Charged daily on what you owed",
      delta: -interest,
    },
  ];

  let run = 0;
  const bars = steps.map((s) => {
    const from = s.total ? 0 : run;
    run = s.total ? s.delta : run + s.delta;
    return { ...s, from, to: run };
  });
  bars.push({ label: "Net worth", note: "Cash + coins at current prices − debt", delta: end, total: true, from: 0, to: end });

  const lo = Math.min(0, ...bars.flatMap((b) => [b.from, b.to]));
  const hi = Math.max(1, ...bars.flatMap((b) => [b.from, b.to]));
  const pct = (v: number) => ((v - lo) / (hi - lo)) * 100;

  return (
    <section className="card p-5" aria-labelledby="trail">
      <h2 id="trail" className="panel-title">Where the money went</h2>
      <p className="mb-4 text-xs text-muted">
        These four parts always add up to your net worth. Borrowing itself does not change it:
        a loan adds the same amount to cash and to debt.
      </p>
      <ol className="space-y-3">
        {bars.map((b) => {
          const left = pct(Math.min(b.from, b.to));
          const width = Math.max(pct(Math.max(b.from, b.to)) - left, 0.4);
          const tone = b.total ? "bg-accent" : b.delta >= 0 ? "bg-gain" : "bg-loss";
          return (
            <li key={b.label} className="grid grid-cols-[minmax(0,9rem)_minmax(0,1fr)] items-center gap-3 sm:grid-cols-[11rem_minmax(0,1fr)_8rem]">
              <div className="min-w-0">
                <p className={`text-sm ${b.total ? "font-semibold" : ""}`}>{b.label}</p>
                <p className="truncate text-[11px] text-faint" title={b.note}>{b.note}</p>
              </div>
              <div className="relative h-6 rounded bg-background" aria-hidden>
                {lo < 0 && <span className="absolute inset-y-0 w-px bg-line-strong" style={{ left: `${pct(0)}%` }} />}
                <span
                  className={`absolute inset-y-1 rounded-sm ${tone} ${b.total ? "" : "opacity-85"}`}
                  style={{ left: `${left}%`, width: `${width}%` }}
                />
              </div>
              <p
                className={`num col-span-2 text-right text-sm sm:col-span-1 ${
                  b.total ? "font-semibold" : b.delta > 0 ? "text-gain" : b.delta < 0 ? "text-loss" : "text-muted"
                }`}
              >
                {b.total ? formatInr(b.delta) : `${b.delta >= 0 ? "+" : "−"}${formatInr(Math.abs(b.delta))}`}
              </p>
            </li>
          );
        })}
      </ol>
    </section>
  );
}

function loanLine(l: LoanRow) {
  const kind = `${l.tier} loan of ${formatInr(l.principal)} for ${l.term_days} day${l.term_days === 1 ? "" : "s"}`;
  const cost = toNum(l.interest);
  const parts = [`cost ${formatInr(cost)} in interest`];
  if (toNum(l.penalty) > 0) parts.push(`${formatInr(l.penalty)} of it at the late rate`);
  if (l.missed > 0) parts.push(`${l.missed} payment${l.missed === 1 ? " was" : "s were"} missed`);
  if (l.liquidated) parts.push("coins were sold to cover it");
  const end =
    l.status === "active"
      ? "Still open."
      : l.status === "repaid"
        ? l.missed > 0
          ? "Repaid late."
          : "Repaid on time (trust +1)."
        : l.status === "defaulted"
          ? "Defaulted when net worth reached zero."
          : "Closed when the season ended.";
  return { kind, detail: `${parts.join(", ")}. ${end}` };
}

function Decisions({ r, positions }: { r: Report; positions: Lev[] }) {
  const trades = r.coins.reduce((n, c) => n + c.trades, 0);
  const forced = r.coins.reduce((n, c) => n + c.forced_sales, 0);
  const forcedValue = r.coins.reduce((n, c) => n + toNum(c.forced_value), 0);
  const items: { title: string; detail: string; cost: number }[] = [];

  if (trades > 0) {
    items.push({
      title: `${trades} trade${trades === 1 ? "" : "s"}`,
      detail: "Each buy and sell paid the 0.1% fee, so trading often costs more than trading rarely.",
      cost: toNum(r.fees),
    });
  }
  for (const l of r.loans) {
    const { kind, detail } = loanLine(l);
    items.push({ title: `Loan #${l.id}: ${kind}`, detail, cost: toNum(l.interest) });
  }
  const closed = positions.filter((p) => p.status !== "open");
  if (closed.length > 0) {
    const wiped = closed.filter((p) => p.status === "liquidated");
    const lost = wiped.reduce((n, p) => n + toNum(p.margin), 0);
    const result = closed.reduce((n, p) => n + toNum(p.returned) - toNum(p.margin) - toNum(p.open_fee), 0);
    items.push({
      title: `${closed.length} leveraged position${closed.length === 1 ? "" : "s"}`,
      detail:
        `Together they ${result >= 0 ? "added" : "took away"} ${formatInr(Math.abs(result))} after fees. ` +
        (wiped.length
          ? `${wiped.length} hit ${wiped.length === 1 ? "its" : "their"} closing level, losing ${formatInr(lost)} of margin.`
          : "None hit the closing level."),
      cost: 0,
    });
  }
  if (forced > 0) {
    items.push({
      title: `${forced} forced sale${forced === 1 ? "" : "s"}`,
      detail: `The bank sold ${formatInr(forcedValue)} of coins at the market price to cover overdue payments, whatever that price was.`,
      cost: 0,
    });
  }

  return (
    <section className="card overflow-hidden">
      <h2 className="panel-title px-5 pt-4">What each decision cost</h2>
      {items.length === 0 ? (
        <p className="px-5 pt-2 pb-5 text-sm text-muted">No trades or loans this season.</p>
      ) : (
        <ul className="mt-2 divide-y divide-line">
          {items.map((it) => (
            <li key={it.title} className="flex items-start justify-between gap-4 px-5 py-3">
              <div className="min-w-0">
                <p className="text-sm font-medium first-letter:uppercase">{it.title}</p>
                <p className="text-xs text-muted">{it.detail}</p>
              </div>
              {it.cost > 0 && (
                <span className="num shrink-0 text-sm text-loss">−{formatInr(it.cost)}</span>
              )}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function Coins({ coins }: { coins: CoinRow[] }) {
  if (coins.length === 0) return null;
  return (
    <section className="card overflow-x-auto">
      <h2 className="panel-title px-5 pt-4">By coin</h2>
      <p className="px-5 text-xs text-muted">
        Realised result is what sales brought in minus what those units cost, fees included.
      </p>
      <table className="data mt-2 min-w-[40rem]">
        <thead>
          <tr>
            <th>Coin</th>
            <th className="text-right">Trades</th>
            <th className="text-right">Bought</th>
            <th className="text-right">Sold</th>
            <th className="text-right">Fees</th>
            <th className="text-right">Realised</th>
            <th className="text-right">Still held</th>
          </tr>
        </thead>
        <tbody>
          {coins.map((c) => (
            <tr key={c.instrument_id}>
              <td>
                <span className="font-medium">{c.symbol}</span>
                {c.forced_sales > 0 && <span className="ml-1 text-xs text-accent">({c.forced_sales} forced)</span>}
              </td>
              <td className="num text-right">{c.trades}</td>
              <td className="num text-right">{formatInr(c.bought)}</td>
              <td className="num text-right">{formatInr(c.sold)}</td>
              <td className="num text-right">{formatInr(c.fees)}</td>
              <td className="text-right"><Money value={c.realised} signed compact /></td>
              <td className="num text-right text-muted">{toNum(c.open_quantity) > 0 ? formatQty(c.open_quantity) : "—"}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  );
}

const REASON: Record<string, string> = {
  player: "Closed by you",
  liquidation: "Hit its closing level",
  season_end: "Closed at season end",
  bank: "Closed by the bank",
};

function Leveraged({ positions }: { positions: Lev[] }) {
  if (positions.length === 0) return null;
  return (
    <section className="card overflow-x-auto">
      <h2 className="panel-title px-5 pt-4">Leveraged positions</h2>
      <p className="px-5 text-xs text-muted">Result is what came back minus the margin, after both fees.</p>
      <table className="data mt-2 min-w-[40rem]">
        <thead>
          <tr>
            <th>Position</th>
            <th className="text-right">Margin</th>
            <th className="text-right">Entry</th>
            <th className="text-right">Exit</th>
            <th className="text-right">Result</th>
            <th>How it ended</th>
          </tr>
        </thead>
        <tbody>
          {positions.map((p) => {
            const result = p.status === "open" ? null : toNum(p.returned) - toNum(p.margin) - toNum(p.open_fee);
            return (
              <tr key={p.id}>
                <td>
                  <span className="font-medium">{p.instruments?.symbol}</span>{" "}
                  <span className="text-xs text-accent">{p.leverage}×</span>
                </td>
                <td className="num text-right">{formatInr(p.margin)}</td>
                <td className="num text-right">{formatPrice(p.entry_price)}</td>
                <td className="num text-right">{p.exit_price != null ? formatPrice(p.exit_price) : "—"}</td>
                <td className="text-right">{result == null ? <span className="text-muted">open</span> : <Money value={result} signed compact />}</td>
                <td className={p.status === "liquidated" ? "text-loss" : "text-muted"}>
                  {p.status === "open" ? "Still open" : REASON[p.close_reason ?? ""] ?? p.close_reason}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </section>
  );
}
