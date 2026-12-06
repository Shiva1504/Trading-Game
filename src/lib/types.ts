// Row shapes returned by Supabase. Numeric columns may arrive as numbers or strings.
type Num = number | string;

export type Account = {
  id: string;
  user_id: string;
  season_id: number;
  cash: Num;
  debt: Num;
  status: "active" | "bankrupt" | "closed";
  cooldown_until: string | null;
  created_at: string;
};

export type Profile = {
  id: string;
  display_name: string;
  trust_level: number;
  is_admin: boolean;
};

export type Instrument = {
  id: number;
  symbol: string;
  name: string;
  kind: "crypto" | "stock";
  trading_enabled: boolean;
};

export type LatestPrice = {
  instrument_id: number;
  price_inr: Num;
  source: string;
  source_time: string | null;
  fetched_at: string;
};

export type Holding = {
  account_id: string;
  instrument_id: number;
  quantity: Num;
  cost_basis: Num;
};

export type Order = {
  id: number;
  instrument_id: number;
  side: "buy" | "sell";
  quantity: Num;
  price: Num;
  price_time: string;
  gross: Num;
  fee: Num;
  reason: "player" | "liquidation";
  created_at: string;
};
