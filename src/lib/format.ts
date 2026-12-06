const inr = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
});

const qty = new Intl.NumberFormat("en-IN", { maximumFractionDigits: 8 });

export const toNum = (v: number | string | null | undefined) => (v == null ? 0 : Number(v));

/** Game-money amounts: always two decimals, Indian digit grouping. */
export const formatInr = (v: number | string | null | undefined) => inr.format(toNum(v));

/** Decimals the simulator uses for a price of this size. */
export const priceDecimals = (n: number) => (n >= 100 ? 2 : n >= 1 ? 4 : 6);

const fixed = new Map<number, Intl.NumberFormat>();
/** Price without the ₹ sign, Indian digit grouping, fixed decimals for its size. */
export function formatPriceNum(v: number | string | null | undefined) {
  const n = toNum(v);
  const d = priceDecimals(Math.abs(n));
  let f = fixed.get(d);
  if (!f) {
    f = new Intl.NumberFormat("en-IN", { minimumFractionDigits: d, maximumFractionDigits: d });
    fixed.set(d, f);
  }
  return f.format(n);
}

/** Simulated market prices: more decimals for cheap coins. */
export const formatPrice = (v: number | string | null | undefined) => `₹${formatPriceNum(v)}`;

/** Signed percentage, e.g. +1.24% / −0.80%. */
export function formatPct(n: number, digits = 2) {
  if (!Number.isFinite(n)) return "—";
  const s = Math.abs(n).toFixed(digits);
  return n > 0 ? `+${s}%` : n < 0 ? `−${s}%` : `${s}%`;
}

/** Compact INR for axis-like labels: ₹41.9L, ₹2.3Cr. */
export function formatCompactInr(n: number) {
  const a = Math.abs(n);
  if (a >= 1e7) return `₹${(n / 1e7).toFixed(2)}Cr`;
  if (a >= 1e5) return `₹${(n / 1e5).toFixed(2)}L`;
  return `₹${formatPriceNum(n)}`;
}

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
