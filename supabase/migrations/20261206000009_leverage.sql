-- Phase 2d: leverage (FR-21). Long positions at 2x to 5x, game money only.
--
-- The player puts up a margin M and picks a leverage L; the position holds M x L worth of the
-- coin. Gains and losses are L times what M alone would see. When losses reach the margin
-- (price falls to entry x (1 - 1/L)) the position is closed automatically. A player can never
-- lose more than the margin: if the price jumps past that level, the game absorbs the rest.
--
-- Ledger: opening moves M out of cash ('margin_lock') and charges the fee on the full size.
-- Closing returns whatever the margin is worth ('margin_release') and charges the closing fee.
-- While open, the position counts in net worth at max(0, M + quantity x (price - entry)).

insert into public.game_settings (key, value, note) values
  ('min_leverage',       2,  'Smallest leverage for a position'),
  ('max_leverage',       5,  'Largest leverage for a position'),
  ('min_margin',         10, 'Smallest margin for a leveraged position (INR)'),
  ('max_open_positions', 5,  'Open leveraged positions allowed per player')
on conflict (key) do nothing;

create table public.positions (
  id              bigserial primary key,
  account_id      uuid not null references public.accounts (id) on delete cascade,
  instrument_id   int not null references public.instruments (id),
  leverage        int not null check (leverage between 1 and 10),
  margin          numeric(20,2) not null check (margin > 0),
  quantity        numeric(30,8) not null check (quantity > 0),
  entry_price     numeric(24,8) not null check (entry_price > 0),
  liq_price       numeric(24,8) not null check (liq_price >= 0),
  open_fee        numeric(20,2) not null check (open_fee >= 0),
  status          text not null default 'open' check (status in ('open', 'closed', 'liquidated')),
  checked_through timestamptz not null,   -- prices up to here have been checked for liquidation
  exit_price      numeric(24,8),
  exit_time       timestamptz,
  close_fee       numeric(20,2),
  pnl             numeric(20,2),          -- quantity x (exit - entry), before fees
  returned        numeric(20,2),          -- cash given back after the closing fee, never below 0
  close_reason    text check (close_reason in ('player', 'liquidation', 'season_end', 'bank')),
  opened_at       timestamptz not null default now(),
  closed_at       timestamptz
);
create index positions_account_idx on public.positions (account_id, id desc);
create index positions_open_idx on public.positions (id) where status = 'open';

alter table public.positions enable row level security;
create policy "own positions" on public.positions for select to authenticated
  using (account_id in (select id from public.accounts where user_id = (select auth.uid())));
revoke all on public.positions from anon, authenticated;
grant select on public.positions to authenticated;

-- ---------------------------------------------------------------------------
-- Valuation: net worth now includes open positions
-- ---------------------------------------------------------------------------
create function public._positions_value(p_account_id uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(0, p.margin + round(p.quantity * (lp.price_inr - p.entry_price), 2))), 0)
  from public.positions p
  cross join lateral (
    select x.price_inr from public.prices x
    where x.instrument_id = p.instrument_id
    order by x.fetched_at desc limit 1
  ) lp
  where p.account_id = p_account_id and p.status = 'open'
$$;

create or replace function public._net_worth(p_account_id uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select a.cash + public._holdings_value(a.id) + public._positions_value(a.id) - a.debt
  from public.accounts a where a.id = p_account_id
$$;

create or replace function public.my_summary()
returns table (
  account_id uuid, season_id int, status text,
  cash numeric, debt numeric, holdings_value numeric, net_worth numeric
)
language sql stable security definer set search_path = '' as $$
  select a.id, a.season_id, a.status, a.cash, a.debt,
         public._holdings_value(a.id),
         a.cash + public._holdings_value(a.id) + public._positions_value(a.id) - a.debt
  from public.accounts a
  where a.user_id = auth.uid() and a.season_id = public.current_season_id()
$$;

-- ---------------------------------------------------------------------------
-- Open and close
-- ---------------------------------------------------------------------------
-- Closes one open position at the given price. Caller holds the account lock.
create function public._close_position(p_id bigint, p_price numeric, p_time timestamptz, p_reason text)
returns public.positions
language plpgsql security definer set search_path = '' as $$
declare
  v_p     public.positions;
  v_pnl   numeric;
  v_value numeric;
  v_fee   numeric;
begin
  select * into v_p from public.positions where id = p_id for update;
  if not found or v_p.status <> 'open' then
    raise exception 'That position is no longer open';
  end if;
  v_pnl := round(v_p.quantity * (p_price - v_p.entry_price), 2);
  v_value := greatest(v_p.margin + v_pnl, 0);           -- what the margin is worth now
  v_fee := least(greatest(round(v_p.quantity * p_price * public.setting('trade_fee_rate'), 2),
                          public.setting('min_fee')), v_value);

  perform public._post_ledger(v_p.account_id, 'cash', 'margin_release', v_value, 'position', p_id::text);
  perform public._post_ledger(v_p.account_id, 'cash', 'fee', -v_fee, 'position', p_id::text);

  update public.positions
  set status = case when p_reason = 'liquidation' then 'liquidated' else 'closed' end,
      exit_price = p_price, exit_time = p_time, close_fee = v_fee, pnl = v_pnl,
      returned = v_value - v_fee, close_reason = p_reason, closed_at = now(), checked_through = p_time
  where id = p_id
  returning * into v_p;
  return v_p;
end $$;

create function public.open_position(p_instrument_id int, p_margin numeric, p_leverage int)
returns public.positions
language plpgsql security definer set search_path = '' as $$
declare
  v_acc    public.accounts;
  v_inst   public.instruments;
  v_margin numeric := round(p_margin, 2);
  v_price  numeric;
  v_ptime  timestamptz;
  v_qty    numeric;
  v_fee    numeric;
  v_p      public.positions;
begin
  perform public._advance_market();
  v_acc := public._my_active_account();

  select * into v_inst from public.instruments where id = p_instrument_id;
  if not found then
    raise exception 'Unknown instrument';
  end if;
  if not v_inst.trading_enabled then
    raise exception 'Trading in % is paused', v_inst.symbol;
  end if;
  if p_leverage is null or p_leverage < public.setting('min_leverage') or p_leverage > public.setting('max_leverage') then
    raise exception 'Leverage must be between %x and %x', public.setting('min_leverage'), public.setting('max_leverage');
  end if;
  if v_margin is null or v_margin < public.setting('min_margin') then
    raise exception 'Smallest margin is ₹%', public.setting('min_margin');
  end if;
  if (select count(*) from public.positions where account_id = v_acc.id and status = 'open')
     >= public.setting('max_open_positions') then
    raise exception 'You can have at most % open leveraged positions', public.setting('max_open_positions');
  end if;

  select price_inr, fetched_at into v_price, v_ptime
  from public.prices where instrument_id = p_instrument_id
  order by fetched_at desc limit 1;
  if v_price is null or v_ptime < now() - make_interval(secs => public.setting('max_price_age_seconds')) then
    raise exception 'Price for % is stale; try again shortly', v_inst.symbol;
  end if;

  v_qty := trunc(v_margin * p_leverage / v_price, 8);
  if v_qty <= 0 then
    raise exception 'Position is too small';
  end if;
  v_fee := greatest(round(v_qty * v_price * public.setting('trade_fee_rate'), 2), public.setting('min_fee'));
  if v_acc.cash < v_margin + v_fee then
    raise exception 'Not enough game cash (need ₹%, have ₹%)', v_margin + v_fee, v_acc.cash;
  end if;

  insert into public.positions (account_id, instrument_id, leverage, margin, quantity, entry_price,
                                liq_price, open_fee, checked_through)
  values (v_acc.id, p_instrument_id, p_leverage, v_margin, v_qty, v_price,
          round(v_price * (1 - 1.0 / p_leverage), 8), v_fee, v_ptime)
  returning * into v_p;

  perform public._post_ledger(v_acc.id, 'cash', 'margin_lock', -v_margin, 'position', v_p.id::text);
  perform public._post_ledger(v_acc.id, 'cash', 'fee', -v_fee, 'position', v_p.id::text);
  return v_p;
end $$;

create function public.close_position(p_id bigint) returns public.positions
language plpgsql security definer set search_path = '' as $$
declare
  v_acc   public.accounts;
  v_p     public.positions;
  v_inst  public.instruments;
  v_hit   record;
  v_price numeric;
  v_ptime timestamptz;
begin
  perform public._advance_market();
  v_acc := public._my_active_account();
  select * into v_p from public.positions where id = p_id and account_id = v_acc.id and status = 'open';
  if not found then
    raise exception 'That position is no longer open';
  end if;
  select * into v_inst from public.instruments where id = v_p.instrument_id;
  if not v_inst.trading_enabled then
    raise exception 'Trading in % is paused', v_inst.symbol;
  end if;

  -- If the price already reached the liquidation level since the last check, that is
  -- where the position ended, not at today's price.
  select * into v_hit from public._trigger_hit(v_p.instrument_id, v_p.checked_through, v_p.liq_price, true);
  if v_hit.hit_t is not null then
    return public._close_position(p_id, v_hit.hit_price, v_hit.hit_t, 'liquidation');
  end if;

  select price_inr, fetched_at into v_price, v_ptime
  from public.prices where instrument_id = v_p.instrument_id
  order by fetched_at desc limit 1;
  if v_price is null or v_ptime < now() - make_interval(secs => public.setting('max_price_age_seconds')) then
    raise exception 'Price for % is stale; try again shortly', v_inst.symbol;
  end if;
  return public._close_position(p_id, v_price, v_ptime, 'player');
end $$;

-- Liquidates positions whose losses reached the margin, and closes positions of accounts
-- whose season is over. Same rules as the order matcher: never waits on a busy account.
create function public._check_positions() returns int
language plpgsql security definer set search_path = '' as $$
declare
  p       public.positions;
  v_acc   public.accounts;
  v_hit   record;
  v_sym   text;
  v_price numeric;
  v_ptime timestamptz;
  v_n     int := 0;
begin
  for p in select * from public.positions where status = 'open' order by id loop
    select * into v_acc from public.accounts where id = p.account_id for update skip locked;
    continue when not found;
    begin
      select * into v_hit from public._trigger_hit(p.instrument_id, p.checked_through, p.liq_price, true);
      if v_hit.hit_t is not null then
        perform public._close_position(p.id, v_hit.hit_price, v_hit.hit_t, 'liquidation');
        select symbol into v_sym from public.instruments where id = p.instrument_id;
        perform public._notice(p.account_id, 'position',
          format('Your %sx %s position was closed automatically at ₹%s: losses reached its ₹%s margin.',
                 p.leverage, v_sym, trim_scale(round(v_hit.hit_price, 8)), p.margin));
        v_n := v_n + 1;
      elsif v_acc.status <> 'active' or v_acc.season_id is distinct from public.current_season_id() then
        select price_inr, fetched_at into v_price, v_ptime
        from public.prices where instrument_id = p.instrument_id order by fetched_at desc limit 1;
        if v_price is not null then
          perform public._close_position(p.id, v_price, v_ptime, 'season_end');
        end if;
      elsif v_hit.last_t > p.checked_through + interval '1 minute' then
        update public.positions set checked_through = v_hit.last_t where id = p.id;
      end if;
    exception when others then
      -- Leave it open; the next run tries again.
      raise warning 'position % check failed: %', p.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

-- The matcher now also watches leveraged positions.
alter function public._match_orders() rename to _match_pending_orders;
create function public._match_orders() returns int
language plpgsql security definer set search_path = '' as $$
begin
  if not pg_try_advisory_xact_lock(724300102) then
    return 0;
  end if;
  return public._match_pending_orders() + public._check_positions();
end $$;

-- ---------------------------------------------------------------------------
-- The bank can close positions too when selling coins does not cover an overdue payment
-- ---------------------------------------------------------------------------
create or replace function public._raise_cash(p_account_id uuid, p_needed numeric) returns numeric
language plpgsql security definer set search_path = '' as $$
declare
  v_cash  numeric;
  v_h     record;
  v_p     record;
  v_qty   numeric;
  v_skip  int[] := '{}';
  v_pskip bigint[] := '{}';
  v_rate  numeric := public.setting('trade_fee_rate');
begin
  loop
    select cash into v_cash from public.accounts where id = p_account_id;
    exit when v_cash >= p_needed;

    -- 1. Largest coin holding first, as before.
    select h.instrument_id, h.quantity, lp.price_inr
      into v_h
    from public.holdings h
    cross join lateral (
      select price_inr from public.prices p where p.instrument_id = h.instrument_id
      order by fetched_at desc limit 1
    ) lp
    where h.account_id = p_account_id and not (h.instrument_id = any (v_skip))
    order by h.quantity * lp.price_inr desc
    limit 1;
    if found then
      v_qty := least(v_h.quantity,
                     ceil((p_needed - v_cash + 0.02) / (v_h.price_inr * (1 - v_rate)) * 1e8) / 1e8);
      begin
        perform public._execute_trade(p_account_id, v_h.instrument_id, 'sell', v_qty, 'liquidation');
      exception when others then
        v_skip := v_skip || v_h.instrument_id;
      end;
      continue;
    end if;

    -- 2. Then the leveraged position worth the most.
    select p.id, lp.price_inr, lp.fetched_at
      into v_p
    from public.positions p
    cross join lateral (
      select x.price_inr, x.fetched_at from public.prices x where x.instrument_id = p.instrument_id
      order by x.fetched_at desc limit 1
    ) lp
    where p.account_id = p_account_id and p.status = 'open' and not (p.id = any (v_pskip))
    order by p.margin + p.quantity * (lp.price_inr - p.entry_price) desc
    limit 1;
    exit when not found;
    begin
      perform public._close_position(v_p.id, v_p.price_inr, v_p.fetched_at, 'bank');
    exception when others then
      v_pskip := v_pskip || v_p.id;
    end;
  end loop;
  return v_cash;
end $$;

-- ---------------------------------------------------------------------------
-- my_state now also returns open positions
-- ---------------------------------------------------------------------------
create or replace function public.my_state() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_acc public.accounts := public.ensure_account();
begin
  perform public._advance_market();
  perform public._match_orders();
  select * into v_acc from public.accounts where id = v_acc.id;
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
      where h.account_id = v_acc.id), '[]'::jsonb),
    'positions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'instrument_id', p.instrument_id, 'symbol', i.symbol,
               'leverage', p.leverage, 'margin', p.margin, 'quantity', p.quantity,
               'entry_price', p.entry_price, 'liq_price', p.liq_price, 'opened_at', p.opened_at)
             order by p.id)
      from public.positions p join public.instruments i on i.id = p.instrument_id
      where p.account_id = v_acc.id and p.status = 'open'), '[]'::jsonb)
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
grant execute on function public.place_pending_order(int, text, text, numeric, numeric, numeric) to authenticated;
grant execute on function public.cancel_pending_order(bigint) to authenticated;
grant execute on function public.open_position(int, numeric, int) to authenticated;
grant execute on function public.close_position(bigint) to authenticated;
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
grant execute on function public.my_season_report(int) to authenticated;
grant execute on function public.my_seasons() to authenticated;
grant execute on function public.my_credit() to authenticated;
grant execute on function public.create_league(text) to authenticated;
grant execute on function public.join_league(text) to authenticated;
grant execute on function public.league_preview(text) to authenticated;
grant execute on function public.leave_league(bigint) to authenticated;
grant execute on function public.remove_league_member(bigint) to authenticated;
grant execute on function public.my_leagues() to authenticated;
grant execute on function public.league_board(bigint, int) to authenticated;
grant execute on function public.run_daily_bank(date) to service_role;
grant execute on function public.run_liquidations() to service_role;
grant execute on function public.run_season_rollover() to service_role;
grant execute on function public.run_ledger_audit() to service_role;
grant execute on function public.run_price_prune() to service_role;
