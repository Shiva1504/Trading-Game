import Link from "next/link";
import { signOut } from "@/app/(auth)/actions";
import { getPlayer } from "@/lib/game";
import { DeleteForm } from "./DeleteForm";

type Badge = { id: number; title: string; description: string; season_id: number; awarded_at: string };
type Result = { season_id: number; rank: number; net_worth: number | string; bankrupt: boolean };

export default async function AccountPage() {
  const { supabase, user, profile } = await getPlayer();
  const [{ data: badges }, { data: results }] = await Promise.all([
    supabase.from("badges").select("*").order("awarded_at", { ascending: false }).returns<Badge[]>(),
    supabase.from("season_results").select("season_id, rank, net_worth, bankrupt").order("season_id", { ascending: false }).returns<Result[]>(),
  ]);

  return (
    <div className="max-w-3xl space-y-4">
      <div className="flex items-center gap-3">
        <span className="flex h-12 w-12 items-center justify-center rounded-full bg-surface-3 font-semibold">
          {profile.display_name.slice(0, 2).toUpperCase()}
        </span>
        <div>
          <h1 className="text-xl font-semibold">{profile.display_name}</h1>
          <p className="text-sm text-muted">Trust level {profile.trust_level}</p>
        </div>
      </div>

      <nav className="card divide-y divide-line md:hidden" aria-label="More">
        {[
          ["/history", "Order history"],
          ["/report", "Season report"],
          ["/bank/credit", "Credit record"],
          ["/leaderboard", "Leaderboard"],
          ["/leagues", "Friend leagues"],
          ["/rules", "Rules and how borrowing works"],
          ...(profile.is_admin ? [["/admin", "Admin"]] : []),
        ].map(([href, label]) => (
          <Link key={href} href={href} className="flex items-center justify-between px-4 py-3.5 text-sm">
            {label}
            <span aria-hidden className="text-muted">›</span>
          </Link>
        ))}
        <form action={signOut}>
          <button className="w-full px-4 py-3.5 text-left text-sm text-loss">Log out</button>
        </form>
      </nav>

      <section className="card p-5 text-sm">
        <dl className="grid grid-cols-[8rem_minmax(0,1fr)] gap-y-2 sm:grid-cols-[10rem_minmax(0,1fr)]">
          <dt className="text-muted">Display name</dt><dd>{profile.display_name}</dd>
          <dt className="text-muted">Email</dt><dd className="truncate">{user.email}</dd>
          <dt className="text-muted">Trust level</dt><dd>{profile.trust_level}</dd>
        </dl>
        <p className="mt-4 text-xs text-muted">
          We store only your email, display name, the time you confirmed you are 18+, and your game
          activity. No bank, card or identity details are ever collected.
        </p>
      </section>

      <section className="card p-5">
        <h2 className="panel-title mb-3">Badges and titles</h2>
        {(badges ?? []).length === 0 ? (
          <p className="text-sm text-muted">Badges are awarded when a season closes. They have no cash value.</p>
        ) : (
          <ul className="grid gap-3 sm:grid-cols-2">
            {(badges ?? []).map((b) => (
              <li key={b.id} className="rounded-lg border border-line p-3">
                <p className="font-medium text-accent">{b.title}</p>
                <p className="text-xs text-muted">{b.description}</p>
              </li>
            ))}
          </ul>
        )}
        {(results ?? []).length > 0 && (
          <p className="mt-4 text-xs text-muted">
            Past finishes:{" "}
            {(results ?? []).map((r) => `season ${r.season_id}: #${r.rank}${r.bankrupt ? " (bankrupt)" : ""}`).join(", ")}
          </p>
        )}
      </section>

      <section className="card border-loss/40 p-5">
        <h2 className="panel-title mb-1">Delete account</h2>
        <p className="mb-3 text-sm text-muted">
          Removes your login, profile, trades, loans, badges and leaderboard entries. This cannot be undone.
        </p>
        <DeleteForm />
      </section>
    </div>
  );
}
