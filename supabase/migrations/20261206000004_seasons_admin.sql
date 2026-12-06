-- Phase 4: season rollover, leaderboard, badges, admin tools, ledger audit, account deletion.

alter table public.loans drop constraint loans_status_check;
alter table public.loans add constraint loans_status_check
  check (status in ('active', 'repaid', 'defaulted', 'season_closed'));

-- ---------------------------------------------------------------------------
-- Season results and badges (titles only; no cash value)
-- ---------------------------------------------------------------------------
create table public.season_results (
  season_id    int not null references public.seasons (id),
  account_id   uuid not null references public.accounts (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  display_name text not null,
  net_worth    numeric(20,2) not null,
  rank         int not null,
  bankrupt     boolean not null,
  primary key (season_id, account_id)
);

create table public.badges (
  id          bigserial primary key,
  user_id     uuid not null references public.profiles (id) on delete cascade,
  season_id   int not null references public.seasons (id),
  code        text not null,
  title       text not null,
  description text not null,
  awarded_at  timestamptz not null default now(),
  unique (user_id, season_id, code)
);

create function public._award(p_user uuid, p_season int, p_code text, p_title text, p_desc text) returns void
language sql security definer set search_path = '' as $$
  insert into public.badges (user_id, season_id, code, title, description)
  values (p_user, p_season, p_code, p_title, p_desc)
  on conflict do nothing
$$;

-- Live ranking by net worth for a season (closed seasons use the stored results).
create function public.leaderboard(p_season_id int default null, p_limit int default 100)
returns table (rank bigint, display_name text, net_worth numeric, bankrupt boolean, is_me boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_season public.seasons;
begin
  select * into v_season from public.seasons
  where id = coalesce(p_season_id, public.current_season_id());
  if not found then
    return;
  end if;
  if v_season.status = 'closed' then
    return query
      select r.rank::bigint, r.display_name, r.net_worth, r.bankrupt, r.user_id = auth.uid()
      from public.season_results r where r.season_id = v_season.id
      order by r.rank limit least(p_limit, 500);
  else
    return query
      with nw as (
        select a.user_id, p.display_name, public._net_worth(a.id) as net_worth, a.status = 'bankrupt' as bankrupt
        from public.accounts a join public.profiles p on p.id = a.user_id
        where a.season_id = v_season.id
      )
      select rank() over (order by nw.bankrupt, nw.net_worth desc), nw.display_name, nw.net_worth,
             nw.bankrupt, nw.user_id = auth.uid()
      from nw
      order by 1 limit least(p_limit, 500);
  end if;
end $$;

-- The caller's rank in the current season.
create function public.my_rank() returns jsonb
language sql stable security definer set search_path = '' as $$
  with nw as (
    select a.user_id, public._net_worth(a.id) as net_worth, a.status = 'bankrupt' as bankrupt
    from public.accounts a where a.season_id = public.current_season_id()
  ), ranked as (
    select user_id, rank() over (order by bankrupt, net_worth desc) as rank from nw
  )
  select jsonb_build_object('rank', (select rank from ranked where user_id = auth.uid()),
                            'players', (select count(*) from nw))
$$;

-- Closes every season whose end has passed, records results, awards badges and opens
-- the next season. Safe to re-run.
create function public.run_season_rollover() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_season  public.seasons;
  v_closed  int := 0;
  v_players int;
  r         record;
begin
  for v_season in
    select * from public.seasons where status = 'active' and ends_at <= now() order by starts_at
    for update
  loop
    -- Freeze every account (stops trading and the bank) before measuring.
    perform 1 from public.accounts where season_id = v_season.id for update;

    insert into public.season_results (season_id, account_id, user_id, display_name, net_worth, rank, bankrupt)
    select v_season.id, x.id, x.user_id, x.display_name, x.net_worth,
           rank() over (order by x.bankrupt, x.net_worth desc), x.bankrupt
    from (
      select a.id, a.user_id, p.display_name, public._net_worth(a.id) as net_worth,
             a.status = 'bankrupt' as bankrupt
      from public.accounts a join public.profiles p on p.id = a.user_id
      where a.season_id = v_season.id
    ) x
    on conflict do nothing;

    select count(*) into v_players from public.season_results where season_id = v_season.id;

    for r in
      select sr.*,
             (select count(*) from public.loans l where l.account_id = sr.account_id) as loans,
             (select count(*) from public.loans l where l.account_id = sr.account_id
                and l.status = 'repaid' and l.missed_count = 0) as clean_loans,
             (select coalesce(sum(missed_count), 0) from public.loans l where l.account_id = sr.account_id) as missed,
             (select count(*) from public.orders o where o.account_id = sr.account_id and o.reason = 'liquidation') as liquidations,
             (select count(*) from public.orders o where o.account_id = sr.account_id and o.reason = 'player') as trades,
             (select debt from public.accounts a where a.id = sr.account_id) as debt
      from public.season_results sr where sr.season_id = v_season.id
    loop
      if r.rank = 1 and not r.bankrupt then
        perform public._award(r.user_id, v_season.id, 'champion', 'Season Champion', 'Highest net worth of ' || v_season.name);
      end if;
      if r.rank <= 3 and not r.bankrupt then
        perform public._award(r.user_id, v_season.id, 'podium', 'Podium Finish', 'Finished in the top 3 of ' || v_season.name);
      end if;
      if v_players >= 10 and r.rank <= ceil(v_players * 0.1) and not r.bankrupt then
        perform public._award(r.user_id, v_season.id, 'top10', 'Top 10%', 'Finished in the top 10% of ' || v_season.name);
      end if;
      if r.clean_loans > 0 and r.missed = 0 and r.liquidations = 0 then
        perform public._award(r.user_id, v_season.id, 'disciplined', 'Disciplined Borrower', 'Repaid every loan on time');
      end if;
      if r.trades > 0 and not r.bankrupt and r.debt = 0 and r.net_worth > public.setting('starting_cash') then
        perform public._award(r.user_id, v_season.id, 'debt_free_gain', 'Debt-free Gain', 'Finished debt-free and above the starting ₹1,000');
      end if;
      if r.loans > 0 and not r.bankrupt then
        perform public._award(r.user_id, v_season.id, 'survivor', 'Survivor', 'Borrowed and finished the season solvent');
      end if;
    end loop;

    update public.loan_schedule s set status = 'cancelled'
    from public.loans l join public.accounts a on a.id = l.account_id
    where s.loan_id = l.id and a.season_id = v_season.id and l.status = 'active'
      and s.status in ('scheduled', 'missed');
    update public.loans l set status = 'season_closed', closed_at = now()
    from public.accounts a
    where a.id = l.account_id and a.season_id = v_season.id and l.status = 'active';
    update public.accounts set status = 'closed' where season_id = v_season.id and status = 'active';
    update public.seasons set status = 'closed' where id = v_season.id;
    v_closed := v_closed + 1;
  end loop;

  return jsonb_build_object('closed', v_closed, 'current', public._ensure_current_season());
end $$;

-- ---------------------------------------------------------------------------
-- Ledger audit: each balance must equal the sum of its ledger entries
-- ---------------------------------------------------------------------------
create table public.audit_runs (
  id         bigserial primary key,
  ran_at     timestamptz not null default now(),
  accounts   int not null,
  mismatches jsonb not null
);

create function public._ledger_mismatches()
returns table (account_id uuid, cash numeric, ledger_cash numeric, debt numeric, ledger_debt numeric, loan_debt numeric)
language sql stable security definer set search_path = '' as $$
  select a.id, a.cash, coalesce(l.cash, 0), a.debt, coalesce(l.debt, 0), coalesce(lo.debt, 0)
  from public.accounts a
  left join (
    select account_id,
           sum(amount) filter (where kind = 'cash') as cash,
           sum(amount) filter (where kind = 'debt') as debt
    from public.ledger_entries group by account_id
  ) l on l.account_id = a.id
  left join (
    select account_id, sum(balance) as debt from public.loans where status = 'active' group by account_id
  ) lo on lo.account_id = a.id
  where a.cash <> coalesce(l.cash, 0)
     or a.debt <> coalesce(l.debt, 0)
     or (a.status = 'active' and a.debt <> coalesce(lo.debt, 0))
$$;

create function public.run_ledger_audit() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_bad jsonb;
  v_n   int;
begin
  select coalesce(jsonb_agg(to_jsonb(m)), '[]'::jsonb) into v_bad from public._ledger_mismatches() m;
  select count(*) into v_n from public.accounts;
  insert into public.audit_runs (accounts, mismatches) values (v_n, v_bad);
  return jsonb_build_object('accounts', v_n, 'mismatches', jsonb_array_length(v_bad));
end $$;

-- Keeps the free database small: raw prices older than 35 days are dropped.
create function public.run_price_prune() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_n int;
begin
  delete from public.prices where fetched_at < now() - interval '35 days';
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- Admin (profiles.is_admin, set by hand in SQL)
-- ---------------------------------------------------------------------------
create table public.admin_actions (
  id         bigserial primary key,
  admin_id   uuid references public.profiles (id) on delete set null,
  action     text not null,
  detail     jsonb not null,
  created_at timestamptz not null default now()
);

create function public._require_admin() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and is_admin) then
    raise exception 'Admins only';
  end if;
end $$;

create function public.admin_set_trading(p_instrument_id int, p_enabled boolean) returns public.instruments
language plpgsql security definer set search_path = '' as $$
declare
  v_inst public.instruments;
begin
  perform public._require_admin();
  update public.instruments set trading_enabled = p_enabled where id = p_instrument_id returning * into v_inst;
  if not found then
    raise exception 'Unknown instrument';
  end if;
  insert into public.admin_actions (admin_id, action, detail)
  values (auth.uid(), case when p_enabled then 'resume_trading' else 'pause_trading' end,
          jsonb_build_object('instrument', v_inst.symbol));
  return v_inst;
end $$;

create function public.admin_audit() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_res jsonb;
begin
  perform public._require_admin();
  v_res := public.run_ledger_audit();
  insert into public.admin_actions (admin_id, action, detail) values (auth.uid(), 'run_audit', v_res);
  return v_res;
end $$;

create function public.admin_audit_runs(p_limit int default 20)
returns setof public.audit_runs
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public._require_admin();
  return query select * from public.audit_runs order by id desc limit least(p_limit, 200);
end $$;

-- Ledger rows for one player (by display name) in the current season.
create function public.admin_ledger(p_display_name text, p_limit int default 200)
returns table (id bigint, display_name text, season_id int, kind text, type text, amount numeric,
               ref_type text, ref_id text, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public._require_admin();
  return query
    select l.id, p.display_name, a.season_id, l.kind, l.type, l.amount, l.ref_type, l.ref_id, l.created_at
    from public.ledger_entries l
    join public.accounts a on a.id = l.account_id
    join public.profiles p on p.id = a.user_id
    where p.display_name ilike p_display_name
    order by l.id desc
    limit least(p_limit, 1000);
end $$;

-- ---------------------------------------------------------------------------
-- Privacy: players can delete their account and all its data
-- ---------------------------------------------------------------------------
create function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in';
  end if;
  -- Allows the append-only ledger rows of this user to be removed with the account.
  perform set_config('app.purge', 'on', true);
  delete from auth.users where id = v_uid;
  perform set_config('app.purge', 'off', true);
end $$;

-- ---------------------------------------------------------------------------
-- Security
-- ---------------------------------------------------------------------------
alter table public.season_results enable row level security;
alter table public.badges         enable row level security;
alter table public.audit_runs     enable row level security;
alter table public.admin_actions  enable row level security;

create policy "own results" on public.season_results for select to authenticated
  using (user_id = (select auth.uid()));
create policy "own badges" on public.badges for select to authenticated
  using (user_id = (select auth.uid()));
-- audit_runs and admin_actions: no policies; read through admin functions only.

revoke all on public.season_results, public.badges, public.audit_runs, public.admin_actions
  from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
grant select on public.season_results, public.badges to authenticated;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.setting(text) to anon, authenticated;
grant execute on function public.current_season_id() to anon, authenticated;
grant execute on function public.ensure_account() to authenticated;
grant execute on function public.place_order(int, text, numeric, numeric) to authenticated;
grant execute on function public.my_summary() to authenticated;
grant execute on function public.price_history(int, int, int) to anon, authenticated;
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

-- 00:01 IST rollover (18:31 UTC), 01:00 IST audit, 02:00 IST price prune.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('season-rollover', '31 18 * * *', 'select public.run_season_rollover()');
    perform cron.schedule('ledger-audit', '30 19 * * *', 'select public.run_ledger_audit()');
    perform cron.schedule('price-prune', '30 20 * * *', 'select public.run_price_prune()');
  end if;
end $$;
