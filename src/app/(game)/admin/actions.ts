"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";

// Each database function checks is_admin itself; these are thin wrappers.

export async function setTrading(formData: FormData) {
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_trading", {
    p_instrument_id: Number(formData.get("instrument_id")),
    p_enabled: formData.get("enabled") === "true",
  });
  if (error) throw new Error(error.message);
  revalidatePath("/", "layout");
}

export async function runAudit() {
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_audit");
  if (error) throw new Error(error.message);
  revalidatePath("/admin");
}
