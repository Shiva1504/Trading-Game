-- Phase 1: accounts, seasons, instruments, prices, ledger, trading.
-- Every rupee here is game money. Money columns are numeric; never floats.

-- ---------------------------------------------------------------------------
-- Settings (tunable game numbers)
-- ---------------------------------------------------------------------------
create table public.game_settings (
  key   text primary key,
  value numeric not null,
  note  text
);

insert into public.game_settings (key, value, note) values
  ('starting_cash',         1000,  'Game cash credited once per account per season (INR)'),
  ('trade_fee_rate',        0.001, 'Simulated fee per trade (0.1%)'),
  ('min_fee',               0.01,  'Smallest fee charged on a trade (INR)'),
  ('min_order_value',       1,     'Smallest order value (INR)'),
  ('max_price_age_seconds', 300,   'Orders are refused when the stored price is older than this');

create function public.setting(p_key text) returns numeric
language sql stable security definer set search_path = '' as $$
  select value from public.game_settings where key = p_key
$$;

-- ---------------------------------------------------------------------------
-- Profiles
-- ---------------------------------------------------------------------------
create table public.profiles (
  id                 uuid primary key references auth.users (id) on delete cascade,
  display_name       text not null check (char_length(display_name) between 2 and 30),
  adult_confirmed_at timestamptz not null,
  trust_level        int not null default 1 check (trust_level between 1 and 10),
  is_admin           boolean not null default false,
  created_at         timestamptz not null default now()
);

-- Signup must carry display_name and adult_confirmed = true in user metadata.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_name text := btrim(coalesce(new.raw_user_meta_data ->> 'display_name', ''));
begin
  if coalesce((new.raw_user_meta_data ->> 'adult_confirmed')::boolean, false) is not true then
    raise exception 'You must confirm you are 18 or older to play';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 30 then
    raise exception 'Display name must be 2 to 30 characters';
  end if;
  insert into public.profiles (id, display_name, adult_confirmed_at)
  values (new.id, v_name, now());
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- Seasons (one per IST calendar month)
-- ---------------------------------------------------------------------------
create table public.seasons (
  id         serial primary key,
  name       text not null,
  starts_at  timestamptz not null unique,
  ends_at    timestamptz not null,
  status     text not null default 'active' check (status in ('active', 'closed')),
  created_at timestamptz not null default now(),
  check (ends_at > starts_at)
);

create function public.current_season_id() returns int
language sql stable security definer set search_path = '' as $$
  select id from public.seasons
  where status = 'active' and now() >= starts_at and now() < ends_at
  order by starts_at desc limit 1
$$;

-- Opens the season for the current IST month if none is active.
create function public._ensure_current_season() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_id    int := public.current_season_id();
  v_start timestamptz;
begin
  if v_id is not null then
    return v_id;
  end if;
  v_start := date_trunc('month', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata';
  insert into public.seasons (name, starts_at, ends_at)
  values (
    'Season ' || to_char(now() at time zone 'Asia/Kolkata', 'Mon YYYY'),
    v_start,
    ((v_start at time zone 'Asia/Kolkata') + interval '1 month') at time zone 'Asia/Kolkata'
  )
  on conflict (starts_at) do nothing;
  return public.current_season_id();
end $$;

-- ---------------------------------------------------------------------------
-- Accounts: one per player per season
-- ---------------------------------------------------------------------------
create table public.accounts (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references public.profiles (id) on delete cascade,
  season_id      int not null references public.seasons (id),
  cash           numeric(20,2) not null default 0 check (cash >= 0),
  debt           numeric(20,2) not null default 0 check (debt >= 0),
  status         text not null default 'active' check (status in ('active', 'bankrupt', 'closed')),
  cooldown_until timestamptz,
  created_at     timestamptz not null default now(),
  unique (user_id, season_id)
);

-- ---------------------------------------------------------------------------
-- Ledger: append-only record of every change to cash and debt
-- ---------------------------------------------------------------------------
create table public.ledger_entries (
  id         bigserial primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  kind       text not null check (kind in ('cash', 'debt')),
  type       text not null,
  amount     numeric(20,2) not null check (amount <> 0),
  ref_type   text,
  ref_id     text,
  created_at timestamptz not null default now()
);
create index ledger_entries_account_idx on public.ledger_entries (account_id, created_at desc);
-- The ₹1,000 starting credit can be posted only once per account (= once per season).
create unique index ledger_one_season_credit on public.ledger_entries (account_id)
  where type = 'season_credit';

create function public._ledger_immutable() returns trigger
language plpgsql set search_path = '' as $$
begin
  -- Only account deletion (which sets app.purge) may remove ledger rows.
  if tg_op = 'DELETE' and current_setting('app.purge', true) = 'on' then
    return old;
  end if;
  raise exception 'ledger_entries is append-only';
end $$;

create trigger ledger_no_update before update on public.ledger_entries
  for each row execute function public._ledger_immutable();
create trigger ledger_no_delete before delete on public.ledger_entries
  for each row execute function public._ledger_immutable();
create trigger ledger_no_truncate before truncate on public.ledger_entries
  for each statement execute function public._ledger_immutable();

-- The only way to change cash or debt: writes the ledger row and the balance together.
create function public._post_ledger(
  p_account_id uuid, p_kind text, p_type text, p_amount numeric,
  p_ref_type text default null, p_ref_id text default null
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_amount = 0 then
    return;
  end if;
  insert into public.ledger_entries (account_id, kind, type, amount, ref_type, ref_id)
  values (p_account_id, p_kind, p_type, p_amount, p_ref_type, p_ref_id);
  if p_kind = 'cash' then
    update public.accounts set cash = cash + p_amount where id = p_account_id;
  elsif p_kind = 'debt' then
    update public.accounts set debt = debt + p_amount where id = p_account_id;
  else
    raise exception 'unknown ledger kind %', p_kind;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Instruments and prices
-- ---------------------------------------------------------------------------
create table public.instruments (
  id              serial primary key,
  symbol          text not null unique,
  name            text not null,
  kind            text not null default 'crypto' check (kind in ('crypto', 'stock')),
  provider_id     text not null unique,
  trading_enabled boolean not null default true,
  created_at      timestamptz not null default now()
);

create table public.prices (
  id            bigserial primary key,
  instrument_id int not null references public.instruments (id) on delete cascade,
  price_inr     numeric(24,8) not null check (price_inr > 0),
  source        text not null,
  source_time   timestamptz,
  fetched_at    timestamptz not null default now()
);
create index prices_instrument_time_idx on public.prices (instrument_id, fetched_at desc);

create view public.latest_prices with (security_invoker = true) as
select distinct on (p.instrument_id)
  p.instrument_id, p.price_inr, p.source, p.source_time, p.fetched_at
from public.prices p
order by p.instrument_id, p.fetched_at desc;

-- Called by the price-fetch job with [{ "provider_id": "...", "price_inr": n, "source_time": ts }].
create function public.record_prices(p_source text, p_rows jsonb) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_count int;
begin
  insert into public.prices (instrument_id, price_inr, source, source_time)
  select i.id, (r ->> 'price_inr')::numeric, p_source, (r ->> 'source_time')::timestamptz
  from jsonb_array_elements(p_rows) r
  join public.instruments i on i.provider_id = r ->> 'provider_id'
  where (r ->> 'price_inr')::numeric > 0;
  get diagnostics v_count = row_count;
  return v_count;
end $$;

-- ---------------------------------------------------------------------------
-- Orders and holdings
-- ---------------------------------------------------------------------------
create table public.orders (
  id            bigserial primary key,
  account_id    uuid not null references public.accounts (id) on delete cascade,
  instrument_id int not null references public.instruments (id),
  side          text not null check (side in ('buy', 'sell')),
  quantity      numeric(30,8) not null check (quantity > 0),
  price         numeric(24,8) not null check (price > 0),
  price_time    timestamptz not null,
  gross         numeric(20,2) not null check (gross >= 0),
  fee           numeric(20,2) not null check (fee >= 0),
  reason        text not null default 'player' check (reason in ('player', 'liquidation')),
  created_at    timestamptz not null default now()
);
create index orders_account_idx on public.orders (account_id, created_at desc);

create table public.holdings (
  account_id    uuid not null references public.accounts (id) on delete cascade,
  instrument_id int not null references public.instruments (id),
  quantity      numeric(30,8) not null check (quantity > 0),
  cost_basis    numeric(20,2) not null default 0 check (cost_basis >= 0),
  updated_at    timestamptz not null default now(),
  primary key (account_id, instrument_id)
);

-- Executes one market order for an account at the stored price. Caller must hold
-- the account row lock. Used by place_order and by liquidation.
create function public._execute_trade(
  p_account_id uuid, p_instrument_id int, p_side text, p_quantity numeric,
  p_reason text default 'player'
) returns public.orders
language plpgsql security definer set search_path = '' as $$
declare
  v_inst    public.instruments;
  v_price   numeric;
  v_ptime   timestamptz;
  v_qty     numeric := trunc(p_quantity, 8);
  v_gross   numeric;
  v_fee     numeric;
  v_cash    numeric;
  v_holding public.holdings;
  v_order   public.orders;
begin
  select * into v_inst from public.instruments where id = p_instrument_id;
  if not found then
    raise exception 'Unknown instrument';
  end if;
  if not v_inst.trading_enabled then
    raise exception 'Trading in % is paused', v_inst.symbol;
  end if;

  select price_inr, fetched_at into v_price, v_ptime
  from public.prices where instrument_id = p_instrument_id
  order by fetched_at desc limit 1;
  if v_price is null or v_ptime < now() - make_interval(secs => public.setting('max_price_age_seconds')) then
    raise exception 'Price for % is stale; try again shortly', v_inst.symbol;
  end if;

  if v_qty is null or v_qty <= 0 then
    raise exception 'Quantity must be greater than zero';
  end if;

  v_gross := round(v_qty * v_price, 2);
  v_fee := greatest(round(v_gross * public.setting('trade_fee_rate'), 2), public.setting('min_fee'));

  if p_side = 'buy' then
    if v_gross < public.setting('min_order_value') then
      raise exception 'Minimum order is ₹%', public.setting('min_order_value');
    end if;
    select cash into v_cash from public.accounts where id = p_account_id;
    if v_cash < v_gross + v_fee then
      raise exception 'Not enough game cash (need ₹%, have ₹%)', v_gross + v_fee, v_cash;
    end if;
  elsif p_side = 'sell' then
    select * into v_holding from public.holdings
    where account_id = p_account_id and instrument_id = p_instrument_id for update;
    if not found or v_holding.quantity < v_qty then
      raise exception 'Not enough % to sell', v_inst.symbol;
    end if;
    v_fee := least(v_fee, v_gross);
  else
    raise exception 'Side must be buy or sell';
  end if;

  insert into public.orders (account_id, instrument_id, side, quantity, price, price_time, gross, fee, reason)
  values (p_account_id, p_instrument_id, p_side, v_qty, v_price, v_ptime, v_gross, v_fee, p_reason)
  returning * into v_order;

  if p_side = 'buy' then
    perform public._post_ledger(p_account_id, 'cash', 'buy', -v_gross, 'order', v_order.id::text);
    perform public._post_ledger(p_account_id, 'cash', 'fee', -v_fee, 'order', v_order.id::text);
    insert into public.holdings (account_id, instrument_id, quantity, cost_basis)
    values (p_account_id, p_instrument_id, v_qty, v_gross + v_fee)
    on conflict (account_id, instrument_id) do update
      set quantity = public.holdings.quantity + excluded.quantity,
          cost_basis = public.holdings.cost_basis + excluded.cost_basis,
          updated_at = now();
  else
    perform public._post_ledger(p_account_id, 'cash', 'sell', v_gross, 'order', v_order.id::text);
    perform public._post_ledger(p_account_id, 'cash', 'fee', -v_fee, 'order', v_order.id::text);
    if v_holding.quantity = v_qty then
      delete from public.holdings where account_id = p_account_id and instrument_id = p_instrument_id;
    else
      update public.holdings
      set quantity = quantity - v_qty,
          cost_basis = round(cost_basis * (quantity - v_qty) / quantity, 2),
          updated_at = now()
      where account_id = p_account_id and instrument_id = p_instrument_id;
    end if;
  end if;

  return v_order;
end $$;

-- ---------------------------------------------------------------------------
-- Player-callable functions
-- ---------------------------------------------------------------------------

-- Creates this season's account (with the one-time ₹1,000 credit) if missing.
create function public.ensure_account() returns public.accounts
language plpgsql security definer set search_path = '' as $$
declare
  v_uid    uuid := auth.uid();
  v_season int;
  v_acc    public.accounts;
begin
  if v_uid is null then
    raise exception 'Not signed in';
  end if;
  if not exists (select 1 from auth.users where id = v_uid and email_confirmed_at is not null) then
    raise exception 'Verify your email before playing';
  end if;
  if not exists (select 1 from public.profiles where id = v_uid) then
    raise exception 'Profile missing';
  end if;

  v_season := public._ensure_current_season();

  insert into public.accounts (user_id, season_id)
  values (v_uid, v_season)
  on conflict (user_id, season_id) do nothing
  returning * into v_acc;

  if v_acc.id is not null then
    perform public._post_ledger(v_acc.id, 'cash', 'season_credit', public.setting('starting_cash'),
                                'season', v_season::text);
  end if;

  select * into v_acc from public.accounts where user_id = v_uid and season_id = v_season;
  return v_acc;
end $$;

-- Locks and returns the caller's active account for the current season.
create function public._my_active_account() returns public.accounts
language plpgsql security definer set search_path = '' as $$
declare
  v_acc public.accounts;
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  select * into v_acc from public.accounts
  where user_id = auth.uid() and season_id = public.current_season_id()
  for update;
  if not found then
    raise exception 'No account for the current season';
  end if;
  if v_acc.status <> 'active' then
    raise exception 'Your season has ended (account is %)', v_acc.status;
  end if;
  return v_acc;
end $$;

-- Market order. Buy by quantity or by INR value; sell by quantity.
create function public.place_order(
  p_instrument_id int, p_side text, p_quantity numeric default null, p_value_inr numeric default null
) returns public.orders
language plpgsql security definer set search_path = '' as $$
declare
  v_acc   public.accounts := public._my_active_account();
  v_qty   numeric := p_quantity;
  v_price numeric;
begin
  if v_qty is null and p_value_inr is not null then
    select price_inr into v_price from public.prices
    where instrument_id = p_instrument_id order by fetched_at desc limit 1;
    if v_price is null then
      raise exception 'No price yet';
    end if;
    v_qty := trunc(p_value_inr / v_price, 8);
  end if;
  return public._execute_trade(v_acc.id, p_instrument_id, p_side, v_qty, 'player');
end $$;

-- ---------------------------------------------------------------------------
-- Row-level security: players read only their own rows; nobody writes directly.
-- ---------------------------------------------------------------------------
alter table public.game_settings  enable row level security;
alter table public.profiles       enable row level security;
alter table public.seasons        enable row level security;
alter table public.accounts       enable row level security;
alter table public.ledger_entries enable row level security;
alter table public.instruments    enable row level security;
alter table public.prices         enable row level security;
alter table public.orders         enable row level security;
alter table public.holdings       enable row level security;

create policy "settings readable" on public.game_settings for select using (true);
create policy "seasons readable" on public.seasons for select using (true);
create policy "instruments readable" on public.instruments for select using (true);
create policy "prices readable" on public.prices for select using (true);

create policy "own profile" on public.profiles for select to authenticated
  using (id = (select auth.uid()));
create policy "own accounts" on public.accounts for select to authenticated
  using (user_id = (select auth.uid()));
create policy "own ledger" on public.ledger_entries for select to authenticated
  using (account_id in (select id from public.accounts where user_id = (select auth.uid())));
create policy "own orders" on public.orders for select to authenticated
  using (account_id in (select id from public.accounts where user_id = (select auth.uid())));
create policy "own holdings" on public.holdings for select to authenticated
  using (account_id in (select id from public.accounts where user_id = (select auth.uid())));

-- Table privileges: read-only for clients; service_role keeps full access for jobs.
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
grant select on public.game_settings, public.seasons, public.instruments, public.prices,
  public.latest_prices to anon, authenticated;
grant select on public.profiles, public.accounts, public.ledger_entries, public.orders,
  public.holdings to authenticated;
revoke update, delete, truncate on public.ledger_entries from service_role;

-- Function privileges: deny by default, then grant only player entry points.
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.setting(text) to anon, authenticated;
grant execute on function public.current_season_id() to anon, authenticated;
grant execute on function public.ensure_account() to authenticated;
grant execute on function public.place_order(int, text, numeric, numeric) to authenticated;
grant execute on function public.record_prices(text, jsonb) to service_role;

-- ---------------------------------------------------------------------------
-- Launch instruments (crypto, priced in INR via CoinGecko ids)
-- ---------------------------------------------------------------------------
insert into public.instruments (symbol, name, kind, provider_id) values
  ('BTC',  'Bitcoin',  'crypto', 'bitcoin'),
  ('ETH',  'Ethereum', 'crypto', 'ethereum'),
  ('SOL',  'Solana',   'crypto', 'solana'),
  ('XRP',  'XRP',      'crypto', 'ripple'),
  ('BNB',  'BNB',      'crypto', 'binancecoin'),
  ('DOGE', 'Dogecoin', 'crypto', 'dogecoin'),
  ('ADA',  'Cardano',  'crypto', 'cardano'),
  ('LTC',  'Litecoin', 'crypto', 'litecoin');
