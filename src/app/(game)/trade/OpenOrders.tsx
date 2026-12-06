"use client";

import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { formatDateTime, formatInr, formatPrice, formatQty } from "@/lib/format";
import type { PendingOrder } from "@/lib/types";
import { cancelPendingOrder } from "./actions";

const NAME = (o: Pick<PendingOrder, "order_type" | "side">) =>
  o.order_type === "limit" ? (o.side === "buy" ? "Buy limit" : "Sell limit") : o.side === "buy" ? "Buy stop" : "Stop-loss";

const CLOSED: Record<string, string> = { filled: "Filled", cancelled: "Cancelled", expired: "Expired" };

/**
 * Resting limit and stop orders. While any are open it checks their status every few
 * seconds and reloads the page data when one fills, so cash and holdings stay current.
 */
export function OpenOrders({
  orders,
  symbols,
  title = "Open orders",
}: {
  orders: PendingOrder[];
  symbols: Record<number, string>;
  title?: string;
}) {
  const router = useRouter();
  const [busy, startTransition] = useTransition();
  const [error, setError] = useState<string | null>(null);
  const open = orders.filter((o) => o.status === "open");
  const recent = orders.filter((o) => o.status !== "open").slice(0, 5);
  const openIds = open.map((o) => o.id).join(",");

  useEffect(() => {
    if (!openIds) return;
    const ids = openIds.split(",").map(Number);
    const supabase = createClient();
    const timer = setInterval(async () => {
      if (document.visibilityState === "hidden") return;
      const { data } = await supabase.from("pending_orders").select("id").in("id", ids).eq("status", "open");
      if (data && data.length < ids.length) router.refresh();
    }, 4000);
    return () => clearInterval(timer);
  }, [openIds, router]);

  if (orders.length === 0) return null;

  const cancel = (id: number) =>
    startTransition(async () => {
      setError(null);
      const res = await cancelPendingOrder(id);
      if (res.error) setError(res.error);
    });

  return (
    <section className="card overflow-hidden" aria-label={title}>
      <h2 className="panel-title px-4 pt-4">{title}</h2>
      {open.length === 0 && <p className="px-4 pt-1 text-sm text-muted">No open orders.</p>}
      {error && <p className="px-4 pt-2 text-sm text-loss" role="alert">{error}</p>}
      <ul className="mt-2 divide-y divide-line">
        {open.map((o) => (
          <li key={o.id} className="flex items-center justify-between gap-3 px-4 py-2.5 text-sm">
            <div className="min-w-0">
              <p>
                <span className={o.side === "buy" ? "text-gain" : "text-loss"}>{NAME(o)}</span>{" "}
                {symbols[o.instrument_id]} at <span className="num">{formatPrice(o.trigger_price)}</span>
              </p>
              <p className="num text-xs text-muted">
                {o.value_inr != null ? `${formatInr(o.value_inr)} worth` : `${formatQty(o.quantity)} units`}, expires{" "}
                {formatDateTime(o.expires_at)}
              </p>
            </div>
            <button type="button" className="btn btn-ghost min-h-0 px-3 py-1.5 text-xs" disabled={busy} onClick={() => cancel(o.id)}>
              Cancel
            </button>
          </li>
        ))}
        {recent.map((o) => (
          <li key={o.id} className="flex items-center justify-between gap-3 px-4 py-2.5 text-sm text-muted">
            <div className="min-w-0">
              <p>
                {NAME(o)} {symbols[o.instrument_id]} at <span className="num">{formatPrice(o.trigger_price)}</span>
              </p>
              {o.note && <p className="truncate text-xs text-faint" title={o.note}>{o.note}</p>}
            </div>
            <span className={`shrink-0 text-xs ${o.status === "filled" ? "text-gain" : ""}`}>{CLOSED[o.status]}</span>
          </li>
        ))}
      </ul>
    </section>
  );
}
