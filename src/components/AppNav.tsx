"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { signOut } from "@/app/(auth)/actions";
import { formatInr, formatPct } from "@/lib/format";
import { useHoldingsValue, usePositionsValue } from "@/lib/market/hooks";
import { FeedStatus } from "@/components/market/Live";

type Props = {
  name: string;
  isAdmin: boolean;
  cash: number;
  debt: number;
  startingCash: number;
  holdings: { instrument_id: number; quantity: number }[];
  positions: { instrument_id: number; margin: number; quantity: number; entry_price: number }[];
};

const DESKTOP = [
  { href: "/trade", label: "Markets" },
  { href: "/portfolio", label: "Portfolio" },
  { href: "/bank", label: "Bank" },
  { href: "/history", label: "History" },
  { href: "/report", label: "Report" },
  { href: "/leaderboard", label: "Leaderboard" },
];

const active = (path: string, href: string) =>
  path === href || path.startsWith(`${href}/`) || (href === "/leaderboard" && path.startsWith("/leagues"));

export function Logo() {
  return (
    <span className="flex items-center gap-2 font-semibold tracking-tight">
      <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-accent text-[15px] font-bold text-accent-ink">
        ₹
      </span>
      <span className="text-[15px] whitespace-nowrap">Trading Game</span>
    </span>
  );
}

/** Net worth that moves with the market: cash + holdings + leveraged positions − debt. */
export function useLiveNetWorth({ cash, debt, holdings, positions }: Pick<Props, "cash" | "debt" | "holdings" | "positions">) {
  const value = useHoldingsValue(holdings);
  const lev = usePositionsValue(positions);
  return Math.round((cash + value + lev - debt) * 100) / 100;
}

function NetWorth(props: Props) {
  const nw = useLiveNetWorth(props);
  const pnl = nw - props.startingCash;
  const pct = props.startingCash ? (pnl / props.startingCash) * 100 : 0;
  return (
    <Link href="/portfolio" className="flex flex-col items-end leading-tight" title="Game money, not real">
      <span className="text-[11px] text-muted">
        Net worth<span className="hidden sm:inline"> (game money)</span>
      </span>
      <span className="num flex items-baseline gap-2 text-sm font-semibold">
        {formatInr(nw)}
        <span className={`text-xs font-medium ${pnl >= 0 ? "text-gain" : "text-loss"}`}>{formatPct(pct)}</span>
      </span>
    </Link>
  );
}

export function AppNav(props: Props) {
  const path = usePathname();
  return (
    <header className="sticky top-0 z-40 border-b border-line bg-background/90 backdrop-blur supports-[backdrop-filter]:bg-background/75">
      <div className="mx-auto flex h-[var(--nav-h)] max-w-7xl items-center gap-6 px-3 sm:px-5">
        <Link href="/trade" aria-label="Trading Game home">
          <Logo />
        </Link>
        <nav className="hidden items-center gap-1 md:flex" aria-label="Main">
          {DESKTOP.map((l) => (
            <Link
              key={l.href}
              href={l.href}
              aria-current={active(path, l.href) ? "page" : undefined}
              className="rounded-lg px-3 py-1.5 text-sm text-muted hover:text-foreground aria-[current=page]:bg-surface-2 aria-[current=page]:text-foreground"
            >
              {l.label}
            </Link>
          ))}
        </nav>
        <span className="hidden lg:block">
          <FeedStatus />
        </span>
        <div className="ml-auto flex items-center gap-4">
          <NetWorth {...props} />
          <div className="hidden items-center gap-3 text-sm md:flex">
            {props.isAdmin && (
              <Link href="/admin" className="text-muted hover:text-foreground">Admin</Link>
            )}
            <Link href="/rules" className="text-muted hover:text-foreground">Rules</Link>
            <Link
              href="/account"
              className="flex h-8 w-8 items-center justify-center rounded-full bg-surface-3 text-xs font-semibold"
              title={props.name}
              aria-label={`Account: ${props.name}`}
            >
              {props.name.slice(0, 2).toUpperCase()}
            </Link>
            <form action={signOut}>
              <button className="text-muted hover:text-foreground">Log out</button>
            </form>
          </div>
        </div>
      </div>
    </header>
  );
}

const TABS = [
  { href: "/trade", label: "Markets", icon: "M3 17l5-5 4 4 8-8M15 8h5v5" },
  { href: "/portfolio", label: "Portfolio", icon: "M4 6h16v12H4zM4 10h16M8 14h3" },
  { href: "/bank", label: "Bank", icon: "M3 10l9-5 9 5M5 10v8m4-8v8m6-8v8m4-8v8M3 20h18" },
  { href: "/leaderboard", label: "Ranks", icon: "M8 21V11H3v10h5zm6.5 0V4h-5v17h5zM21 21v-7h-5v7h5z" },
  { href: "/account", label: "Me", icon: "M12 12a4 4 0 100-8 4 4 0 000 8zm-7 9a7 7 0 0114 0" },
];

/** Bottom tab bar on phones. */
export function TabBar() {
  const path = usePathname();
  return (
    <nav
      className="pb-safe fixed inset-x-0 bottom-0 z-40 border-t border-line bg-surface/95 backdrop-blur md:hidden"
      aria-label="Main"
    >
      <ul className="grid h-[var(--tab-h)] grid-cols-5">
        {TABS.map((t) => {
          const on = active(path, t.href) || (t.href === "/account" && ["/history", "/report", "/rules", "/admin"].includes(path));
          return (
            <li key={t.href}>
              <Link
                href={t.href}
                aria-current={on ? "page" : undefined}
                className={`flex h-full flex-col items-center justify-center gap-1 text-[11px] font-medium ${on ? "text-accent" : "text-muted"}`}
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden>
                  <path d={t.icon} />
                </svg>
                {t.label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
