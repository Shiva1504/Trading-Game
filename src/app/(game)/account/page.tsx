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
    <div className="max-w-3xl space-y-6">
      <h1 className="text-2xl font-semibold">Account</h1>
      <section className="card p-5 text-sm">
        <dl className="grid grid-cols-[10rem_1fr] gap-y-2">
          <dt className="text-muted">Display name</dt><dd>{profile.display_name}</dd>
          <dt className="text-muted">Email</dt><dd>{user.email}</dd>
          <dt className="text-muted">Trust level</dt><dd>{profile.trust_level}</dd>
        </dl>
        <p className="mt-4 text-xs text-muted">
          We store only your email, display name, the time you confirmed you are 18+, and your game
          activity. No bank, card or identity details are ever collected.
        </p>
      </section>

      <section className="card p-5">
        <h2 className="mb-3 font-semibold">Badges and titles</h2>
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
            {(results ?? []).map((r) => `season ${r.season_id}: #${r.rank}${r.bankrupt ? " (bankrupt)" : ""}`).join(" · ")}
          </p>
        )}
      </section>

      <section className="card border-loss/40 p-5">
        <h2 className="mb-1 font-semibold">Delete account</h2>
        <p className="mb-3 text-sm text-muted">
          Removes your login, profile, trades, loans, badges and leaderboard entries. This cannot be undone.
        </p>
        <DeleteForm />
      </section>
    </div>
  );
}
