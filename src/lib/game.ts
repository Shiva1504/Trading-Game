import "server-only";
import { redirect } from "next/navigation";
import { cache } from "react";
import { createClient } from "@/lib/supabase/server";
import { normalizeRows, type MarketRow } from "@/lib/market/store";
import type { Account, OpenPosition, Profile } from "@/lib/types";

export type Summary = {
  account_id: string;
  season_id: number;
  status: string;
  cash: number | string;
  debt: number | string;
  holdings_value: number | string;
  net_worth: number | string;
};

export type PlayerHolding = {
  instrument_id: number;
  symbol: string;
  name: string;
  quantity: number;
  cost_basis: number;
};

type State = {
  account: Account;
  profile: Profile;
  summary: Summary;
  holdings: { instrument_id: number; symbol: string; name: string; quantity: number | string; cost_basis: number | string }[];
  positions?: (Omit<OpenPosition, "margin" | "quantity" | "entry_price" | "liq_price"> & {
    margin: number | string;
    quantity: number | string;
    entry_price: number | string;
    liq_price: number | string;
  })[];
};

/**
 * Signed-in player with this season's account, balances and holdings, in one database
 * round trip (my_state). The proxy has already refreshed the session; getClaims verifies
 * the token without another call to the auth server.
 */
export const getPlayer = cache(async () => {
  const supabase = await createClient();
  const { data: claims } = await supabase.auth.getClaims();
  const sub = claims?.claims?.sub;
  if (!sub) redirect("/login");

  const { data, error } = await supabase.rpc("my_state");
  if (error) {
    if (/verify your email/i.test(error.message)) redirect("/check-email");
    throw new Error(error.message);
  }
  const state = data as State;
  const holdings: PlayerHolding[] = state.holdings.map((h) => ({
    ...h,
    quantity: Number(h.quantity),
    cost_basis: Number(h.cost_basis),
  }));
  const positions: OpenPosition[] = (state.positions ?? []).map((p) => ({
    ...p,
    margin: Number(p.margin),
    quantity: Number(p.quantity),
    entry_price: Number(p.entry_price),
    liq_price: Number(p.liq_price),
  }));
  return {
    supabase,
    user: { id: sub, email: (claims?.claims?.email as string | undefined) ?? null },
    account: state.account,
    profile: state.profile,
    summary: state.summary,
    holdings,
    positions,
  };
});

/** Cash, debt, holdings value and net worth for the current season. */
export const getSummary = cache(async () => (await getPlayer()).summary);

/** Every instrument with its latest simulated price and 24h stats. */
export const getMarket = cache(async (): Promise<MarketRow[]> => {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("market_overview");
  if (error) throw new Error(error.message);
  return normalizeRows(data ?? []);
});

export const getSettings = cache(async () => {
  const supabase = await createClient();
  const { data } = await supabase.from("game_settings").select("key, value");
  return Object.fromEntries((data ?? []).map((r) => [r.key, Number(r.value)])) as Record<
    string,
    number
  >;
});
