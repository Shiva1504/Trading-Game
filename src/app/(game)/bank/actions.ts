"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { errorMessage, formatInr } from "@/lib/format";
import type { Loan, Quote } from "@/lib/types";

const DECIMAL = /^\d+(\.\d{1,2})?$/;

function parseLoanInput(principal: string, term: number, repayment: string) {
  if (!DECIMAL.test(principal) || Number(principal) <= 0) return "Enter an amount in rupees.";
  if (!Number.isInteger(term) || term < 1 || term > 90) return "Term must be 1 to 90 days.";
  if (repayment !== "lump" && repayment !== "emi") return "Choose how to repay.";
  return null;
}

export async function getQuote(
  principal: string,
  term: number,
  repayment: string,
): Promise<{ quote?: Quote; error?: string }> {
  const bad = parseLoanInput(principal, term, repayment);
  if (bad) return { error: bad };
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("loan_quote", {
    p_principal: principal,
    p_term_days: term,
    p_repayment: repayment,
  });
  if (error) return { error: errorMessage(error) };
  return { quote: data as Quote };
}

export type BankState = { error?: string; ok?: string } | undefined;

export async function takeLoan(_prev: BankState, formData: FormData): Promise<BankState> {
  const principal = String(formData.get("principal") ?? "").trim();
  const term = Number(formData.get("term"));
  const repayment = String(formData.get("repayment"));
  if (formData.get("understood") !== "on")
    return { error: "Confirm that you have read the total cost first." };
  const bad = parseLoanInput(principal, term, repayment);
  if (bad) return { error: bad };

  const supabase = await createClient();
  const { data, error } = await supabase
    .rpc("take_loan", { p_principal: principal, p_term_days: term, p_repayment: repayment })
    .single<Loan>();
  if (error || !data) return { error: errorMessage(error) };
  revalidatePath("/", "layout");
  return { ok: `Loan #${data.id} opened: ${formatInr(data.principal)} game money added to your cash.` };
}

export async function repayLoan(_prev: BankState, formData: FormData): Promise<BankState> {
  const loanId = Number(formData.get("loan_id"));
  const mode = String(formData.get("mode"));
  const amount = String(formData.get("amount") ?? "").trim();
  if (!Number.isInteger(loanId)) return { error: "Unknown loan." };
  if (mode === "part" && (!DECIMAL.test(amount) || Number(amount) <= 0))
    return { error: "Enter an amount in rupees." };

  const supabase = await createClient();
  const { data, error } = await supabase
    .rpc("repay_loan", { p_loan_id: loanId, p_amount: mode === "part" ? amount : null })
    .single<Loan>();
  if (error || !data) return { error: errorMessage(error) };
  revalidatePath("/", "layout");
  return {
    ok:
      data.status === "repaid"
        ? `Loan #${data.id} is fully repaid.`
        : `Paid. Remaining balance ${formatInr(data.balance)}.`,
  };
}
