import Link from "next/link";
import { getPlayer } from "@/lib/game";
import { CreateLeagueForm, JoinLeagueForm } from "./Forms";

type MyLeague = { league_id: number; name: string; code: string; role: string; members: number; my_rank: number | null };

export default async function LeaguesPage() {
  const { supabase } = await getPlayer();
  const { data, error } = await supabase.rpc("my_leagues");
  if (error) throw new Error(error.message);
  const leagues = (data ?? []) as MyLeague[];

  return (
    <div className="max-w-4xl space-y-4">
      <div>
        <Link href="/leaderboard" className="text-sm text-muted hover:text-foreground">‹ Leaderboard</Link>
        <h1 className="text-xl font-semibold">Friend leagues</h1>
        <p className="text-sm text-muted">
          A private leaderboard for you and your friends over the same season. Everyone plays with
          their own game money as usual; nothing is pooled, staked or won.
        </p>
      </div>

      {leagues.length > 0 && (
        <ul className="card divide-y divide-line">
          {leagues.map((l) => (
            <li key={l.league_id}>
              <Link href={`/leagues/${l.league_id}`} className="flex items-center justify-between gap-4 px-5 py-3.5 hover:bg-surface-2">
                <div className="min-w-0">
                  <p className="truncate font-medium">{l.name}</p>
                  <p className="text-xs text-muted">
                    {l.members} member{l.members === 1 ? "" : "s"}
                    {l.role === "owner" ? ", you own it" : ""}
                  </p>
                </div>
                <div className="text-right">
                  <p className="num text-lg font-semibold">{l.my_rank ? `#${l.my_rank}` : "—"}</p>
                  <p className="text-[11px] text-muted">your place</p>
                </div>
              </Link>
            </li>
          ))}
        </ul>
      )}

      <div className="grid gap-4 md:grid-cols-2">
        <section className="card p-5">
          <h2 className="panel-title mb-1">Start a league</h2>
          <p className="mb-4 text-sm text-muted">You get an invite code to share. Up to 50 players.</p>
          <CreateLeagueForm />
        </section>
        <section className="card p-5">
          <h2 className="panel-title mb-1">Join with a code</h2>
          <p className="mb-4 text-sm text-muted">Ask the friend who started the league for its code.</p>
          <JoinLeagueForm />
        </section>
      </div>
    </div>
  );
}
