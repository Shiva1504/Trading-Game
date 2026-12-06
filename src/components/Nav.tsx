import Link from "next/link";
import { signOut } from "@/app/(auth)/actions";
import { Money } from "@/components/Money";

const LINKS = [
  { href: "/trade", label: "Trade" },
  { href: "/portfolio", label: "Portfolio" },
  { href: "/bank", label: "Bank" },
  { href: "/history", label: "History" },
  { href: "/leaderboard", label: "Leaderboard" },
  { href: "/rules", label: "Rules" },
];

type Props = { cash: number | string; netWorth: number | string; name: string; isAdmin: boolean };

export function Nav({ cash, netWorth, name, isAdmin }: Props) {
  return (
    <header className="border-b border-line bg-surface">
      <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-x-6 gap-y-2 px-4 py-3">
        <Link href="/trade" className="font-semibold">
          INR <span className="text-accent">Trading Game</span>
        </Link>
        <nav className="flex gap-4 text-sm">
          {LINKS.map((l) => (
            <Link key={l.href} href={l.href} className="text-muted hover:text-foreground">
              {l.label}
            </Link>
          ))}
          {isAdmin && (
            <Link href="/admin" className="text-muted hover:text-foreground">Admin</Link>
          )}
        </nav>
        <div className="ml-auto flex items-center gap-4 text-sm">
          <span className="text-muted">
            Cash <Money value={cash} compact className="text-foreground" />
          </span>
          <span className="text-muted">
            Net worth <Money value={netWorth} className="text-foreground" />
          </span>
          <Link href="/account" className="text-muted hover:text-foreground">{name}</Link>
          <form action={signOut}>
            <button className="text-muted hover:text-foreground">Log out</button>
          </form>
        </div>
      </div>
    </header>
  );
}
