-- Phase 2a tests: season report, credit record, trust history.
\set ON_ERROR_STOP 1

update public.game_settings set value = 0 where key = 'market_sim';
select test.set_price('BTC', 7000000);
select test.set_price('ETH', 250000);

-- 1. The report's parts add up, and per-coin results use average cost
select test.new_player('00000000-0000-0000-0000-000000000071', 'Ira');
select test.as_user('00000000-0000-0000-0000-000000000071');
select public.place_order((select id from public.instruments where symbol = 'BTC'), 'buy', null, 500);
reset role;
select test.set_price('BTC', 7700000);
select test.as_user('00000000-0000-0000-0000-000000000071');
select public.place_order((select id from public.instruments where symbol = 'BTC'), 'sell',
  (select quantity / 2 from public.holdings), null);
select public.take_loan(500, 5, 'lump');
reset role;
select test.run(1);
select test.as_user('00000000-0000-0000-0000-000000000071');
do $$
declare
  r   jsonb := public.my_season_report();
  btc jsonb := r -> 'coins' -> 0;
  o1  public.orders := (select o from public.orders o order by id limit 1);
  o2  public.orders := (select o from public.orders o order by id desc limit 1);
  v_held numeric := (select quantity * 7700000 from public.holdings);
begin
  assert (r ->> 'start')::numeric = 1000, 'start';
  assert (r ->> 'final')::boolean = false, 'live season';
  assert (r ->> 'net_worth')::numeric = (select net_worth from public.my_summary()), 'net worth';
  assert (r ->> 'fees')::numeric = o1.fee + o2.fee, format('fees %s', r ->> 'fees');
  assert (r ->> 'interest')::numeric = 2.00, format('one day at 0.4%% on 500: %s', r ->> 'interest');
  -- Market result = what the trades and open holdings did, before fees
  assert (r ->> 'market_result')::numeric = round(o2.gross - o1.gross + v_held, 2),
    format('market %s vs %s', r ->> 'market_result', round(o2.gross - o1.gross + v_held, 2));
  assert btc ->> 'symbol' = 'BTC' and (btc ->> 'trades')::int = 2, 'coin row';
  assert (btc ->> 'realised')::numeric = o2.gross - o2.fee - round((o1.gross + o1.fee) / 2, 2),
    format('realised %s', btc ->> 'realised');
  assert jsonb_array_length(r -> 'loans') = 1 and (r -> 'loans' -> 0 ->> 'penalty')::numeric = 0, 'loan, no penalty';
end $$;

-- 2. Another player's season cannot be read; a season without an account returns null
do $$ begin
  assert public.my_season_report(-1) is null, 'no account, no report';
  assert (select count(*) from public.my_seasons()) = 1, 'own seasons only';
end $$;
reset role;

-- 3. Penalty interest is the part above the normal rate (Hema's short loan went late in test 3)
do $$
declare
  v_uid uuid := '00000000-0000-0000-0000-000000000011';
  v_season int := (select season_id from public.accounts where user_id = v_uid);
  r jsonb;
  v_expected numeric := (select sum(la.interest - round(la.interest * l.daily_rate / la.rate, 2))
                         from public.loan_accruals la join public.loans l on l.id = la.loan_id
                         join public.accounts a on a.id = l.account_id
                         where a.user_id = v_uid and la.rate > l.daily_rate);
begin
  perform test.as_user(v_uid);
  r := public.my_season_report(v_season);
  reset role;
  assert v_expected > 0, 'test setup has penalty days';
  assert (r ->> 'penalty_interest')::numeric = v_expected, format('penalty %s vs %s', r ->> 'penalty_interest', v_expected);
  assert (r ->> 'final')::boolean, 'closed season uses the stored result';
end $$;

-- 4. Trust changes are logged with a reason
select test.new_player('00000000-0000-0000-0000-000000000072', 'Jai');
select test.as_user('00000000-0000-0000-0000-000000000072');
select public.take_loan(300, 1, 'lump');
select public.repay_loan((select max(id) from public.loans));
do $$
declare c jsonb := public.my_credit();
begin
  assert (c ->> 'trust_level')::int = 2, 'trust up';
  assert c -> 'events' -> 0 ->> 'reason' = 'repaid' and (c -> 'events' -> 0 ->> 'new')::int = 2, format('event %s', c -> 'events');
  assert (c -> 'record' ->> 'repaid_clean')::int = 1, 'clean repayment counted';
  assert jsonb_array_length(c -> 'debt_series') = 3, format('debt points %s', c -> 'debt_series');
  assert (c -> 'debt_series' -> -1 ->> 'debt')::numeric = 0, 'debt back to zero';
  assert (select count(*) from public.trust_events) = 1, 'own trust events only';
end $$;
select test.expect_error($$insert into public.trust_events (user_id, old_level, new_level, reason)
  values (auth.uid(), 1, 10, 'repaid')$$, '%permission denied%');
reset role;

do $$ begin
  assert exists (select 1 from public.trust_events e join public.profiles p on p.id = e.user_id
                 where p.display_name = 'Jai' and e.reason = 'repaid'), 'logged';
end $$;
select test.ledger_ok();
