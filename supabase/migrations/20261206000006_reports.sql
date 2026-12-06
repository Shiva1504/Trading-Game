-- Phase 2a: post-season report (FR-19), credit record and loan history. Read-only, except
-- for a small log of trust-level changes so the credit screen can show how it moved.

-- ---------------------------------------------------------------------------
-- Trust history (recorded from now on; earlier changes were not logged)
-- ---------------------------------------------------------------------------
create table public.trust_events (
  id         bigserial primary key,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  old_level  int not null,
  new_level  int not null,
  reason     text not null check (reason in ('repaid', 'liquidation', 'bankruptcy')),
  created_at timestamptz not null default now()
);
create index trust_events_user_idx on public.trust_events (user_id, id desc);

-- The bank changes trust in three places: +1 for a clean repayment, -2 on liquidation, reset
-- to 1 on bankruptcy (which marks the account bankrupt first).
create function public._log_trust_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.trust_level is distinct from old.trust_level then
    insert into public.trust_events (user_id, old_level, new_level, reason)
    values (new.id, old.trust_level, new.trust_level,
      case
        when new.trust_level > old.trust_level then 'repaid'
        when exists (select 1 from public.accounts a
                     where a.user_id = new.id and a.status = 'bankrupt'
                       and a.season_id = public.current_season_id()) then 'bankruptcy'
        else 'liquidation'
      end);
  end if;
  return new;
end $$;

create trigger profiles_trust_log after update of trust_level on public.profiles
  for each row execute function public._log_trust_change();

alter table public.trust_events enable row level security;
create policy "own trust events" on public.trust_events for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.trust_events from anon, authenticated;
grant select on public.trust_events to authenticated;

-- ---------------------------------------------------------------------------
-- Season report: where the money went (FR-19)
-- ---------------------------------------------------------------------------
-- Net worth moves only through four things, so they always add up exactly:
--   net worth = starting cash + market result - trading fees - interest
-- (loans and repayments change cash and debt by the same amount). The market result is
-- derived from that identity, so it includes every price move, open and closed.
create function public.my_season_report(p_season_id int default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid      uuid := auth.uid();
  v_acc      public.accounts;
  v_season   public.seasons;
  v_result   public.season_results;
  v_final    boolean;
  v_nw       numeric;
  v_start    numeric;
  v_fees     numeric;
  v_interest numeric;
  v_penalty  numeric;
  v_coins    jsonb := '[]'::jsonb;
  v_loans    jsonb;
  o          record;
  i          record;
  v_qty      numeric;
  v_cost     numeric;
  v_part     numeric;
  v_real     numeric;
  v_bought   numeric;
  v_sold     numeric;
  v_cfees    numeric;
  v_trades   int;
  v_forced   int;
  v_forced_v numeric;
begin
  if v_uid is null then
    raise exception 'Not signed in';
  end if;
  select * into v_acc from public.accounts
  where user_id = v_uid and season_id = coalesce(p_season_id, public.current_season_id());
  if not found then
    return null;
  end if;
  select * into v_season from public.seasons where id = v_acc.season_id;

  select * into v_result from public.season_results where account_id = v_acc.id;
  v_final := found;
  v_nw := case when v_final then v_result.net_worth else public._net_worth(v_acc.id) end;

  select coalesce(sum(amount) filter (where type = 'season_credit'), 0),
         coalesce(-sum(amount) filter (where type = 'fee'), 0),
         coalesce(sum(amount) filter (where kind = 'debt' and type = 'interest'), 0)
  into v_start, v_fees, v_interest
  from public.ledger_entries where account_id = v_acc.id;

  -- The part of each day's interest that came from the late (penalty) rate.
  select coalesce(sum(la.interest - round(la.interest * l.daily_rate / la.rate, 2)), 0) into v_penalty
  from public.loan_accruals la join public.loans l on l.id = la.loan_id
  where l.account_id = v_acc.id and la.rate > l.daily_rate;

  -- Per coin: realised result on sales at average cost (buy fees included in cost).
  for i in
    select distinct x.instrument_id, ins.symbol, ins.name
    from public.orders x join public.instruments ins on ins.id = x.instrument_id
    where x.account_id = v_acc.id order by ins.symbol
  loop
    v_qty := 0; v_cost := 0; v_real := 0; v_bought := 0; v_sold := 0;
    v_cfees := 0; v_trades := 0; v_forced := 0; v_forced_v := 0;
    for o in
      select * from public.orders
      where account_id = v_acc.id and instrument_id = i.instrument_id order by id
    loop
      v_trades := v_trades + 1;
      v_cfees := v_cfees + o.fee;
      if o.side = 'buy' then
        v_bought := v_bought + o.gross;
        v_qty := v_qty + o.quantity;
        v_cost := v_cost + o.gross + o.fee;
      else
        v_sold := v_sold + o.gross;
        v_part := case when v_qty > 0 then round(v_cost * least(o.quantity / v_qty, 1), 2) else 0 end;
        v_real := v_real + o.gross - o.fee - v_part;
        v_cost := v_cost - v_part;
        v_qty := greatest(v_qty - o.quantity, 0);
        if o.reason = 'liquidation' then
          v_forced := v_forced + 1;
          v_forced_v := v_forced_v + o.gross;
        end if;
      end if;
    end loop;
    v_coins := v_coins || jsonb_build_object(
      'instrument_id', i.instrument_id, 'symbol', i.symbol, 'name', i.name,
      'trades', v_trades, 'bought', v_bought, 'sold', v_sold, 'fees', v_cfees,
      'realised', v_real, 'open_quantity', v_qty, 'open_cost', v_cost,
      'forced_sales', v_forced, 'forced_value', v_forced_v);
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', l.id, 'tier', l.tier, 'repayment', l.repayment, 'principal', l.principal,
           'term_days', l.term_days, 'daily_rate', l.daily_rate, 'interest', l.interest_charged,
           'penalty', coalesce(pen.extra, 0), 'status', l.status, 'missed', l.missed_count,
           'liquidated', exists (select 1 from public.ledger_entries le
                                 where le.account_id = v_acc.id and le.type = 'liquidation_payment'
                                   and le.ref_type = 'loan' and le.ref_id = l.id::text),
           'opened_on', l.opened_on, 'due_on', l.due_on, 'closed_at', l.closed_at)
         order by l.id), '[]'::jsonb)
  into v_loans
  from public.loans l
  left join lateral (
    select sum(la.interest - round(la.interest * l.daily_rate / la.rate, 2)) as extra
    from public.loan_accruals la where la.loan_id = l.id and la.rate > l.daily_rate
  ) pen on true
  where l.account_id = v_acc.id;

  return jsonb_build_object(
    'season', jsonb_build_object('id', v_season.id, 'name', v_season.name,
                                 'starts_at', v_season.starts_at, 'ends_at', v_season.ends_at,
                                 'status', v_season.status),
    'final', v_final,
    'status', v_acc.status,
    'rank', case when v_final then v_result.rank end,
    'players', case when v_final then (select count(*) from public.season_results r
                                       where r.season_id = v_acc.season_id) end,
    'start', v_start,
    'net_worth', v_nw,
    'fees', v_fees,
    'interest', v_interest,
    'penalty_interest', v_penalty,
    'market_result', v_nw - v_start + v_fees + v_interest,
    'debt', v_acc.debt,
    'coins', v_coins,
    'loans', v_loans,
    'badges', coalesce((select jsonb_agg(jsonb_build_object('title', b.title, 'description', b.description))
                        from public.badges b where b.user_id = v_uid and b.season_id = v_acc.season_id), '[]'::jsonb)
  );
end $$;

-- Seasons the caller has played, newest first (for the report's season picker).
create function public.my_seasons()
returns table (season_id int, name text, status text, account_status text)
language sql stable security definer set search_path = '' as $$
  select s.id, s.name, s.status, a.status
  from public.accounts a join public.seasons s on s.id = a.season_id
  where a.user_id = auth.uid()
  order by s.starts_at desc
$$;

-- ---------------------------------------------------------------------------
-- Credit record: trust level, repayment record across seasons, debt over time
-- ---------------------------------------------------------------------------
create function public.my_credit() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_trust int;
  v_acc   uuid;
begin
  if v_uid is null then
    raise exception 'Not signed in';
  end if;
  select trust_level into v_trust from public.profiles where id = v_uid;
  select id into v_acc from public.accounts
  where user_id = v_uid and season_id = public.current_season_id();

  return jsonb_build_object(
    'trust_level', v_trust,
    'max_trust', public.setting('max_trust_level'),
    'cap_per_trust', public.setting('loan_cap_per_trust'),
    'record', (
      select jsonb_build_object(
        'loans', count(*),
        'open', count(*) filter (where l.status = 'active'),
        'repaid_clean', count(*) filter (where l.status = 'repaid' and l.missed_count = 0),
        'repaid_late', count(*) filter (where l.status = 'repaid' and l.missed_count > 0),
        'defaulted', count(*) filter (where l.status = 'defaulted'),
        'season_closed', count(*) filter (where l.status = 'season_closed'),
        'missed_payments', coalesce(sum(l.missed_count), 0),
        'liquidations', (select count(distinct le.ref_id) from public.ledger_entries le
                         join public.accounts a2 on a2.id = le.account_id
                         where a2.user_id = v_uid and le.type = 'liquidation_payment'),
        'borrowed', coalesce(sum(l.principal), 0),
        'interest', coalesce(sum(l.interest_charged), 0))
      from public.loans l join public.accounts a on a.id = l.account_id
      where a.user_id = v_uid),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('old', e.old_level, 'new', e.new_level,
                                          'reason', e.reason, 'at', e.created_at) order by e.id desc)
      from (select * from public.trust_events where user_id = v_uid order by id desc limit 50) e), '[]'::jsonb),
    'loans', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', l.id, 'season', s.name, 'tier', l.tier, 'principal', l.principal,
               'interest', l.interest_charged, 'status', l.status, 'missed', l.missed_count,
               'opened_on', l.opened_on, 'closed_at', l.closed_at) order by l.id desc)
      from (select l.* from public.loans l join public.accounts a on a.id = l.account_id
            where a.user_id = v_uid order by l.id desc limit 100) l
      join public.accounts a on a.id = l.account_id
      join public.seasons s on s.id = a.season_id), '[]'::jsonb),
    -- Debt after each change this season, for the chart.
    'debt_series', coalesce((
      select jsonb_agg(jsonb_build_object('t', x.created_at, 'debt', x.debt) order by x.id)
      from (select le.id, le.created_at,
                   sum(le.amount) over (order by le.id) as debt
            from public.ledger_entries le
            where le.account_id = v_acc and le.kind = 'debt') x), '[]'::jsonb)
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
grant execute on function public.my_season_report(int) to authenticated;
grant execute on function public.my_seasons() to authenticated;
grant execute on function public.my_credit() to authenticated;
grant execute on function public.run_daily_bank(date) to service_role;
grant execute on function public.run_liquidations() to service_role;
grant execute on function public.run_season_rollover() to service_role;
grant execute on function public.run_ledger_audit() to service_role;
grant execute on function public.run_price_prune() to service_role;
