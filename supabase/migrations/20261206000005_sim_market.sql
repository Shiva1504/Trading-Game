-- Phase 6: simulated market. Prices no longer come from the internet: the database runs
-- its own random walk for every instrument, one tick per second, and keeps 1-minute
-- candles for charts. Nothing here reflects a real market.
--
-- The market advances lazily: whoever reads or trades first moves it up to "now"
-- (_advance_market). Long idle gaps are filled as minute candles, so the first visit
-- after a quiet weekend writes a few thousand rows, not millions.

insert into public.game_settings (key, value, note) values
  ('market_sim', 1, '1 = prices come from the built-in simulated market, 0 = frozen (tests)')
on conflict (key) do nothing;
update public.game_settings
set value = 30, note = 'Orders are refused when the latest simulated tick is older than this'
where key = 'max_price_age_seconds';

-- ---------------------------------------------------------------------------
-- Market state and candles
-- ---------------------------------------------------------------------------
create table public.market_state (
  instrument_id int primary key references public.instruments (id) on delete cascade,
  price         numeric(24,8) not null check (price > 0),
  t             timestamptz not null,            -- time of the latest tick (whole second)
  anchor        numeric(24,8) not null,          -- long-run level the price drifts back to
  vol_daily     double precision not null,       -- typical size of a day's move (0.05 = 5%)
  decimals      int not null,
  drift         double precision not null default 0,  -- per-second trend of the current regime
  drift_until   timestamptz not null default now()
);

create table public.candles (
  instrument_id int not null references public.instruments (id) on delete cascade,
  bucket        timestamptz not null,            -- start of the minute
  open          numeric(24,8) not null,
  high          numeric(24,8) not null,
  low           numeric(24,8) not null,
  close         numeric(24,8) not null,
  primary key (instrument_id, bucket)
);

create index prices_fetched_at_idx on public.prices (fetched_at);
-- One simulated tick per instrument per second.
create unique index prices_sim_tick_uniq on public.prices (instrument_id, fetched_at) where source = 'sim';

alter table public.market_state enable row level security;
alter table public.candles      enable row level security;
create policy "candles readable" on public.candles for select using (true);
revoke all on public.market_state, public.candles from anon, authenticated;
grant select on public.candles to anon, authenticated;

-- The real-price feed is gone; the simulator owns the prices table now.
drop function if exists public.record_prices(text, jsonb);
drop function if exists public.price_history(int, int, int);

-- ---------------------------------------------------------------------------
-- Seed: start each instrument near its last stored price (or a default), with
-- 30 days of minute candles ending there, so charts are full from day one.
-- ---------------------------------------------------------------------------
with defaults (symbol, price, vol) as (
  values ('BTC', 4200000::numeric, 0.05), ('ETH', 130000, 0.06), ('SOL', 5600, 0.08),
         ('XRP', 70, 0.08), ('BNB', 58000, 0.055), ('DOGE', 12, 0.10),
         ('ADA', 35, 0.085), ('LTC', 7000, 0.07)
), start as (
  select i.id, coalesce(lp.price_inr, d.price, 1000) as price, coalesce(d.vol, 0.07) as vol
  from public.instruments i
  left join defaults d on d.symbol = i.symbol
  left join lateral (
    select p.price_inr from public.prices p where p.instrument_id = i.id
    order by p.fetched_at desc limit 1
  ) lp on true
)
insert into public.market_state (instrument_id, price, t, anchor, vol_daily, decimals)
select id, price, date_trunc('minute', now()), price, vol,
       case when price >= 100 then 2 when price >= 1 then 4 else 6 end
from start;

update public.market_state set price = round(price, decimals), anchor = round(anchor, decimals);

with steps as (
  select s.instrument_id, s.price as anchor, s.decimals, s.vol_daily, k,
         -- fat tails: one minute in a hundred moves three times as much
         random_normal() * (s.vol_daily / sqrt(1440.0)) * case when random() < 0.01 then 3 else 1 end as r
  from public.market_state s
  cross join generate_series(1, 30 * 1440) k
), path as (
  select *, sum(r) over (partition by instrument_id order by k) as cum,
            sum(r) over (partition by instrument_id) as total
  from steps
), bars as (
  select instrument_id, decimals, k,
         anchor * exp(cum - r - total) as o,
         anchor * exp(cum - total) as c,
         abs(random_normal()) * (vol_daily / sqrt(1440.0)) * 0.6 as wick_up,
         abs(random_normal()) * (vol_daily / sqrt(1440.0)) * 0.6 as wick_dn
  from path
)
insert into public.candles (instrument_id, bucket, open, high, low, close)
select instrument_id,
       date_trunc('minute', now()) - make_interval(mins => 30 * 1440 - k + 1),
       round(o::numeric, decimals),
       round((greatest(o, c) * exp(wick_up))::numeric, decimals),
       round((least(o, c) * exp(-wick_dn))::numeric, decimals),
       round(c::numeric, decimals)
from bars;

insert into public.prices (instrument_id, price_inr, source, source_time, fetched_at)
select instrument_id, price, 'sim', t, t from public.market_state;

-- ---------------------------------------------------------------------------
-- The simulator
-- ---------------------------------------------------------------------------

-- Moves every instrument forward to now. Returns the number of ticks written.
-- Non-blocking: if another transaction is already advancing, this one skips.
create function public._advance_market() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_now    timestamptz := date_trunc('second', now());
  s        public.market_state;
  v_sig    double precision;   -- per-second volatility
  v_kappa  double precision := ln(2) / (7 * 86400.0);  -- pull back to anchor, half-life 7 days
  v_n      int;
  v_m      int;
  v_pull   double precision;
  v_price  double precision;
  v_t      timestamptz;
  v_total  int := 0;
begin
  if coalesce(public.setting('market_sim'), 0) <> 1 then
    return 0;
  end if;
  if not pg_try_advisory_xact_lock(724300101) then
    return 0;
  end if;

  for s in select * from public.market_state order by instrument_id for update loop
    v_n := floor(extract(epoch from v_now - s.t));
    continue when v_n < 1;
    v_sig := s.vol_daily / sqrt(86400.0);
    v_price := s.price;
    v_t := s.t;

    -- 1. Long gap: whole minutes up to ~2 minutes before now, at most 35 days back.
    if v_n > 300 then
      v_m := floor((v_n - 120) / 60.0);
      if v_m > 35 * 1440 then
        v_t := v_t + make_interval(mins => v_m - 35 * 1440);
        v_m := 35 * 1440;
      end if;
      v_pull := ln(s.anchor / v_price) * (1 - exp(-v_kappa * 60 * v_m)) / v_m;
      with steps as (
        select k, v_pull + random_normal() * v_sig * sqrt(60.0)
                    * case when random() < 0.01 then 3 else 1 end as r
        from generate_series(1, v_m) k
      ), path as (
        select k, r, sum(r) over (order by k) as cum from steps
      )
      insert into public.candles (instrument_id, bucket, open, high, low, close)
      select s.instrument_id,
             date_trunc('minute', v_t) + make_interval(mins => k),
             round((v_price * exp(cum - r))::numeric, s.decimals),
             round((greatest(v_price * exp(cum - r), v_price * exp(cum))
                    * exp(abs(random_normal()) * v_sig * sqrt(60.0) * 0.6))::numeric, s.decimals),
             round((least(v_price * exp(cum - r), v_price * exp(cum))
                    * exp(-abs(random_normal()) * v_sig * sqrt(60.0) * 0.6))::numeric, s.decimals),
             round((v_price * exp(cum))::numeric, s.decimals)
      from path
      on conflict (instrument_id, bucket) do update
        set high = greatest(public.candles.high, excluded.high),
            low = least(public.candles.low, excluded.low),
            close = excluded.close;
      select c.close into v_price from public.candles c
      where c.instrument_id = s.instrument_id and c.bucket = date_trunc('minute', v_t) + make_interval(mins => v_m);
      v_t := date_trunc('minute', v_t) + make_interval(mins => v_m + 1);
      v_n := floor(extract(epoch from v_now - v_t));
    end if;

    -- 2. A new trend regime every few minutes keeps the chart from looking like noise.
    if s.drift_until <= v_now then
      s.drift := random_normal() * v_sig * 0.06;
      s.drift_until := v_now + make_interval(secs => 180 + floor(random() * 1500));
    end if;

    -- 3. One tick per second, with the odd sudden jump.
    if v_n >= 1 then
      v_pull := v_kappa * ln(s.anchor / v_price);
      with steps as (
        select k, s.drift + v_pull + random_normal() * v_sig
                  + case when random() < 1 / 1800.0 then random_normal() * v_sig * 25 else 0 end as r
        from generate_series(1, v_n) k
      ), path as (
        select k, sum(r) over (order by k) as cum from steps
      ), ticks as (
        insert into public.prices (instrument_id, price_inr, source, source_time, fetched_at)
        select s.instrument_id, round((v_price * exp(cum))::numeric, s.decimals), 'sim',
               v_t + make_interval(secs => k), v_t + make_interval(secs => k)
        from path
        returning price_inr, fetched_at
      )
      insert into public.candles (instrument_id, bucket, open, high, low, close)
      select s.instrument_id, date_trunc('minute', fetched_at),
             (array_agg(price_inr order by fetched_at))[1], max(price_inr), min(price_inr),
             (array_agg(price_inr order by fetched_at desc))[1]
      from ticks
      group by date_trunc('minute', fetched_at)
      on conflict (instrument_id, bucket) do update
        set high = greatest(public.candles.high, excluded.high),
            low = least(public.candles.low, excluded.low),
            close = excluded.close;
      v_total := v_total + v_n;
    end if;

    update public.market_state m
    set price = coalesce((select p.price_inr from public.prices p
                          where p.instrument_id = s.instrument_id and p.fetched_at = v_now
                          order by p.id desc limit 1), round(v_price::numeric, s.decimals)),
        t = v_now, drift = s.drift, drift_until = s.drift_until
    where m.instrument_id = s.instrument_id;
  end loop;

  -- Raw ticks are only kept for the live chart; candles keep the history.
  if random() < 0.02 then
    delete from public.prices where fetched_at < now() - interval '30 minutes';
  end if;
  return v_total;
end $$;

-- ---------------------------------------------------------------------------
-- Everything that reads a price moves the market first. The old functions are kept
-- under new names and wrapped, so their logic stays exactly as tested.
-- ---------------------------------------------------------------------------
alter function public._execute_trade(uuid, int, text, numeric, text) rename to _execute_trade_at_latest;
create function public._execute_trade(
  p_account_id uuid, p_instrument_id int, p_side text, p_quantity numeric,
  p_reason text default 'player'
) returns public.orders
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  return public._execute_trade_at_latest(p_account_id, p_instrument_id, p_side, p_quantity, p_reason);
end $$;

alter function public.place_order(int, text, numeric, numeric) rename to _place_order_at_latest;
create function public.place_order(
  p_instrument_id int, p_side text, p_quantity numeric default null, p_value_inr numeric default null
) returns public.orders
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  return public._place_order_at_latest(p_instrument_id, p_side, p_quantity, p_value_inr);
end $$;

alter function public.run_daily_bank(date) rename to _run_daily_bank_at_latest;
create function public.run_daily_bank(p_today date default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  return public._run_daily_bank_at_latest(p_today);
end $$;

alter function public.run_liquidations() rename to _run_liquidations_at_latest;
create function public.run_liquidations() returns int
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  return public._run_liquidations_at_latest();
end $$;

alter function public.run_season_rollover() rename to _run_season_rollover_at_latest;
create function public.run_season_rollover() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  return public._run_season_rollover_at_latest();
end $$;

create or replace function public.run_price_prune() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_n int;
  v_c int;
begin
  delete from public.prices where fetched_at < now() - interval '30 minutes';
  get diagnostics v_n = row_count;
  delete from public.candles where bucket < now() - interval '35 days';
  get diagnostics v_c = row_count;
  return v_n + v_c;
end $$;

-- ---------------------------------------------------------------------------
-- Reads for the app
-- ---------------------------------------------------------------------------

-- Live feed: moves the market, then returns ticks newer than p_since (last 2 minutes
-- at most). With no p_since, returns just the latest tick per instrument.
create function public.market_feed(p_since timestamptz default null)
returns table (instrument_id int, t timestamptz, price numeric)
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  if p_since is null then
    return query
      select s.instrument_id, s.t, s.price from public.market_state s order by s.instrument_id;
  else
    return query
      select p.instrument_id, p.fetched_at, p.price_inr from public.prices p
      where p.source = 'sim' and p.fetched_at > greatest(p_since, now() - interval '2 minutes')
      order by p.fetched_at, p.instrument_id;
  end if;
end $$;

-- Market list: latest price, 24h open/high/low and a 24h sparkline (30-minute closes).
create function public.market_overview()
returns table (
  instrument_id int, symbol text, name text, trading_enabled boolean,
  price numeric, t timestamptz, open_24h numeric, high_24h numeric, low_24h numeric,
  spark numeric[]
)
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  return query
    select i.id, i.symbol, i.name, i.trading_enabled, s.price, s.t,
           d.open_24h, greatest(d.high_24h, s.price), least(d.low_24h, s.price), d.spark
    from public.instruments i
    join public.market_state s on s.instrument_id = i.id
    cross join lateral (
      select (array_agg(c.open order by c.bucket))[1] as open_24h,
             max(c.high) as high_24h, min(c.low) as low_24h,
             (select array_agg(b.close order by b.bin) from (
                select date_bin(interval '30 minutes', c2.bucket, timestamptz '2000-01-01') as bin,
                       (array_agg(c2.close order by c2.bucket desc))[1] as close
                from public.candles c2
                where c2.instrument_id = i.id and c2.bucket >= now() - interval '24 hours'
                group by 1) b) as spark
      from public.candles c
      where c.instrument_id = i.id and c.bucket >= now() - interval '24 hours'
    ) d
    order by i.id;
end $$;

-- Chart candles. p_tf is the candle size in seconds; 1 means raw ticks (live chart).
-- Buckets line up with IST (05:30 offset), so daily candles start at IST midnight.
create function public.market_candles(p_instrument_id int, p_tf int default 60, p_limit int default 300)
returns table (bucket timestamptz, open numeric, high numeric, low numeric, close numeric)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_limit int := least(greatest(coalesce(p_limit, 300), 10), 1000);
begin
  if p_tf = 1 then
    return query
      select p.fetched_at, p.price_inr, p.price_inr, p.price_inr, p.price_inr
      from public.prices p
      where p.instrument_id = p_instrument_id and p.source = 'sim'
        and p.fetched_at >= now() - make_interval(secs => v_limit)
      order by p.fetched_at;
  elsif p_tf in (60, 300, 900, 3600, 14400, 86400) then
    return query
      select date_bin(make_interval(secs => p_tf), c.bucket, timestamptz '2000-01-01 00:00:00+05:30') as b,
             (array_agg(c.open order by c.bucket))[1], max(c.high), min(c.low),
             (array_agg(c.close order by c.bucket desc))[1]
      from public.candles c
      where c.instrument_id = p_instrument_id
        and c.bucket >= date_bin(make_interval(secs => p_tf), now(), timestamptz '2000-01-01 00:00:00+05:30')
                        - make_interval(secs => p_tf * (v_limit - 1))
      group by 1
      order by 1;
  else
    raise exception 'Unsupported candle size';
  end if;
end $$;

-- Everything a game page needs about the caller, in one round trip: opens this
-- season's account if needed, moves the market, returns profile, balances and holdings.
create function public.my_state() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_acc public.accounts := public.ensure_account();
begin
  perform public._advance_market();
  return jsonb_build_object(
    'account', to_jsonb(v_acc),
    'profile', (select jsonb_build_object('id', p.id, 'display_name', p.display_name,
                                          'trust_level', p.trust_level, 'is_admin', p.is_admin)
                from public.profiles p where p.id = auth.uid()),
    'summary', (select to_jsonb(x) from public.my_summary() x),
    'holdings', coalesce((
      select jsonb_agg(jsonb_build_object(
               'instrument_id', h.instrument_id, 'symbol', i.symbol, 'name', i.name,
               'quantity', h.quantity, 'cost_basis', h.cost_basis) order by i.id)
      from public.holdings h join public.instruments i on i.id = h.instrument_id
      where h.account_id = v_acc.id), '[]'::jsonb)
  );
end $$;

-- ---------------------------------------------------------------------------
-- Function privileges: deny by default, then grant only player entry points.
-- ---------------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.setting(text) to anon, authenticated;
grant execute on function public.current_season_id() to anon, authenticated;
grant execute on function public.ensure_account() to authenticated;
grant execute on function public.place_order(int, text, numeric, numeric) to authenticated;
grant execute on function public.my_summary() to authenticated;
grant execute on function public.my_state() to authenticated;
grant execute on function public.market_feed(timestamptz) to authenticated;
grant execute on function public.market_overview() to authenticated;
grant execute on function public.market_candles(int, int, int) to authenticated;
grant execute on function public.loan_quote(numeric, int, text) to authenticated;
grant execute on function public.take_loan(numeric, int, text) to authenticated;
grant execute on function public.repay_loan(bigint, numeric) to authenticated;
grant execute on function public.my_borrow_limit() to authenticated;
grant execute on function public.leaderboard(int, int) to authenticated;
grant execute on function public.my_rank() to authenticated;
grant execute on function public.admin_set_trading(int, boolean) to authenticated;
grant execute on function public.admin_audit() to authenticated;
grant execute on function public.admin_audit_runs(int) to authenticated;
grant execute on function public.admin_ledger(text, int) to authenticated;
grant execute on function public.delete_my_account() to authenticated;
grant execute on function public.run_daily_bank(date) to service_role;
grant execute on function public.run_liquidations() to service_role;
grant execute on function public.run_season_rollover() to service_role;
grant execute on function public.run_ledger_audit() to service_role;
grant execute on function public.run_price_prune() to service_role;
