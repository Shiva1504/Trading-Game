import { NextResponse, type NextRequest } from "next/server";
import { isAuthorizedCron } from "@/lib/cron";
import { createAdminClient } from "@/lib/supabase/admin";

/**
 * Nightly: season rollover (opens the next season), ledger audit and price pruning.
 * Each step is safe to re-run. Not needed when pg_cron schedules them in the database.
 */
export async function GET(request: NextRequest) {
  if (!isAuthorizedCron(request)) {
    return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  }
  const db = createAdminClient();
  const out: Record<string, unknown> = {};
  for (const fn of ["run_season_rollover", "run_ledger_audit", "run_price_prune"] as const) {
    const { data, error } = await db.rpc(fn);
    if (error) return NextResponse.json({ ...out, failed: fn, error: error.message }, { status: 500 });
    out[fn] = data;
  }
  return NextResponse.json(out);
}
