"use server";

import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";

export type FormState = { error?: string } | undefined;

async function origin() {
  const h = await headers();
  const host = h.get("x-forwarded-host") ?? h.get("host");
  const proto = h.get("x-forwarded-proto") ?? "http";
  return process.env.NEXT_PUBLIC_SITE_URL ?? `${proto}://${host}`;
}

export async function signUp(_prev: FormState, formData: FormData): Promise<FormState> {
  const email = String(formData.get("email") ?? "").trim();
  const password = String(formData.get("password") ?? "");
  const displayName = String(formData.get("display_name") ?? "").trim();
  const adult = formData.get("adult") === "on";
  const notice = formData.get("notice") === "on";

  if (!adult) return { error: "You must be 18 or older to play." };
  if (!notice) return { error: "Please confirm you understand this is game money, not real." };
  if (displayName.length < 2 || displayName.length > 30)
    return { error: "Display name must be 2 to 30 characters." };
  if (password.length < 8) return { error: "Password must be at least 8 characters." };

  const supabase = await createClient();
  const { error } = await supabase.auth.signUp({
    email,
    password,
    options: {
      emailRedirectTo: `${await origin()}/auth/confirm`,
      data: { display_name: displayName, adult_confirmed: true },
    },
  });
  if (error) return { error: error.message };
  redirect(`/check-email?email=${encodeURIComponent(email)}`);
}

export async function signIn(_prev: FormState, formData: FormData): Promise<FormState> {
  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithPassword({
    email: String(formData.get("email") ?? "").trim(),
    password: String(formData.get("password") ?? ""),
  });
  if (error) {
    if (/not confirmed/i.test(error.message))
      return { error: "Verify your email first: open the link we sent you." };
    return { error: error.message };
  }
  redirect(safeNext(formData.get("next")));
}

/**
 * Only a path on this site. Parsing against a dummy origin (instead of checking prefixes)
 * also catches tricks like "/\t/evil.com", which browsers read as "//evil.com".
 */
function safeNext(v: FormDataEntryValue | null) {
  const s = typeof v === "string" ? v : "";
  if (!s.startsWith("/")) return "/trade";
  try {
    const u = new URL(s, "http://x");
    if (u.origin === "http://x" && !u.pathname.startsWith("//")) return u.pathname + u.search;
  } catch {}
  return "/trade";
}

export async function signOut() {
  const supabase = await createClient();
  await supabase.auth.signOut();
  redirect("/");
}
