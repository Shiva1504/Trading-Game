import { AppNav, TabBar } from "@/components/AppNav";
import { Disclaimer } from "@/components/Disclaimer";
import { MarketProvider } from "@/lib/market/hooks";
import { getMarket, getPlayer, getSettings } from "@/lib/game";

export default async function GameLayout({ children }: LayoutProps<"/">) {
  // One parallel wave of database calls for the whole shell.
  const [{ profile, summary, holdings, positions }, market, settings] = await Promise.all([
    getPlayer(),
    getMarket(),
    getSettings(),
  ]);
  return (
    <MarketProvider rows={market}>
      <AppNav
        name={profile.display_name}
        isAdmin={profile.is_admin}
        cash={Number(summary.cash)}
        debt={Number(summary.debt)}
        startingCash={settings.starting_cash ?? 1000}
        holdings={holdings.map((h) => ({ instrument_id: h.instrument_id, quantity: h.quantity }))}
        positions={positions}
      />
      {summary.status === "bankrupt" && (
        <div className="border-b border-loss/40 bg-loss-soft px-4 py-2 text-center text-sm">
          Your net worth reached zero, so your season has ended. You can look around; trading and
          borrowing open again when the next season starts.
        </div>
      )}
      <main className="mx-auto w-full max-w-7xl flex-1 px-3 pt-4 pb-6 sm:px-5">{children}</main>
      <Disclaimer className="mx-auto w-full max-w-7xl pb-[calc(var(--tab-h)+env(safe-area-inset-bottom)+5rem)] sm:px-5 md:pb-6" />
      <TabBar />
    </MarketProvider>
  );
}
