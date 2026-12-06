import "server-only";
import { redirect } from "next/navigation";
import { cache } from "react";
import { createClient } from "@/lib/supabase/server";
import type { Account, Profile } from "@/lib/types";

/** Signed-in player with this season's account (opened on first visit). */
export const getPlayer = cache(async () => {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect("/login");

  const { data: account, error } = await supabase.rpc("ensure_account").single<Account>();
  if (error || !account) throw new Error(error?.message ?? "Could not open your account");

  const { data: profile } = await supabase
    .from("profiles")
    .select("id, display_name, trust_level, is_admin")
    .single<Profile>();

  return { supabase, user, account, profile: profile! };
});

export const getSettings = cache(async () => {
  const supabase = await createClient();
  const { data } = await supabase.from("game_settings").select("key, value");
  return Object.fromEntries((data ?? []).map((r) => [r.key, Number(r.value)])) as Record<
    string,
    number
  >;
});
