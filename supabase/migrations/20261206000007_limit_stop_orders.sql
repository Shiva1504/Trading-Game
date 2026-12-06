-- Phase 2b: limit and stop orders (FR-21). Game money only.
--
-- A resting order waits in pending_orders until the simulated price touches its trigger,
-- then fills through the same trade code as a market order. Nothing is reserved while it
-- waits (cash and the ledger stay exactly as they are); cash and holdings are checked again
-- at fill time, and an order that can no longer fill is cancelled with a notice.
--
-- Fill price: the trigger price, or the first price seen past it if the market jumped over
-- it (a stop-loss can fill below its trigger; a buy limit can fill below its limit).

insert into public.game_settings (key, value, note) values
  ('max_open_orders',   10, 'Open limit/stop orders allowed per player'),
  ('order_expiry_days', 7,  'Unfilled limit/stop orders are cancelled after this many days')
on conflict (key) do nothing;

alter table public.orders add column order_type text not null default 'market'
  check (order_type in ('market', 'limit', 'stop'));

create table public.pending_orders (
  id              bigserial primary key,
  account_id      uuid not null references public.accounts (id) on delete cascade,
  instrument_id   int not null references public.instruments (id),
  side            text not null check (side in ('buy', 'sell')),
  order_type      text not null check (order_type in ('limit', 'stop')),
  trigger_price   numeric(24,8) not null check (trigger_price > 0),
  quantity        numeric(30,8) check (quantity > 0),
  value_inr       numeric(20,2) check (value_inr > 0),
  status          text not null default 'open' check (status in ('open', 'filled', 'cancelled', 'expired')),
  checked_through timestamptz not null,      -- prices up to here have been checked
  expires_at      timestamptz not null,
  order_id        bigint references public.orders (id) on delete set null,
  note            text,
  created_at      timestamptz not null default now(),
  closed_at       timestamptz,
  check ((quantity is null) <> (value_inr is null)),
  check (side = 'buy' or quantity is not null)
);
create index pending_orders_open_idx on public.pending_orders (id) where status = 'open';
create index pending_orders_account_idx on public.pending_orders (account_id, id desc);

alter table public.pending_orders enable row level security;
create policy "own pending orders" on public.pending_orders for select to authenticated
  using (account_id in (select id from public.accounts where user_id = (select auth.uid())));
revoke all on public.pending_orders from anon, authenticated;
grant select on public.pending_orders to authenticated;

-- ---------------------------------------------------------------------------
-- Trades at a given price. The market-order path now looks up the latest price and
-- calls this; resting orders call it with their fill price.
-- ---------------------------------------------------------------------------
create function public._execute_trade_at_price(
  p_account_id uuid, p_instrument_id int, p_side text, p_quantity numeric,
  p_reason text, p_price numeric, p_ptime timestamptz, p_order_type text default 'market'
) returns public.orders
language plpgsql security definer set search_path = '' as $$
declare
  v_inst    public.instruments;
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
  if p_price is null or p_price <= 0 then
    raise exception 'No price for %', v_inst.symbol;
  end if;
  if v_qty is null or v_qty <= 0 then
    raise exception 'Quantity must be greater than zero';
  end if;

  v_gross := round(v_qty * p_price, 2);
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

  insert into public.orders (account_id, instrument_id, side, quantity, price, price_time, gross, fee, reason, order_type)
  values (p_account_id, p_instrument_id, p_side, v_qty, p_price, p_ptime, v_gross, v_fee, p_reason, p_order_type)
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

create or replace function public._execute_trade_at_latest(
  p_account_id uuid, p_instrument_id int, p_side text, p_quantity numeric,
  p_reason text default 'player'
) returns public.orders
language plpgsql security definer set search_path = '' as $$
declare
  v_inst  public.instruments;
  v_price numeric;
  v_ptime timestamptz;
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
  return public._execute_trade_at_price(p_account_id, p_instrument_id, p_side, p_quantity,
                                        p_reason, v_price, v_ptime, 'market');
end $$;

-- ---------------------------------------------------------------------------
-- Trigger check
-- ---------------------------------------------------------------------------
-- First time after p_since that the price reached p_trigger (falling: at or below it;
-- rising: at or above it), the fill price there, and the latest observation time.
-- Raw ticks are used where they exist; minute candles cover idle gaps, which have no ticks.
create function public._trigger_hit(
  p_instrument_id int, p_since timestamptz, p_trigger numeric, p_falling boolean,
  out hit_t timestamptz, out hit_price numeric, out last_t timestamptz
)
language sql stable security definer set search_path = '' as $$
  with obs as (
    select p.fetched_at as t, p.price_inr as o, p.price_inr as h, p.price_inr as l
    from public.prices p
    where p.instrument_id = p_instrument_id and p.fetched_at > p_since
    union all
    select c.bucket, c.open, c.high, c.low
    from public.candles c
    where c.instrument_id = p_instrument_id and c.bucket > p_since
      and not exists (select 1 from public.prices p2
                      where p2.instrument_id = c.instrument_id
                        and p2.fetched_at >= c.bucket and p2.fetched_at < c.bucket + interval '1 minute')
  ), hit as (
    select t, o from obs
    where case when p_falling then l <= p_trigger else h >= p_trigger end
    order by t limit 1
  )
  select hit.t,
         case when p_falling then least(p_trigger, hit.o) else greatest(p_trigger, hit.o) end,
         (select max(t) from obs)
  from (select 1) one left join hit on true
$$;

-- Fills, expires or cancels resting orders. Never waits: one matcher at a time, and an
-- account that another transaction holds is skipped until the next run.
create function public._match_orders() returns int
language plpgsql security definer set search_path = '' as $$
declare
  po       public.pending_orders;
  v_acc    public.accounts;
  v_sym    text;
  v_hit    record;
  v_qty    numeric;
  v_held   numeric;
  v_order  public.orders;
  v_label  text;
  v_filled int := 0;
begin
  if not pg_try_advisory_xact_lock(724300102) then
    return 0;
  end if;

  for po in select * from public.pending_orders where status = 'open' order by id loop
    select * into v_acc from public.accounts where id = po.account_id for update skip locked;
    continue when not found;
    select symbol into v_sym from public.instruments where id = po.instrument_id;
    v_label := format('%s %s %s at ₹%s', initcap(po.order_type), po.side, v_sym, trim_scale(po.trigger_price));

    if v_acc.status <> 'active' or v_acc.season_id is distinct from public.current_season_id() then
      update public.pending_orders set status = 'cancelled', note = 'Season ended', closed_at = now()
      where id = po.id;
      continue;
    end if;

    select * into v_hit from public._trigger_hit(po.instrument_id, po.checked_through, po.trigger_price,
                                                  (po.side = 'buy') = (po.order_type = 'limit'));
    if v_hit.hit_t is null then
      if po.expires_at <= now() then
        update public.pending_orders set status = 'expired', note = 'Not filled in time', closed_at = now()
        where id = po.id;
        perform public._notice(po.account_id, 'order', v_label || ' expired without filling.');
      elsif v_hit.last_t > po.checked_through + interval '1 minute' then
        -- Nothing reached the trigger; skip these prices next time (written at most once a minute).
        update public.pending_orders set checked_through = v_hit.last_t where id = po.id;
      end if;
      continue;
    end if;

    begin
      if po.side = 'sell' then
        select quantity into v_held from public.holdings
        where account_id = po.account_id and instrument_id = po.instrument_id;
        v_qty := least(po.quantity, coalesce(v_held, 0));
        if v_qty <= 0 then
          raise exception 'You no longer hold any %', v_sym;
        end if;
      else
        v_qty := coalesce(po.quantity, trunc(po.value_inr / v_hit.hit_price, 8));
      end if;

      v_order := public._execute_trade_at_price(po.account_id, po.instrument_id, po.side, v_qty, 'player',
                                                round(v_hit.hit_price, 8), v_hit.hit_t, po.order_type);
      update public.pending_orders
      set status = 'filled', order_id = v_order.id, checked_through = v_hit.hit_t, closed_at = now(),
          note = case when v_order.quantity < coalesce(po.quantity, v_order.quantity)
                      then 'Filled for the units you still held' end
      where id = po.id;
      perform public._notice(po.account_id, 'order',
        format('%s filled: %s %s at ₹%s (fee ₹%s).', v_label,
               case when po.side = 'buy' then 'bought' else 'sold' end,
               trim_scale(v_order.quantity), trim_scale(v_order.price), v_order.fee));
      v_filled := v_filled + 1;
    exception when others then
      update public.pending_orders set status = 'cancelled', note = sqlerrm, closed_at = now()
      where id = po.id;
      perform public._notice(po.account_id, 'order', format('%s was cancelled: %s.', v_label, rtrim(sqlerrm, '.')));
    end;
  end loop;
  return v_filled;
end $$;

-- ---------------------------------------------------------------------------
-- Player entry points
-- ---------------------------------------------------------------------------
create function public.place_pending_order(
  p_instrument_id int, p_side text, p_type text, p_trigger numeric,
  p_quantity numeric default null, p_value_inr numeric default null
) returns public.pending_orders
language plpgsql security definer set search_path = '' as $$
declare
  v_acc     public.accounts;
  v_inst    public.instruments;
  v_price   numeric;
  v_ptime   timestamptz;
  v_qty     numeric := trunc(p_quantity, 8);
  v_value   numeric := round(p_value_inr, 2);
  v_falling boolean;
  v_held    numeric;
  v_po      public.pending_orders;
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
  if p_side is null or p_side not in ('buy', 'sell') then
    raise exception 'Side must be buy or sell';
  end if;
  if p_type is null or p_type not in ('limit', 'stop') then
    raise exception 'Order type must be limit or stop';
  end if;
  if p_trigger is null or p_trigger <= 0 then
    raise exception 'Set a trigger price above zero';
  end if;
  if (v_qty is null) = (v_value is null) then
    raise exception 'Give either a quantity or an amount';
  end if;
  if p_side = 'sell' and v_qty is null then
    raise exception 'Sell orders are placed by quantity';
  end if;
  if coalesce(v_qty, v_value) <= 0 then
    raise exception 'Quantity must be greater than zero';
  end if;

  select price_inr, fetched_at into v_price, v_ptime
  from public.prices where instrument_id = p_instrument_id
  order by fetched_at desc limit 1;
  if v_price is null then
    raise exception 'No price for % yet', v_inst.symbol;
  end if;

  -- Buy limits and stop-losses wait for the price to fall; sell limits and buy stops for it to rise.
  v_falling := (p_side = 'buy') = (p_type = 'limit');
  if v_falling and p_trigger >= v_price then
    raise exception '%', case when p_side = 'buy'
      then format('A buy limit must be below the current price (₹%s). To buy now, use a market order.', v_price)
      else format('A stop-loss must be below the current price (₹%s).', v_price) end;
  elsif not v_falling and p_trigger <= v_price then
    raise exception '%', case when p_side = 'sell'
      then format('A sell limit must be above the current price (₹%s). To sell now, use a market order.', v_price)
      else format('A buy stop must be above the current price (₹%s).', v_price) end;
  end if;

  if coalesce(v_value, round(v_qty * p_trigger, 2)) < public.setting('min_order_value') then
    raise exception 'Minimum order is ₹%', public.setting('min_order_value');
  end if;
  if p_side = 'buy' then
    -- Checked again when it fills; nothing is set aside meanwhile.
    if v_acc.cash < coalesce(v_value, round(v_qty * p_trigger, 2)) * (1 + public.setting('trade_fee_rate')) then
      raise exception 'Not enough game cash for this order (you have ₹%)', v_acc.cash;
    end if;
  else
    select quantity into v_held from public.holdings
    where account_id = v_acc.id and instrument_id = p_instrument_id;
    if coalesce(v_held, 0) < v_qty then
      raise exception 'Not enough % to sell', v_inst.symbol;
    end if;
  end if;

  if (select count(*) from public.pending_orders where account_id = v_acc.id and status = 'open')
     >= public.setting('max_open_orders') then
    raise exception 'You can have at most % open orders', public.setting('max_open_orders');
  end if;

  insert into public.pending_orders (account_id, instrument_id, side, order_type, trigger_price,
                                     quantity, value_inr, checked_through, expires_at)
  values (v_acc.id, p_instrument_id, p_side, p_type, p_trigger, v_qty, v_value, v_ptime,
          now() + make_interval(days => public.setting('order_expiry_days')::int))
  returning * into v_po;
  return v_po;
end $$;

create function public.cancel_pending_order(p_id bigint) returns public.pending_orders
language plpgsql security definer set search_path = '' as $$
declare
  v_po public.pending_orders;
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  -- Same lock order as the matcher (account first), so a cancel and a fill cannot cross.
  perform 1 from public.accounts a
  where a.id = (select account_id from public.pending_orders where id = p_id) and a.user_id = auth.uid()
  for update;
  update public.pending_orders po
  set status = 'cancelled', note = 'Cancelled by you', closed_at = now()
  where po.id = p_id and po.status = 'open'
    and po.account_id in (select id from public.accounts where user_id = auth.uid())
  returning * into v_po;
  if v_po.id is null then
    raise exception 'That order is no longer open';
  end if;
  return v_po;
end $$;

-- ---------------------------------------------------------------------------
-- Run the matcher wherever the market moves without an account lock held. No schedule is
-- needed: an idle market is filled in on the next visit and orders are checked against
-- those prices then, at the time and price where each one would have filled. The bank and
-- season jobs match first, so a stop-loss acts before a liquidation looks at holdings.
-- ---------------------------------------------------------------------------
create or replace function public.market_feed(p_since timestamptz default null)
returns table (instrument_id int, t timestamptz, price numeric)
language plpgsql security definer set search_path = '' as $$
begin
  -- Polled every second by every open tab: match only when this call moved the market.
  if public._advance_market() > 0 then
    perform public._match_orders();
  end if;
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
      where h.account_id = v_acc.id), '[]'::jsonb)
  );
end $$;

create or replace function public.run_daily_bank(p_today date default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  perform public._match_orders();
  return public._run_daily_bank_at_latest(p_today);
end $$;

create or replace function public.run_liquidations() returns int
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  perform public._match_orders();
  return public._run_liquidations_at_latest();
end $$;

create or replace function public.run_season_rollover() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform public._advance_market();
  perform public._match_orders();
  return public._run_season_rollover_at_latest();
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
grant execute on function public.run_daily_bank(date) to service_role;
grant execute on function public.run_liquidations() to service_role;
grant execute on function public.run_season_rollover() to service_role;
grant execute on function public.run_ledger_audit() to service_role;
grant execute on function public.run_price_prune() to service_role;
