"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { errorMessage, formatInr, formatQty } from "@/lib/format";
import type { Order } from "@/lib/types";

export type OrderState = { error?: string; ok?: string } | undefined;

const DECIMAL = /^\d+(\.\d+)?$/;

export async function placeOrder(_prev: OrderState, formData: FormData): Promise<OrderState> {
  const instrumentId = Number(formData.get("instrument_id"));
  const side = String(formData.get("side"));
  const amount = String(formData.get("amount") ?? "").trim();

  if (!Number.isInteger(instrumentId)) return { error: "Unknown instrument." };
  if (side !== "buy" && side !== "sell") return { error: "Choose buy or sell." };
  if (!DECIMAL.test(amount) || Number(amount) <= 0) return { error: "Enter a positive number." };

  const supabase = await createClient();
  // Buys are entered in INR, sells in units. Amounts go to the database as strings
  // so no float rounding happens on the way; the fill price is read server-side.
  const { data, error } = await supabase
    .rpc("place_order", {
      p_instrument_id: instrumentId,
      p_side: side,
      p_quantity: side === "sell" ? amount : null,
      p_value_inr: side === "buy" ? amount : null,
    })
    .single<Order>();

  if (error || !data) return { error: errorMessage(error) };

  revalidatePath("/", "layout");
  const verb = side === "buy" ? "Bought" : "Sold";
  return {
    ok: `${verb} ${formatQty(data.quantity)} for ${formatInr(data.gross)} (fee ${formatInr(data.fee)}) — game money.`,
  };
}
