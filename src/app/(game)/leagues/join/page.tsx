import Link from "next/link";
import { getPlayer } from "@/lib/game";
import { JoinLeagueForm } from "../Forms";

type Preview = { name?: string; members?: number; is_member?: boolean; error?: string };

/** Landing page for an invite link: shows the league, joins only on a button press. */
export default async function JoinPage({ searchParams }: PageProps<"/leagues/join">) {
  const { code: raw } = await searchParams;
  const code = typeof raw === "string" ? raw : "";
  const { supabase } = await getPlayer();
  const { data } = code ? await supabase.rpc("league_preview", { p_code: code }) : { data: null };
  const p = data as Preview | null;

  return (
    <div className="mx-auto max-w-md space-y-4 pt-4">
      <section className="card p-6">
        {p?.name ? (
          <>
            <p className="text-sm text-muted">You are invited to the friend league</p>
            <h1 className="mt-1 text-2xl font-semibold">{p.name}</h1>
            <p className="mt-1 text-sm text-muted">
              {p.members} member{p.members === 1 ? "" : "s"}. A private leaderboard over the normal
              season; nothing is staked or won.
            </p>
            <div className="mt-5">
              {p.is_member ? (
                <Link href="/leagues" className="btn btn-primary w-full">You are already in it: open leagues</Link>
              ) : (
                <JoinLeagueForm code={code} />
              )}
            </div>
          </>
        ) : (
          <>
            <h1 className="text-xl font-semibold">Join a friend league</h1>
            {p?.error && <p className="mt-2 text-sm text-loss">{p.error}</p>}
            <div className="mt-4">
              <JoinLeagueForm code={code} />
            </div>
          </>
        )}
      </section>
    </div>
  );
}
