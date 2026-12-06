const inr = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
});

const inrPrice = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 2,
  maximumFractionDigits: 6,
});

const qty = new Intl.NumberFormat("en-IN", { maximumFractionDigits: 8 });

export const toNum = (v: number | string | null | undefined) => (v == null ? 0 : Number(v));

/** Game-money amounts: always two decimals, Indian digit grouping. */
export const formatInr = (v: number | string | null | undefined) => inr.format(toNum(v));

/** Real market prices: more decimals for cheap coins. */
export const formatPrice = (v: number | string | null | undefined) => {
  const n = toNum(v);
  return n >= 1 ? inr.format(n) : inrPrice.format(n);
};

export const formatQty = (v: number | string | null | undefined) => qty.format(toNum(v));

export const formatDateTime = (v: string | Date) =>
  new Date(v).toLocaleString("en-IN", {
    timeZone: "Asia/Kolkata",
    day: "2-digit",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  });

export function ageLabel(fromIso: string, now = Date.now()) {
  const s = Math.max(0, Math.round((now - new Date(fromIso).getTime()) / 1000));
  if (s < 60) return `${s}s ago`;
  if (s < 3600) return `${Math.floor(s / 60)}m ago`;
  if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
  return `${Math.floor(s / 86400)}d ago`;
}

/** Supabase RPC errors carry the database message; show it, never internals. */
export function errorMessage(err: unknown): string {
  if (err && typeof err === "object" && "message" in err) {
    return String((err as { message: unknown }).message);
  }
  return "Something went wrong";
}
