"use server";

import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { errorMessage } from "@/lib/format";

export type DeleteState = { error?: string } | undefined;

export async function deleteAccount(_prev: DeleteState, formData: FormData): Promise<DeleteState> {
  if (formData.get("confirm") !== "DELETE") return { error: 'Type DELETE to confirm.' };
  const supabase = await createClient();
  const { error } = await supabase.rpc("delete_my_account");
  if (error) return { error: errorMessage(error) };
  await supabase.auth.signOut();
  redirect("/?deleted=1");
}
