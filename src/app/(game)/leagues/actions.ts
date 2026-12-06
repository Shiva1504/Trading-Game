"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { errorMessage } from "@/lib/format";

export type LeagueState = { error?: string } | undefined;

export async function createLeague(_prev: LeagueState, formData: FormData): Promise<LeagueState> {
  const name = String(formData.get("name") ?? "").trim();
  if (name.length < 3 || name.length > 40) return { error: "League name must be 3 to 40 characters." };
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("create_league", { p_name: name }).single<{ id: number }>();
  if (error || !data) return { error: errorMessage(error) };
  revalidatePath("/leagues");
  redirect(`/leagues/${data.id}`);
}

export async function joinLeague(_prev: LeagueState, formData: FormData): Promise<LeagueState> {
  const code = String(formData.get("code") ?? "").trim();
  if (!code) return { error: "Enter an invite code." };
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("join_league", { p_code: code });
  if (error) return { error: errorMessage(error) };
  const res = data as { league_id?: number; error?: string };
  if (res.error || !res.league_id) return { error: res.error ?? "Could not join." };
  revalidatePath("/leagues");
  redirect(`/leagues/${res.league_id}`);
}

export async function leaveLeague(leagueId: number): Promise<LeagueState> {
  const supabase = await createClient();
  const { error } = await supabase.rpc("leave_league", { p_league_id: leagueId });
  if (error) return { error: errorMessage(error) };
  revalidatePath("/leagues");
  redirect("/leagues");
}

export async function removeMember(leagueId: number, memberId: number): Promise<LeagueState> {
  const supabase = await createClient();
  const { error } = await supabase.rpc("remove_league_member", { p_member_id: memberId });
  if (error) return { error: errorMessage(error) };
  revalidatePath(`/leagues/${leagueId}`);
  return undefined;
}
