-- Phase 1 tests: signup rules, season credit, trading, ledger, privileges.
\set ON_ERROR_STOP 1

create schema if not exists test;
grant usage on schema test to anon, authenticated, service_role;

create or replace function test.expect_error(p_sql text, p_like text) returns void
language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm not ilike p_like then
      raise exception 'expected error like "%" from [%], got "%"', p_like, p_sql, sqlerrm;
    end if;
    return;
  end;
  raise exception 'expected error like "%" but [%] succeeded', p_like, p_sql;
end $$;
grant execute on function test.expect_error(text, text) to anon, authenticated, service_role;

create or replace function test.as_user(p_uid uuid) returns void language sql as $$
  select set_config('request.jwt.claim.sub', p_uid::text, false),
         set_config('role', 'authenticated', false);
$$;

create or replace function test.set_price(p_symbol text, p_price numeric, p_age interval default '0'::interval)
returns void language sql as $$
  insert into public.prices (instrument_id, price_inr, source, fetched_at)
  select id, p_price, 'test', now() - p_age from public.instruments where symbol = p_symbol;
$$;

create or replace function test.ledger_ok() returns void language plpgsql as $$
declare
  v_bad int;
begin
  select count(*) into v_bad from public.accounts a
  where a.cash <> coalesce((select sum(amount) from public.ledger_entries l where l.account_id = a.id and l.kind = 'cash'), 0)
     or a.debt <> coalesce((select sum(amount) from public.ledger_entries l where l.account_id = a.id and l.kind = 'debt'), 0);
  if v_bad > 0 then
    raise exception 'ledger mismatch on % account(s)', v_bad;
  end if;
end $$;

-- 1. Signup requires 18+ confirmation and a display name
select test.expect_error($$insert into auth.users (id, email, raw_user_meta_data)
  values ('00000000-0000-0000-0000-0000000000a0', 'kid@x.in', '{"display_name":"Kid"}')$$, '%18 or older%');
select test.expect_error($$insert into auth.users (id, email, raw_user_meta_data)
  values ('00000000-0000-0000-0000-0000000000a0', 'noname@x.in', '{"adult_confirmed":true,"display_name":"x"}')$$, '%Display name%');

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'asha@x.in', '{"display_name":"Asha","adult_confirmed":true}'),
  ('00000000-0000-0000-0000-00000000000b', 'ravi@x.in', '{"display_name":"Ravi","adult_confirmed":true}');
do $$ begin
  assert (select count(*) from public.profiles) = 2, 'profiles created';
  assert (select trust_level from public.profiles where display_name = 'Asha') = 1, 'trust starts at 1';
end $$;

-- 2. Email must be verified before an account is opened
select test.as_user('00000000-0000-0000-0000-00000000000a');
select test.expect_error('select public.ensure_account()', '%Verify your email%');
reset role;
update auth.users set email_confirmed_at = now();

-- 3. ₹1,000 credited once per season
select test.as_user('00000000-0000-0000-0000-00000000000a');
select public.ensure_account();
select public.ensure_account();
do $$ begin
  assert (select cash from public.accounts) = 1000, 'starting cash 1000';
  assert (select count(*) from public.ledger_entries where type = 'season_credit') = 1, 'credit once';
end $$;
reset role;
select test.as_user('00000000-0000-0000-0000-00000000000b');
select public.ensure_account();
reset role;

-- 4. No price / stale price refuses orders
select test.as_user('00000000-0000-0000-0000-00000000000a');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', 0.001)$$, '%stale%');
reset role;
select test.set_price('BTC', 5000000, '10 minutes');
select test.as_user('00000000-0000-0000-0000-00000000000a');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', 0.0001)$$, '%stale%');
reset role;

-- 5. Buy by value: ₹500 of BTC at ₹50,00,000 -> 0.0001 BTC, fee 0.50
select test.set_price('BTC', 5000000);
select test.as_user('00000000-0000-0000-0000-00000000000a');
select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', null, 500);
do $$ begin
  assert (select cash from public.accounts) = 499.50, format('cash after buy %s', (select cash from public.accounts));
  assert (select quantity from public.holdings) = 0.0001, 'holding qty';
  assert (select cost_basis from public.holdings) = 500.50, 'cost basis incl fee';
  assert (select fee from public.orders) = 0.50, 'fee 0.1%';
end $$;

-- 6. Cannot overspend or oversell; bad input rejected
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', null, 600)$$, '%Not enough game cash%');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'sell', 0.0002)$$, '%Not enough BTC%');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', -1)$$, '%greater than zero%');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'short', 0.0001)$$, '%buy or sell%');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', 0.0000001)$$, '%Minimum order%');
reset role;

-- 7. Sell half at a higher price, then the rest
select test.set_price('BTC', 6000000);
select test.as_user('00000000-0000-0000-0000-00000000000a');
select public.place_order((select id from public.instruments where symbol='BTC'), 'sell', 0.00005);
do $$ begin
  -- +300.00 gross, -0.30 fee
  assert (select cash from public.accounts) = 799.20, format('cash after sell %s', (select cash from public.accounts));
  assert (select cost_basis from public.holdings) = 250.25, 'cost basis halves';
end $$;
select public.place_order((select id from public.instruments where symbol='BTC'), 'sell', 0.00005);
do $$ begin
  assert (select cash from public.accounts) = 1098.90, format('cash after sell all %s', (select cash from public.accounts));
  assert (select count(*) from public.holdings) = 0, 'holding removed';
end $$;
reset role;

-- 8. Paused instrument refuses orders
update public.instruments set trading_enabled = false where symbol = 'BTC';
select test.as_user('00000000-0000-0000-0000-00000000000a');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol='BTC'), 'buy', 0.0001)$$, '%paused%');
reset role;
update public.instruments set trading_enabled = true where symbol = 'BTC';

-- 9. Players cannot write balances or call internal / job functions
select test.as_user('00000000-0000-0000-0000-00000000000a');
select test.expect_error($$update public.accounts set cash = 99999$$, '%permission denied%');
select test.expect_error($$insert into public.ledger_entries (account_id, kind, type, amount) select id, 'cash', 'gift', 1 from public.accounts$$, '%permission denied%');
select test.expect_error($$insert into public.prices (instrument_id, price_inr, source) values (1, 1, 'me')$$, '%permission denied%');
select test.expect_error($$insert into public.holdings (account_id, instrument_id, quantity) select id, 1, 100 from public.accounts$$, '%permission denied%');
select test.expect_error($$select public._post_ledger((select id from public.accounts), 'cash', 'gift', 100)$$, '%permission denied%');
select test.expect_error($$select public._execute_trade((select id from public.accounts), 1, 'buy', 1)$$, '%permission denied%');
select test.expect_error($$select public.record_prices('me', '[{"provider_id":"bitcoin","price_inr":1}]')$$, '%permission denied%');
select test.expect_error($$select public._ensure_current_season()$$, '%permission denied%');
reset role;
set role anon;
select test.expect_error($$select public.place_order(1, 'buy', 1)$$, '%permission denied%');
select test.expect_error($$select public.ensure_account()$$, '%permission denied%');
reset role;

-- 10. Row-level security: Ravi sees only his own rows
select test.as_user('00000000-0000-0000-0000-00000000000b');
do $$ begin
  assert (select count(*) from public.accounts) = 1, 'one own account';
  assert (select count(*) from public.orders) = 0, 'no foreign orders';
  assert (select count(*) from public.ledger_entries) = 1, 'own ledger only';
  assert (select count(*) from public.profiles) = 1, 'own profile only';
  assert (select count(*) from public.prices) > 0, 'prices are public';
end $$;
reset role;

-- 11. Job role can record prices
set role service_role;
select public.record_prices('coingecko', '[{"provider_id":"ethereum","price_inr":250000.5,"source_time":"2026-12-06T10:00:00Z"},{"provider_id":"nope","price_inr":1}]');
reset role;
do $$ begin
  assert (select count(*) from public.prices where source = 'coingecko') = 1, 'unknown ids ignored';
end $$;

-- 12. Ledger is append-only, even for the job role and the owner
set role service_role;
select test.expect_error($$update public.ledger_entries set amount = 1$$, '%permission denied%');
select test.expect_error($$delete from public.ledger_entries$$, '%permission denied%');
reset role;
select test.expect_error($$update public.ledger_entries set amount = 1$$, '%append-only%');
select test.expect_error($$delete from public.ledger_entries$$, '%append-only%');

-- 13. Balances equal the sum of their ledger entries
select test.ledger_ok();
