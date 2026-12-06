-- Phase 2b tests: limit and stop orders.
\set ON_ERROR_STOP 1

update public.game_settings set value = 0 where key = 'market_sim';
select test.set_price('BTC', 7000000);
select test.set_price('ETH', 250000);

create or replace function test.btc() returns int language sql as $$
  select id from public.instruments where symbol = 'BTC'
$$;
create or replace function test.po(p_id bigint) returns public.pending_orders language sql as $$
  select * from public.pending_orders where id = p_id
$$;

select test.new_player('00000000-0000-0000-0000-000000000081', 'Kiran');
select test.as_user('00000000-0000-0000-0000-000000000081');

-- 1. Triggers must sit on the right side of the current price
select test.expect_error($$select public.place_pending_order(test.btc(), 'buy', 'limit', 7100000, null, 500)$$, '%buy limit must be below%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'buy', 'stop', 6900000, null, 500)$$, '%buy stop must be above%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'sell', 'stop', 7100000, 0.0001)$$, '%stop-loss must be below%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'sell', 'limit', 6900000, 0.0001)$$, '%sell limit must be above%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'sell', 'limit', 7100000, 0.0001)$$, '%Not enough BTC%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'buy', 'limit', 6900000, null, 5000)$$, '%Not enough game cash%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'buy', 'limit', 6900000, null, 0.5)$$, '%Minimum order%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'buy', 'limit', 6900000, 0.001, 500)$$, '%either a quantity or an amount%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'sell', 'limit', 7100000, null, 500)$$, '%by quantity%');
select test.expect_error($$select public.place_pending_order(test.btc(), 'buy', 'market', 6900000, null, 500)$$, '%limit or stop%');
select test.expect_error($$select public._match_orders()$$, '%permission denied%');
select test.expect_error($$insert into public.pending_orders (account_id, instrument_id, side, order_type, trigger_price,
  value_inr, checked_through, expires_at) select id, 1, 'buy', 'limit', 1, 1, now(), now() from public.accounts$$, '%permission denied%');

-- 2. A buy limit waits, then fills at its limit when a candle dips through it
select public.place_pending_order(test.btc(), 'buy', 'limit', 6900000, null, 500);
reset role;
select test.set_price('BTC', 6950000);
select public._match_orders();
do $$ begin
  assert (select status from public.pending_orders order by id desc limit 1) = 'open', 'not reached yet';
end $$;
insert into public.candles (instrument_id, bucket, open, high, low, close)
values (test.btc(), date_trunc('minute', now()) + interval '2 minutes', 6960000, 6970000, 6850000, 6955000);
select public._match_orders();
do $$
declare
  po public.pending_orders := (select p from public.pending_orders p order by id desc limit 1);
  o  public.orders := (select o from public.orders o where o.id = po.order_id);
begin
  assert po.status = 'filled', format('filled? %s %s', po.status, po.note);
  assert o.price = 6900000 and o.order_type = 'limit' and o.side = 'buy', format('fill %s %s', o.price, o.order_type);
  assert o.quantity = trunc(500 / 6900000.0, 8) and o.gross = round(o.quantity * 6900000, 2), 'units from amount';
  assert o.price_time = date_trunc('minute', now()) + interval '2 minutes', 'fill time is when it was reached';
  assert (select message from public.notices n where n.account_id = po.account_id order by id desc limit 1)
         like 'Limit buy BTC at ₹6900000 filled%', 'notice';
end $$;
delete from public.candles where bucket > now();
select test.ledger_ok();

-- 3. A stop-loss that the price jumps over fills at the first price past it
select test.set_price('BTC', 7000000);
select test.as_user('00000000-0000-0000-0000-000000000081');
select public.place_pending_order(test.btc(), 'sell', 'stop', 6500000, (select quantity from public.holdings));
reset role;
select test.set_price('BTC', 6300000);
select public._match_orders();
do $$
declare
  po public.pending_orders := (select p from public.pending_orders p order by id desc limit 1);
  o  public.orders := (select o from public.orders o where o.id = po.order_id);
begin
  assert po.status = 'filled', format('stop filled? %s %s', po.status, po.note);
  assert o.price = 6300000 and o.order_type = 'stop' and o.side = 'sell', format('gap fill %s', o.price);
  assert not exists (select 1 from public.holdings h where h.account_id = po.account_id), 'all sold';
end $$;
select test.ledger_ok();

-- 4. Cancel: only open orders, only your own
select test.set_price('BTC', 7000000);
select test.as_user('00000000-0000-0000-0000-000000000081');
select public.place_pending_order(test.btc(), 'buy', 'stop', 7200000, null, 300);
select public.cancel_pending_order((select max(id) from public.pending_orders));
select test.expect_error($$select public.cancel_pending_order((select max(id) from public.pending_orders))$$, '%no longer open%');
select public.place_pending_order(test.btc(), 'buy', 'limit', 6000000, null, 300);
reset role;
select test.new_player('00000000-0000-0000-0000-000000000082', 'Lata');
select test.as_user('00000000-0000-0000-0000-000000000082');
select test.expect_error($$select public.cancel_pending_order((select max(id) from public.pending_orders po
  where po.account_id = (test.acc('00000000-0000-0000-0000-000000000081')).id))$$, '%no longer open%');
do $$ begin
  assert (select count(*) from public.pending_orders) = 0, 'cannot see other players orders';
end $$;
reset role;

-- 5. An order that cannot fill any more is cancelled with the reason; old orders expire
update public.accounts set cash = 10 where id = (test.acc('00000000-0000-0000-0000-000000000081')).id;
select test.set_price('BTC', 5900000);
select public._match_orders();
do $$
declare po public.pending_orders := (select p from public.pending_orders p order by id desc limit 1);
begin
  assert po.status = 'cancelled' and po.note like 'Not enough game cash%', format('%s %s', po.status, po.note);
end $$;
update public.accounts set cash = (select sum(amount) from public.ledger_entries l
  where l.account_id = accounts.id and l.kind = 'cash')
where id = (test.acc('00000000-0000-0000-0000-000000000081')).id;

select test.set_price('BTC', 7000000);
select test.as_user('00000000-0000-0000-0000-000000000081');
select public.place_pending_order(test.btc(), 'buy', 'limit', 6000000, null, 300);
reset role;
update public.pending_orders set expires_at = now() - interval '1 second' where status = 'open';
select public._match_orders();
do $$ begin
  assert (select status from public.pending_orders order by id desc limit 1) = 'expired', 'expired';
end $$;

-- 6. Paused instrument and ended season cancel resting orders
select test.set_price('ETH', 250000);
select test.as_user('00000000-0000-0000-0000-000000000081');
select public.place_pending_order(test.btc(), 'buy', 'limit', 6000000, null, 300);
reset role;
select test.as_user('00000000-0000-0000-0000-000000000082');
select public.place_order((select id from public.instruments where symbol = 'ETH'), 'buy', null, 400);
select public.place_pending_order((select id from public.instruments where symbol = 'ETH'), 'sell', 'limit', 260000,
  (select quantity from public.holdings));
reset role;
update public.instruments set trading_enabled = false where symbol = 'BTC';
select test.set_price('BTC', 5000000);
update public.accounts set status = 'bankrupt' where id = (test.acc('00000000-0000-0000-0000-000000000082')).id;
select public._match_orders();
update public.instruments set trading_enabled = true where symbol = 'BTC';
update public.accounts set status = 'active' where id = (test.acc('00000000-0000-0000-0000-000000000082')).id;
do $$ begin
  assert (select note from public.pending_orders po join public.accounts a on a.id = po.account_id
          where a.user_id = '00000000-0000-0000-0000-000000000081' order by po.id desc limit 1) like 'Trading in BTC is paused%', 'paused';
  assert (select note from public.pending_orders po join public.accounts a on a.id = po.account_id
          where a.user_id = '00000000-0000-0000-0000-000000000082' order by po.id desc limit 1) = 'Season ended', 'season ended';
  assert not exists (select 1 from public.pending_orders where status = 'open'), 'nothing left open';
end $$;

-- 7. Open-order cap; market orders are recorded as market
select test.set_price('BTC', 7000000);
update public.game_settings set value = 2 where key = 'max_open_orders';
select test.as_user('00000000-0000-0000-0000-000000000081');
select public.place_pending_order(test.btc(), 'buy', 'limit', 6000000, null, 100);
select public.place_pending_order(test.btc(), 'buy', 'limit', 6000000, null, 100);
select test.expect_error($$select public.place_pending_order(test.btc(), 'buy', 'limit', 6000000, null, 100)$$, '%at most 2 open orders%');
select public.place_order(test.btc(), 'buy', null, 100);
do $$ begin
  assert (select order_type from public.orders order by id desc limit 1) = 'market', 'market order type';
end $$;
reset role;
update public.game_settings set value = 10 where key = 'max_open_orders';

-- 8. my_state runs the matcher, so a page load shows fills
select test.set_price('BTC', 5500000);
select test.as_user('00000000-0000-0000-0000-000000000081');
do $$
declare s jsonb := public.my_state();
begin
  assert (select count(*) from public.pending_orders where status = 'filled' and order_type = 'limit'
          and trigger_price = 6000000) = 2, 'both filled on page load';
  assert jsonb_array_length(s -> 'holdings') = 1, 'holding shows in state';
end $$;
reset role;
select test.ledger_ok();
