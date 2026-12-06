import { Nav } from "@/components/Nav";
import { getPlayer } from "@/lib/game";

export default async function GameLayout({ children }: LayoutProps<"/">) {
  const { account, profile } = await getPlayer();
  return (
    <>
      <Nav cash={account.cash} name={profile.display_name} />
      <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-6">{children}</main>
    </>
  );
}
