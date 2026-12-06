import Link from "next/link";
import { notFound } from "next/navigation";
import { Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";
import { InviteBox, LeaveButton, RemoveButton } from "../Forms";

type Row = {
  rank: number;
  member_id: number;
  display_name: string;
  role: "owner" | "member";
  net_worth: number | string | null;
  bankrupt: boolean;
  started: boolean;
  is_me: boolean;
};
type Season = { id: number; name: string; status: string };

export default async function LeaguePage({ params, searchParams }: PageProps<"/leagues/[id]">) {
  const { id: raw } = await params;
  const { season: rawSeason } = await searchParams;
  const id = Number(raw);
  if (!Number.isInteger(id)) notFound();

  const { supabase, account } = await getPlayer();
  const seasonId = Number(rawSeason) || account.season_id;
  const [{ data: league }, { data: board, error }, { data: seasons }] = await Promise.all([
    supabase.from("leagues").select("id, name, code, created_at").eq("id", id).maybeSingle<{ id: number; name: string; code: string }>(),
    supabase.rpc("league_board", { p_league_id: id, p_season_id: seasonId }),
    supabase.from("seasons").select("id, name, status").order("starts_at", { ascending: false }).limit(6).returns<Season[]>(),
  ]);
  if (!league || error) notFound();

  const rows = (board ?? []) as Row[];
  const me = rows.find((r) => r.is_me);
  const owner = me?.role === "owner";
  const current = seasonId === account.season_id;

  return (
    <div className="max-w-3xl space-y-4">
      <div>
        <Link href="/leagues" className="text-sm text-muted hover:text-foreground">‹ Leagues</Link>
        <div className="flex flex-wrap items-end justify-between gap-3">
          <h1 className="text-xl font-semibold">{league.name}</h1>
          {(seasons ?? []).length > 1 && (
            <nav className="seg no-scrollbar max-w-full overflow-x-auto" aria-label="Season">
              {(seasons ?? []).map((s) => (
                <Link key={s.id} href={`/leagues/${id}?season=${s.id}`} aria-current={s.id === seasonId ? "true" : undefined}>
                  {s.name.replace(/^Season /, "")}
                </Link>
              ))}
            </nav>
          )}
        </div>
        <p className="text-sm text-muted">
          Ranked by net worth{current ? ", live" : ", final"}. Same rules and game money as the main
          leaderboard; badges and titles only.
        </p>
      </div>

      <section className="card overflow-hidden">
        <ol className="divide-y divide-line">
          {rows.map((r) => (
            <li key={r.member_id} className={`flex items-center gap-3 px-4 py-3 ${r.is_me ? "bg-accent/10" : ""}`}>
              <span
                className={`num inline-flex h-8 min-w-8 items-center justify-center rounded-full px-1.5 text-sm font-semibold ${
                  r.started && r.rank === 1 && !r.bankrupt ? "bg-accent text-accent-ink" : "bg-surface-3"
                }`}
              >
                {r.started ? r.rank : "–"}
              </span>
              <div className="min-w-0 flex-1">
                <p className="truncate font-medium">
                  {r.display_name}
                  {r.is_me && <span className="ml-1.5 text-xs text-muted">(you)</span>}
                </p>
                <p className="text-xs text-muted">
                  {r.role === "owner" ? "Owner" : "Member"}
                  {r.bankrupt ? ", bankrupt" : ""}
                  {!r.started ? (current ? ", has not started this season" : ", did not play") : ""}
                </p>
              </div>
              <div className="text-right">
                {r.net_worth != null ? <Money value={r.net_worth} compact className="font-semibold" /> : <span className="text-muted">—</span>}
                {owner && !r.is_me && (
                  <p className="mt-0.5">
                    <RemoveButton leagueId={id} memberId={r.member_id} name={r.display_name} />
                  </p>
                )}
              </div>
            </li>
          ))}
        </ol>
      </section>

      <section className="card space-y-3 p-5">
        <h2 className="panel-title">Invite friends</h2>
        <InviteBox code={league.code} />
        <p className="text-xs text-muted">
          Anyone with the code can join. Friends need their own account, and must be 18 or older.
        </p>
      </section>

      <LeaveButton leagueId={id} owner={owner} />
    </div>
  );
}
