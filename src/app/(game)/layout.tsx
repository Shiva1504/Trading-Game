import { Nav } from "@/components/Nav";
import { getPlayer, getSummary } from "@/lib/game";

export default async function GameLayout({ children }: LayoutProps<"/">) {
  const { profile } = await getPlayer();
  const summary = await getSummary();
  return (
    <>
      <Nav cash={summary.cash} netWorth={summary.net_worth} name={profile.display_name} isAdmin={profile.is_admin} />
      {summary.status === "bankrupt" && (
        <div className="border-b border-loss/40 bg-loss/10 px-4 py-2 text-center text-sm">
          Your net worth reached zero, so your season has ended. You can look around; trading and
          borrowing open again when the next season starts.
        </div>
      )}
      <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-6">{children}</main>
    </>
  );
}
