-- Phase 6 tests: the simulated market (ticks, gap filling, candles, feeds, trading on it).
\set ON_ERROR_STOP 1

update public.game_settings set value = 1 where key = 'market_sim';
-- Earlier suites stored fixed test prices; from here on the simulator is the only source.
delete from public.prices where source <> 'sim';

-- Pretends an instrument (or all, when null) has had no visitors for p_gap.
create or replace function test.idle(p_symbol text, p_gap interval) returns void language sql as $$
  update public.market_state m set t = date_trunc('second', now()) - p_gap
  from public.instruments i
  where i.id = m.instrument_id and (p_symbol is null or i.symbol = p_symbol);
  delete from public.prices p using public.instruments i
  where i.id = p.instrument_id and (p_symbol is null or i.symbol = p_symbol)
    and p.fetched_at > date_trunc('second', now()) - p_gap;
  delete from public.candles c using public.instruments i
  where i.id = c.instrument_id and (p_symbol is null or i.symbol = p_symbol)
    and c.bucket > date_trunc('minute', now() - p_gap);
$$;

-- 1. A 3-hour idle gap is filled as minute candles plus at most a few minutes of ticks
select test.idle('ETH', interval '3 hours 10 seconds');
do $$
declare
  v_eth int := (select id from public.instruments where symbol = 'ETH');
  v_written int;
  v_ticks int;
  v_minutes int;
begin
  v_written := public._advance_market();
  assert v_written > 0, 'ticks written';
  assert public._advance_market() = 0, 'second call in the same transaction is a no-op';
  select count(*) into v_ticks from public.prices where instrument_id = v_eth and source = 'sim';
  assert v_ticks between 60 and 300, format('per-second ticks capped, got %s', v_ticks);
  select count(distinct bucket) into v_minutes from public.candles
  where instrument_id = v_eth and bucket >= date_trunc('minute', now() - interval '3 hours');
  assert v_minutes >= 180, format('no missing minutes, got %s', v_minutes);
  assert (select t from public.market_state where instrument_id = v_eth) = date_trunc('second', now()), 'caught up';
  assert (select price from public.market_state where instrument_id = v_eth)
       = (select price_inr from public.prices where instrument_id = v_eth and source = 'sim' order by fetched_at desc limit 1),
       'state matches latest tick';
  assert not exists (select 1 from public.candles
                     where high < greatest(open, close) or low > least(open, close) or low <= 0),
       'candles are well-formed';
  assert (select price / anchor from public.market_state where instrument_id = v_eth) between 0.5 and 2,
       'price stays in a sane range';
end $$;

-- 2. A very long gap is capped at 35 days of candles and still catches up
select test.idle('BTC', interval '40 days');
select public._advance_market();
do $$ begin
  assert (select t from public.market_state m join public.instruments i on i.id = m.instrument_id
          where i.symbol = 'BTC') >= now() - interval '5 seconds', 'BTC caught up after 40 days';
end $$;
select public.run_price_prune();
do $$ begin
  assert not exists (select 1 from public.candles where bucket < now() - interval '35 days'), 'old candles pruned';
end $$;

-- 3. Orders on an idle market fill at a freshly simulated price, not a stale one
select test.new_player('00000000-0000-0000-0000-0000000000b1', 'Isha');
select test.idle('SOL', interval '1 day');
select test.as_user('00000000-0000-0000-0000-0000000000b1');
select public.place_order((select id from public.instruments where symbol = 'SOL'), 'buy', null, 100);
reset role;
do $$
declare o public.orders;
begin
  select * into o from public.orders where account_id = (test.acc('00000000-0000-0000-0000-0000000000b1')).id;
  assert o.price_time >= now() - interval '5 seconds', format('filled at a fresh tick (%s)', o.price_time);
  assert o.price = (select price from public.market_state where instrument_id = o.instrument_id), 'fill = latest tick';
  assert o.gross between 99 and 100, format('bought about ₹100 (%s)', o.gross);
end $$;

-- 4. Jobs move the market before reading prices
select test.idle(null, interval '2 hours');
set role service_role;
select public.run_liquidations();
reset role;
do $$ begin
  assert not exists (select 1 from public.market_state where t < now() - interval '5 seconds'), 'job advanced market';
end $$;

-- 5. Player reads: live feed, market list, chart candles
select test.as_user('00000000-0000-0000-0000-0000000000b1');
do $$
declare n int;
begin
  assert (select count(*) from public.market_feed()) = 8, 'latest tick per instrument';
  assert (select count(*) from public.market_feed(now() - interval '1 minute')) >= 8, 'recent ticks';
  select count(*) into n from public.market_overview() where open_24h is not null and cardinality(spark) >= 40;
  assert n = 8, format('overview rows with 24h data: %s', n);
  assert (select count(*) from public.market_candles(1, 1, 120)) >= 1, 'live ticks';
  assert (select count(*) from public.market_candles(1, 86400, 30)) >= 20, 'daily candles';
end $$;

-- 6. Players cannot touch the simulator or its tables
select test.expect_error($$select public._advance_market()$$, '%permission denied%');
select test.expect_error($$select * from public.market_state$$, '%permission denied%');
select test.expect_error($$insert into public.candles values (1, now(), 1, 1, 1, 1)$$, '%permission denied%');
select test.expect_error($$select public._place_order_at_latest(1, 'buy', 1, null)$$, '%permission denied%');
select test.expect_error($$select public._execute_trade_at_latest((select id from public.accounts limit 1), 1, 'buy', 1, 'player')$$, '%permission denied%');
select test.expect_error($$select public._run_daily_bank_at_latest(null)$$, '%permission denied%');
reset role;

select test.ledger_ok();
-- Freeze again so the race test sees fixed prices.
update public.game_settings set value = 0 where key = 'market_sim';
