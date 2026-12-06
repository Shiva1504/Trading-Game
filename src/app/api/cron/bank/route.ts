import { NextResponse, type NextRequest } from "next/server";
import { isAuthorizedCron } from "@/lib/cron";
import { createAdminClient } from "@/lib/supabase/admin";

/**
 * Daily interest + EMI run (and overdue liquidations). Safe to call more than once a day.
 * Not needed when pg_cron is scheduling run_daily_bank inside the database.
 */
export async function GET(request: NextRequest) {
  if (!isAuthorizedCron(request)) {
    return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  }
  const db = createAdminClient();
  const daily = await db.rpc("run_daily_bank");
  if (daily.error) return NextResponse.json({ error: daily.error.message }, { status: 500 });
  const liq = await db.rpc("run_liquidations");
  if (liq.error) return NextResponse.json({ error: liq.error.message }, { status: 500 });
  return NextResponse.json({ daily: daily.data, liquidations: liq.data });
}
