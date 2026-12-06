import { Nav } from "@/components/Nav";
import { getPlayer, getSummary } from "@/lib/game";

export default async function GameLayout({ children }: LayoutProps<"/">) {
  const { profile } = await getPlayer();
  const summary = await getSummary();
  return (
    <>
      <Nav cash={summary.cash} netWorth={summary.net_worth} name={profile.display_name} />
      <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-6">{children}</main>
    </>
  );
}
