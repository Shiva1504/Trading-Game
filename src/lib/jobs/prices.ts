import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";

type CoinGeckoSimple = Record<string, { inr?: number; last_updated_at?: number }>;

/**
 * One server-side fetch shared by all players: gets INR prices for every
 * instrument from CoinGecko and stores them with the time they were fetched.
 */
export async function fetchAndStorePrices() {
  const db = createAdminClient();
  const { data: instruments, error } = await db
    .from("instruments")
    .select("provider_id")
    .eq("kind", "crypto");
  if (error) throw new Error(error.message);
  if (!instruments?.length) return { stored: 0 };

  const ids = instruments.map((i) => i.provider_id).join(",");
  const base = process.env.COINGECKO_API_BASE ?? "https://api.coingecko.com/api/v3";
  const headers: Record<string, string> = { accept: "application/json" };
  if (process.env.COINGECKO_API_KEY) headers["x-cg-demo-api-key"] = process.env.COINGECKO_API_KEY;

  const res = await fetch(
    `${base}/simple/price?ids=${encodeURIComponent(ids)}&vs_currencies=inr&include_last_updated_at=true`,
    { headers, cache: "no-store", signal: AbortSignal.timeout(10_000) },
  );
  if (!res.ok) throw new Error(`Price provider returned ${res.status}`);
  const body = (await res.json()) as CoinGeckoSimple;

  const rows = Object.entries(body)
    .filter(([, v]) => typeof v.inr === "number" && v.inr > 0)
    .map(([providerId, v]) => ({
      provider_id: providerId,
      price_inr: String(v.inr),
      source_time: v.last_updated_at ? new Date(v.last_updated_at * 1000).toISOString() : null,
    }));

  const { data: stored, error: rpcError } = await db.rpc("record_prices", {
    p_source: "coingecko",
    p_rows: rows,
  });
  if (rpcError) throw new Error(rpcError.message);
  return { stored: stored as number };
}
