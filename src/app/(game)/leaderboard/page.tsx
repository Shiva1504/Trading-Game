import Link from "next/link";
import { Money } from "@/components/Money";
import { getPlayer } from "@/lib/game";

type Row = { rank: number; display_name: string; net_worth: number | string; bankrupt: boolean; is_me: boolean };
type Season = { id: number; name: string; starts_at: string; ends_at: string; status: string };

export default async function LeaderboardPage({ searchParams }: PageProps<"/leaderboard">) {
  const { season: rawSeason } = await searchParams;
  const { supabase, account } = await getPlayer();
  const seasonId = Number(rawSeason) || account.season_id;
  const [{ data: seasons }, { data }] = await Promise.all([
    supabase.from("seasons").select("*").order("starts_at", { ascending: false }).limit(12).returns<Season[]>(),
    supabase.rpc("leaderboard", { p_season_id: seasonId, p_limit: 100 }),
  ]);
  const season = (seasons ?? []).find((s) => s.id === seasonId);
  const rows = (data ?? []) as Row[];

  const daysLeft = season
    ? Math.max(0, Math.ceil((new Date(season.ends_at).getTime() - Date.now()) / 86_400_000))
    : 0;

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-end justify-between gap-2">
        <div>
          <h1 className="text-xl font-semibold">Leaderboard</h1>
          <p className="text-sm text-muted">
            Ranked by net worth (cash + holdings − debt). Rewards are badges and titles only — no
            cash or prizes of any value.
            {season?.status === "active" && <> {daysLeft} day{daysLeft === 1 ? "" : "s"} left in {season.name}.</>}
          </p>
        </div>
        <div className="flex max-w-full flex-wrap items-center gap-2">
          <Link href="/leagues" className="btn btn-ghost min-h-0 px-3 py-1.5 text-sm">Friend leagues</Link>
          <nav className="seg no-scrollbar max-w-full overflow-x-auto" aria-label="Season">
            {(seasons ?? []).map((s) => (
              <Link
                key={s.id}
                href={`/leaderboard?season=${s.id}`}
                aria-current={s.id === seasonId ? "true" : undefined}
              >
                {s.name}
              </Link>
            ))}
          </nav>
        </div>
      </div>
      <div className="card overflow-x-auto">
        <table className="data">
          <thead>
            <tr><th className="w-16">Rank</th><th>Player</th><th className="text-right">Net worth</th></tr>
          </thead>
          <tbody>
            {rows.length === 0 && (
              <tr><td colSpan={3} className="text-center text-muted">No players yet.</td></tr>
            )}
            {rows.map((r, i) => (
              <tr key={i} className={r.is_me ? "bg-accent/10" : ""}>
                <td>
                  <span
                    className={`num inline-flex h-7 min-w-7 items-center justify-center rounded-full px-1.5 text-xs font-semibold ${
                      r.rank <= 3 ? "bg-accent text-accent-ink" : "bg-surface-3"
                    }`}
                  >
                    {r.rank}
                  </span>
                </td>
                <td>
                  {r.display_name}
                  {r.is_me && <span className="ml-2 text-xs text-accent">you</span>}
                  {r.bankrupt && <span className="ml-2 text-xs text-loss">bankrupt</span>}
                </td>
                <td className="text-right"><Money value={r.net_worth} compact className="font-medium" /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}
