-- Phase 2 tests: net worth and price history. Continues from test_1 state.
\set ON_ERROR_STOP 1

select test.set_price('BTC', 6000000);
select test.as_user('00000000-0000-0000-0000-00000000000a');
select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', null, 500);
do $$
declare s record;
begin
  select * into s from public.my_summary();
  assert s.cash = 598.42, format('cash %s', s.cash);
  assert s.holdings_value = 499.98, format('holdings %s', s.holdings_value);
  assert s.net_worth = 1098.40, format('net worth %s', s.net_worth);
end $$;
reset role;

select test.set_price('BTC', 7000000);
select test.as_user('00000000-0000-0000-0000-00000000000a');
do $$
declare s record;
begin
  select * into s from public.my_summary();
  assert s.holdings_value = 583.31, format('holdings %s', s.holdings_value);
  assert s.net_worth = 1181.73, format('net worth %s', s.net_worth);
  assert (select count(*) from public.price_history((select id from public.instruments where symbol='BTC'), 24)) >= 1, 'history';
end $$;
select test.expect_error($$select public._net_worth((select id from public.accounts))$$, '%permission denied%');
reset role;

-- Anonymous visitors can read prices and history but not summaries
set role anon;
select count(*) from public.price_history(1, 24);
select test.expect_error($$select * from public.my_summary()$$, '%permission denied%');
reset role;

select test.ledger_ok();
