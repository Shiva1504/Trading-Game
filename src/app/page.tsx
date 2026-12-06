import Link from "next/link";
import { createClient } from "@/lib/supabase/server";

const POINTS = [
  ["Start with ₹1,000", "Every season you get ₹1,000 of game money. You can never buy more."],
  ["Trade real prices", "Buy and sell crypto at real INR prices, with a small simulated fee."],
  ["Learn what debt costs", "Borrow from the in-game bank and see interest, EMIs and missed payments play out."],
  ["Compete for badges", "Monthly seasons and a net-worth leaderboard. Rewards are badges and titles only."],
];

export default async function Home({ searchParams }: PageProps<"/">) {
  const { deleted } = await searchParams;
  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  const signedIn = Boolean(data?.claims?.sub);

  return (
    <main className="mx-auto w-full max-w-4xl px-6 py-16">
      {deleted === "1" && (
        <p className="mb-8 rounded-lg border border-line bg-surface p-3 text-sm">
          Your account and all its data have been deleted.
        </p>
      )}
      <p className="text-sm font-medium uppercase tracking-widest text-accent">Game money, not real</p>
      <h1 className="mt-3 text-4xl font-semibold leading-tight md:text-5xl">
        Practise trading and borrowing
        <br />
        before real money is ever at risk.
      </h1>
      <p className="mt-4 max-w-2xl text-muted">
        A trading game for adults in India. Every rupee in it is virtual: nothing is deposited,
        bought, won or withdrawn, and the game never tells you what to buy.
      </p>
      <div className="mt-8 flex gap-3">
        {signedIn ? (
          <Link href="/trade" className="btn btn-primary">Go to the game</Link>
        ) : (
          <>
            <Link href="/signup" className="btn btn-primary">Create an account (18+)</Link>
            <Link href="/login" className="btn btn-ghost">Log in</Link>
          </>
        )}
        <Link href="/rules" className="btn btn-ghost">How it works</Link>
      </div>
      <div className="mt-14 grid gap-4 sm:grid-cols-2">
        {POINTS.map(([title, body]) => (
          <div key={title} className="card p-5">
            <h2 className="font-semibold">{title}</h2>
            <p className="mt-1 text-sm text-muted">{body}</p>
          </div>
        ))}
      </div>
    </main>
  );
}
