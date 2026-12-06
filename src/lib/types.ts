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
  order_type?: "market" | "limit" | "stop";
  created_at: string;
};

export type Loan = {
  id: number;
  tier: string;
  repayment: "lump" | "emi";
  principal: Num;
  term_days: number;
  daily_rate: Num;
  emi_amount: Num | null;
  balance: Num;
  interest_charged: Num;
  status: "active" | "repaid" | "defaulted";
  opened_on: string;
  due_on: string;
  overdue_since: string | null;
  warned_at: string | null;
  missed_count: number;
  created_at: string;
};

export type ScheduleRow = {
  id: number;
  seq: number;
  due_on: string;
  amount: Num;
  paid_amount: Num;
  status: "scheduled" | "paid" | "missed" | "cancelled";
};

export type LoanTier = {
  tier: string;
  min_days: number;
  max_days: number;
  daily_rate: Num;
  allow_lump: boolean;
  allow_emi: boolean;
  late_policy: "penalty" | "liquidate";
};

export type Quote = {
  tier: string;
  principal: number;
  term_days: number;
  repayment: "lump" | "emi";
  daily_rate: number;
  emi: number | null;
  total_repayable: number;
  total_interest: number;
  effective_annual_rate: number;
  late_policy: "penalty" | "liquidate";
  penalty_rate: number;
  due_on: string;
  schedule_preview: { seq: number; due_on: string; amount: number }[];
  max_borrowable: number;
  errors: string[];
};

export type BorrowLimit = {
  max_amount: number;
  reason: string | null;
  trust_level: number;
  trust_cap: number;
  debt: number;
  net_worth: number;
};

export type PendingOrder = {
  id: number;
  instrument_id: number;
  side: "buy" | "sell";
  order_type: "limit" | "stop";
  trigger_price: Num;
  quantity: Num | null;
  value_inr: Num | null;
  status: "open" | "filled" | "cancelled" | "expired";
  expires_at: string;
  order_id: number | null;
  note: string | null;
  created_at: string;
  closed_at: string | null;
};

/** An open leveraged long position, as my_state returns it. */
export type OpenPosition = {
  id: number;
  instrument_id: number;
  symbol: string;
  leverage: number;
  margin: number;
  quantity: number;
  entry_price: number;
  liq_price: number;
  opened_at: string;
};

export type PositionRow = {
  id: number;
  instrument_id: number;
  leverage: number;
  margin: Num;
  quantity: Num;
  entry_price: Num;
  liq_price: Num;
  open_fee: Num;
  status: "open" | "closed" | "liquidated";
  exit_price: Num | null;
  close_fee: Num | null;
  pnl: Num | null;
  returned: Num | null;
  close_reason: "player" | "liquidation" | "season_end" | "bank" | null;
  opened_at: string;
  closed_at: string | null;
};
