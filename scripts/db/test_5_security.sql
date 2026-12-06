-- Phase 5: regression sweep over the whole schema, so a future migration cannot quietly
-- open a hole (missing RLS, a write grant, or a callable internal function).
\set ON_ERROR_STOP 1

do $$
declare
  v_bad text;
  v_allowed text[] := array[
    'setting', 'current_season_id', 'ensure_account', 'place_order', 'my_summary',
    'my_state', 'market_feed', 'market_overview', 'market_candles', 'loan_quote', 'take_loan', 'repay_loan', 'my_borrow_limit',
    'leaderboard', 'my_rank', 'admin_set_trading', 'admin_audit', 'admin_audit_runs',
    'admin_ledger', 'delete_my_account',
    'my_season_report', 'my_seasons', 'my_credit', 'place_pending_order', 'cancel_pending_order',
    'create_league', 'join_league', 'league_preview', 'leave_league', 'remove_league_member',
    'my_leagues', 'league_board', 'open_position', 'close_position'
  ];
begin
  -- Every table has row-level security
  select string_agg(tablename, ', ') into v_bad
  from pg_tables where schemaname = 'public' and not rowsecurity;
  assert v_bad is null, format('tables without RLS: %s', v_bad);

  -- Clients never get write rights on any table
  select string_agg(distinct table_name || ':' || grantee || ':' || privilege_type, ', ') into v_bad
  from information_schema.role_table_grants
  where table_schema = 'public' and grantee in ('anon', 'authenticated', 'PUBLIC')
    and privilege_type <> 'SELECT';
  assert v_bad is null, format('client write grants: %s', v_bad);

  -- Only the allow-listed functions are callable by clients
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and (has_function_privilege('authenticated', p.oid, 'execute')
         or has_function_privilege('anon', p.oid, 'execute'))
    and not (p.proname = any (v_allowed));
  assert v_bad is null, format('functions callable by clients but not allow-listed: %s', v_bad);

  -- Anonymous visitors can call only read-only public helpers
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
    and p.proname not in ('setting', 'current_season_id');
  assert v_bad is null, format('anon can call: %s', v_bad);

  -- Every SECURITY DEFINER function pins its search_path
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosecdef
    and not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%');
  assert v_bad is null, format('definer functions without search_path: %s', v_bad);

  -- Views run with the caller's rights (so RLS applies)
  select string_agg(c.relname, ', ') into v_bad
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'v'
    and not coalesce('security_invoker=true' = any (c.reloptions), false);
  assert v_bad is null, format('views without security_invoker: %s', v_bad);

  -- The ledger cannot be changed even by the job role
  assert not has_table_privilege('service_role', 'public.ledger_entries', 'UPDATE'), 'service_role update ledger';
  assert not has_table_privilege('service_role', 'public.ledger_entries', 'DELETE'), 'service_role delete ledger';
end $$;

-- A player cannot read another player's rows in any table
select test.as_user('00000000-0000-0000-0000-00000000000c');
do $$
declare
  t text;
  n int;
begin
  foreach t in array array['accounts', 'ledger_entries', 'orders', 'holdings', 'loans', 'loan_schedule',
                           'loan_accruals', 'notices', 'badges', 'season_results', 'profiles',
                           'trust_events', 'pending_orders', 'league_members', 'positions'] loop
    execute format($q$
      select count(*) from public.%I x where not (%s)
    $q$, t, case t
      when 'profiles' then 'x.id = auth.uid()'
      when 'accounts' then 'x.user_id = auth.uid()'
      when 'badges' then 'x.user_id = auth.uid()'
      when 'season_results' then 'x.user_id = auth.uid()'
      when 'trust_events' then 'x.user_id = auth.uid()'
      when 'league_members' then 'x.user_id = auth.uid()'
      when 'loan_schedule' then 'x.loan_id in (select l.id from public.loans l)'
      when 'loan_accruals' then 'x.loan_id in (select l.id from public.loans l)'
      else 'x.account_id in (select a.id from public.accounts a where a.user_id = auth.uid())'
    end) into n;
    assert n = 0, format('%s leaks %s foreign rows', t, n);
  end loop;
end $$;
reset role;
