-- Phase 2: net worth, portfolio summary and price history for charts.

-- Market value of an account's holdings at the latest stored prices.
create function public._holdings_value(p_account_id uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(round(sum(h.quantity * lp.price_inr), 2), 0)
  from public.holdings h
  cross join lateral (
    select p.price_inr from public.prices p
    where p.instrument_id = h.instrument_id
    order by p.fetched_at desc limit 1
  ) lp
  where h.account_id = p_account_id
$$;

-- Net worth = cash + holdings at stored prices - debt. The only leaderboard measure.
create function public._net_worth(p_account_id uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select a.cash + public._holdings_value(a.id) - a.debt
  from public.accounts a where a.id = p_account_id
$$;

-- The caller's balances for the current season.
create function public.my_summary()
returns table (
  account_id uuid, season_id int, status text,
  cash numeric, debt numeric, holdings_value numeric, net_worth numeric
)
language sql stable security definer set search_path = '' as $$
  select a.id, a.season_id, a.status, a.cash, a.debt,
         public._holdings_value(a.id),
         a.cash + public._holdings_value(a.id) - a.debt
  from public.accounts a
  where a.user_id = auth.uid() and a.season_id = public.current_season_id()
$$;

-- Price series for charts, averaged into at most ~p_points buckets.
create function public.price_history(p_instrument_id int, p_hours int default 24, p_points int default 120)
returns table (bucket timestamptz, price numeric, last_fetched timestamptz)
language sql stable security invoker set search_path = '' as $$
  select date_bin(
           make_interval(secs => greatest(60, (least(greatest(p_hours, 1), 24 * 90) * 3600) / greatest(p_points, 10))),
           p.fetched_at, timestamptz '2000-01-01') as bucket,
         round(avg(p.price_inr), 8),
         max(p.fetched_at)
  from public.prices p
  where p.instrument_id = p_instrument_id
    and p.fetched_at >= now() - make_interval(hours => least(greatest(p_hours, 1), 24 * 90))
  group by 1
  order by 1
$$;

revoke execute on function public._holdings_value(uuid) from public, anon, authenticated;
revoke execute on function public._net_worth(uuid) from public, anon, authenticated;
revoke execute on function public.my_summary() from public, anon;
revoke execute on function public.price_history(int, int, int) from public;
grant execute on function public.my_summary() to authenticated;
grant execute on function public.price_history(int, int, int) to anon, authenticated;
