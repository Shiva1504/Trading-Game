import Link from "next/link";
import { Logo } from "@/components/AppNav";
import { Disclaimer } from "@/components/Disclaimer";
import { createClient } from "@/lib/supabase/server";

const POINTS = [
  ["₹1,000 each season", "Every month starts fresh with ₹1,000 of game money. You can never buy more."],
  ["A market that never sleeps", "Eight coins on a simulated market that moves every second, with candles from one second to one day."],
  ["Learn what debt costs", "Borrow from the game bank and watch interest, EMIs and missed payments play out."],
  ["Badges, not prizes", "Monthly leaderboard by net worth. Rewards are badges and titles only."],
];

/** Decorative candles for the hero: a fixed pseudo-random walk, so it renders the same every time. */
function HeroCandles() {
  const bars: { o: number; c: number; h: number; l: number }[] = [];
  let p = 50;
  let seed = 7;
  const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
  for (let i = 0; i < 46; i++) {
    const o = p;
    const c = Math.min(92, Math.max(8, o + (rnd() - 0.47) * 12));
    bars.push({ o, c, h: Math.max(o, c) + rnd() * 5, l: Math.min(o, c) - rnd() * 5 });
    p = c;
  }
  const W = 9;
  return (
    <svg viewBox={`0 0 ${bars.length * W} 100`} className="h-full w-full" preserveAspectRatio="none" aria-hidden>
      {bars.map((b, i) => {
        const up = b.c >= b.o;
        const x = i * W + W / 2;
        const color = up ? "var(--gain)" : "var(--loss)";
        return (
          <g key={i} opacity={0.35 + (i / bars.length) * 0.65}>
            <line x1={x} x2={x} y1={100 - b.h} y2={100 - b.l} stroke={color} strokeWidth={1} vectorEffect="non-scaling-stroke" />
            <rect x={x - 2.6} width={5.2} y={100 - Math.max(b.o, b.c)} height={Math.max(Math.abs(b.c - b.o), 0.8)} fill={color} rx={0.6} />
          </g>
        );
      })}
    </svg>
  );
}

export default async function Home({ searchParams }: PageProps<"/">) {
  const { deleted } = await searchParams;
  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  const signedIn = Boolean(data?.claims?.sub);

  return (
    <>
      <header className="mx-auto flex w-full max-w-6xl items-center justify-between px-5 py-4">
        <Logo />
        <nav className="flex items-center gap-4 text-sm">
          <Link href="/rules" className="text-muted hover:text-foreground">How it works</Link>
          {!signedIn && <Link href="/login" className="text-muted hover:text-foreground">Log in</Link>}
        </nav>
      </header>
      <main className="mx-auto w-full max-w-6xl flex-1 px-5 pb-10">
        {deleted === "1" && (
          <p className="mb-6 rounded-xl border border-line bg-surface p-3 text-sm">
            Your account and all its data have been deleted.
          </p>
        )}
        <section className="relative overflow-hidden rounded-3xl border border-line bg-surface">
          <div className="relative max-w-xl px-6 pt-10 pb-6 sm:px-10 sm:pt-14 md:pb-16">
            <span className="inline-flex rounded-md border border-accent/30 bg-accent/10 px-2 py-1 text-xs font-medium text-accent">
              Game money, not real
            </span>
            <h1 className="mt-5 text-[2.4rem] leading-[1.05] font-semibold tracking-tight sm:text-6xl">
              Learn to trade before real money is on the line.
            </h1>
            <p className="mt-5 max-w-md text-[17px] leading-relaxed text-muted">
              A trading game for adults in India. Buy and sell on a live simulated market, borrow
              from the game bank, and see how your choices play out. Nothing is deposited, won or
              withdrawn.
            </p>
            <div className="mt-8 flex flex-wrap gap-3">
              {signedIn ? (
                <Link href="/trade" className="btn btn-primary h-12 px-6 text-base">Open the markets</Link>
              ) : (
                <>
                  <Link href="/signup" className="btn btn-primary h-12 px-6 text-base">Start with ₹1,000</Link>
                  <Link href="/login" className="btn btn-ghost h-12 px-6 text-base">Log in</Link>
                </>
              )}
            </div>
            <p className="mt-3 text-xs text-faint">18+ only. Free. No payments of any kind.</p>
          </div>
          <div className="pointer-events-none h-40 px-3 pb-4 md:absolute md:inset-y-10 md:right-6 md:left-[52%] md:h-auto md:p-0">
            <HeroCandles />
          </div>
        </section>

        <section className="mt-6 grid gap-px overflow-hidden rounded-2xl border border-line bg-line sm:grid-cols-2 lg:grid-cols-4">
          {POINTS.map(([title, body]) => (
            <div key={title} className="bg-surface p-5">
              <h2 className="font-semibold">{title}</h2>
              <p className="mt-1.5 text-sm leading-relaxed text-muted">{body}</p>
            </div>
          ))}
        </section>
      </main>
      <Disclaimer className="mx-auto w-full max-w-6xl px-5" />
    </>
  );
}
