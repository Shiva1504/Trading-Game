-- Phase 2d tests: leveraged long positions.
\set ON_ERROR_STOP 1

update public.game_settings set value = 0 where key = 'market_sim';
select test.set_price('BTC', 7000000);
select test.set_price('ETH', 250000);

create or replace function test.pos(p_uid uuid) returns public.positions language sql as $$
  select p.* from public.positions p join public.accounts a on a.id = p.account_id
  where a.user_id = p_uid order by p.id desc limit 1
$$;

select test.new_player('00000000-0000-0000-0000-0000000000c1', 'Rohan');
select test.as_user('00000000-0000-0000-0000-0000000000c1');

-- 1. Limits
select test.expect_error($$select public.open_position(test.btc(), 300, 1)$$, '%between 2x and 5x%');
select test.expect_error($$select public.open_position(test.btc(), 300, 6)$$, '%between 2x and 5x%');
select test.expect_error($$select public.open_position(test.btc(), 5, 3)$$, '%Smallest margin%');
select test.expect_error($$select public.open_position(test.btc(), 1000, 3)$$, '%Not enough game cash%');
select test.expect_error($$select public._close_position(1, 1, now(), 'player')$$, '%permission denied%');
select test.expect_error($$select public._check_positions()$$, '%permission denied%');

-- 2. Open 3x with ₹300: three times the exposure, liquidation at a third below entry
select public.open_position(test.btc(), 300, 3);
do $$
declare
  p public.positions := test.pos('00000000-0000-0000-0000-0000000000c1');
  s_cash numeric := (select cash from public.my_summary());
  s_nw   numeric := (select net_worth from public.my_summary());
begin
  assert p.quantity = trunc(900 / 7000000.0, 8) and p.entry_price = 7000000, format('size %s', p.quantity);
  assert p.liq_price = round(7000000 * (1 - 1.0 / 3), 8), format('liq %s', p.liq_price);
  assert p.open_fee = round(p.quantity * 7000000 * 0.001, 2), 'fee on the full size';
  assert s_cash = 1000 - 300 - p.open_fee, format('cash %s', s_cash);
  assert s_nw = 1000 - p.open_fee, format('net worth counts the margin %s', s_nw);
  assert jsonb_array_length(public.my_state() -> 'positions') = 1, 'state lists it';
end $$;
reset role;

-- 3. Price up 10%: the margin gains ~30%; closing returns margin + profit - fee
select test.set_price('BTC', 7700000);
select test.as_user('00000000-0000-0000-0000-0000000000c1');
do $$
declare
  p  public.positions := test.pos('00000000-0000-0000-0000-0000000000c1');
  c0 numeric := (select cash from public.accounts);
  nw numeric := (select net_worth from public.my_summary());
begin
  assert nw = c0 + 300 + round(p.quantity * 700000, 2), format('live equity in net worth %s', nw);
  p := public.close_position(p.id);
  assert p.status = 'closed' and p.close_reason = 'player' and p.exit_price = 7700000, 'closed';
  assert p.pnl = round(p.quantity * 700000, 2), format('pnl %s', p.pnl);
  assert p.returned = 300 + p.pnl - p.close_fee, 'returned';
  assert (select cash from public.accounts) = c0 + 300 + p.pnl - p.close_fee, 'cash back';
end $$;
select test.expect_error($$select public.close_position((test.pos('00000000-0000-0000-0000-0000000000c1')).id)$$, '%no longer open%');
reset role;
select test.ledger_ok();

-- 4. 5x: a 20% fall wipes out the margin. A jump past the level fills at the jump price,
--    and the player loses only the margin.
select test.as_user('00000000-0000-0000-0000-0000000000c1');
select public.open_position(test.btc(), 200, 5);
reset role;
select test.set_price('BTC', 6500000);
select public._match_orders();
do $$ begin
  assert (test.pos('00000000-0000-0000-0000-0000000000c1')).status = 'open', 'not there yet (liq 6,160,000)';
end $$;
select test.set_price('BTC', 6000000);
do $$
declare
  c0 numeric := (test.acc('00000000-0000-0000-0000-0000000000c1')).cash;
  p  public.positions;
begin
  perform public._match_orders();
  p := test.pos('00000000-0000-0000-0000-0000000000c1');
  assert p.status = 'liquidated' and p.close_reason = 'liquidation', format('liquidated? %s', p.status);
  assert p.exit_price = 6000000 and p.pnl < -200, format('gap fill %s pnl %s', p.exit_price, p.pnl);
  assert p.returned = 0 and p.close_fee = 0, 'nothing back, no more than the margin lost';
  assert (test.acc('00000000-0000-0000-0000-0000000000c1')).cash = c0, 'cash untouched';
  assert (select message from public.notices n where n.account_id = p.account_id order by id desc limit 1)
         like 'Your 5x BTC position was closed automatically%', 'notice';
end $$;
select test.ledger_ok();

-- 5. Closing after the price already passed the level (before the matcher saw it) is a liquidation
select test.set_price('BTC', 7000000);
select test.as_user('00000000-0000-0000-0000-0000000000c1');
select public.open_position(test.btc(), 100, 2);
reset role;
insert into public.candles (instrument_id, bucket, open, high, low, close)
values (test.btc(), date_trunc('minute', now()) + interval '2 minutes', 6900000, 6950000, 3400000, 6800000);
select test.set_price('BTC', 6800000);
update public.prices set fetched_at = date_trunc('minute', now()) + interval '4 minutes'
where id = (select max(id) from public.prices);
select test.as_user('00000000-0000-0000-0000-0000000000c1');
do $$
declare p public.positions := public.close_position((test.pos('00000000-0000-0000-0000-0000000000c1')).id);
begin
  assert p.status = 'liquidated' and p.exit_price = 3500000, format('liquidated at its level %s %s', p.status, p.exit_price);
  assert p.returned = 0, format('returned %s', p.returned);
end $$;
reset role;
delete from public.candles where bucket > now();
delete from public.prices where fetched_at > now();
select test.ledger_ok();

-- 6. The bank closes positions when coins alone cannot cover an overdue payment
select test.set_price('BTC', 7000000);
select test.as_user('00000000-0000-0000-0000-0000000000c1');
select public.open_position(test.btc(), 300, 2);
reset role;
do $$
declare
  a  public.accounts := test.acc('00000000-0000-0000-0000-0000000000c1');
  got numeric;
begin
  got := public._raise_cash(a.id, a.cash + 100);
  assert got >= a.cash + 100, format('raised %s', got);
  assert (test.pos('00000000-0000-0000-0000-0000000000c1')).close_reason = 'bank', 'closed by the bank';
end $$;
select test.ledger_ok();

-- 7. Positions close when the season is over for the account
select test.as_user('00000000-0000-0000-0000-0000000000c1');
select public.open_position(test.btc(), 100, 2);
reset role;
update public.accounts set status = 'bankrupt' where id = (test.acc('00000000-0000-0000-0000-0000000000c1')).id;
select public._match_orders();
update public.accounts set status = 'active' where id = (test.acc('00000000-0000-0000-0000-0000000000c1')).id;
do $$ begin
  assert (test.pos('00000000-0000-0000-0000-0000000000c1')).close_reason = 'season_end', 'closed at season end';
end $$;

-- 8. Privacy, the cap on open positions, and the season report still adds up
select test.new_player('00000000-0000-0000-0000-0000000000c2', 'Sana');
select test.as_user('00000000-0000-0000-0000-0000000000c2');
do $$ begin
  assert (select count(*) from public.positions) = 0, 'cannot see other positions';
end $$;
select test.expect_error($$select public.close_position((select max(id) from public.positions))$$, '%no longer open%');
reset role;
update public.game_settings set value = 1 where key = 'max_open_positions';
select test.as_user('00000000-0000-0000-0000-0000000000c2');
select public.open_position(test.btc(), 50, 2);
select test.expect_error($$select public.open_position(test.btc(), 50, 2)$$, '%at most 1 open%');
reset role;
update public.game_settings set value = 5 where key = 'max_open_positions';

select test.as_user('00000000-0000-0000-0000-0000000000c1');
do $$
declare r jsonb := public.my_season_report();
begin
  assert (r ->> 'fees')::numeric = (select -sum(amount) from public.ledger_entries where type = 'fee'), 'position fees counted';
  assert (r ->> 'net_worth')::numeric = (r ->> 'start')::numeric + (r ->> 'market_result')::numeric
         - (r ->> 'fees')::numeric - (r ->> 'interest')::numeric, 'parts add up';
end $$;
reset role;
select test.ledger_ok();

-- 9. Season rollover closes positions and cancels orders before measuring net worth
select test.set_price('BTC', 7000000);
select test.new_player('00000000-0000-0000-0000-0000000000c3', 'Tara');
select test.as_user('00000000-0000-0000-0000-0000000000c3');
select public.open_position(test.btc(), 200, 2);
select public.place_pending_order(test.btc(), 'buy', 'limit', 6000000, null, 100);
reset role;
create temp table tara_before as
  select a.id as account_id, a.season_id, public._net_worth(a.id) as nw
  from public.accounts a where a.user_id = '00000000-0000-0000-0000-0000000000c3';
update public.seasons
set starts_at = starts_at - interval '2 months', ends_at = now() - interval '1 second'
where id = public.current_season_id();
set role service_role;
select public.run_season_rollover();
reset role;
do $$
declare
  b  tara_before := (select t from tara_before t);
  p  public.positions := test.pos('00000000-0000-0000-0000-0000000000c3');
begin
  assert p.status = 'closed' and p.close_reason = 'season_end', format('position %s %s', p.status, p.close_reason);
  assert (select status from public.pending_orders where account_id = b.account_id) = 'cancelled', 'order cancelled';
  assert (select net_worth from public.season_results where account_id = b.account_id) = b.nw - p.close_fee,
    format('final %s vs %s - %s', (select net_worth from public.season_results where account_id = b.account_id), b.nw, p.close_fee);
  assert public.current_season_id() <> b.season_id, 'new season open';
end $$;
select test.ledger_ok();

-- 10. Deleting an account removes its orders, resting orders and positions
create temp table gone as
  select a.id from public.accounts a
  where a.user_id in ('00000000-0000-0000-0000-000000000081', '00000000-0000-0000-0000-0000000000c1');
do $$ begin
  assert (select count(*) from public.pending_orders where account_id in (select id from gone)) > 0, 'has resting orders';
  assert (select count(*) from public.positions where account_id in (select id from gone)) > 0, 'has positions';
end $$;
select test.as_user('00000000-0000-0000-0000-000000000081');
select public.delete_my_account();
reset role;
select test.as_user('00000000-0000-0000-0000-0000000000c1');
select public.delete_my_account();
reset role;
do $$ begin
  assert not exists (select 1 from public.accounts where id in (select id from gone)), 'accounts gone';
  assert not exists (select 1 from public.orders where account_id in (select id from gone)), 'orders gone';
  assert not exists (select 1 from public.pending_orders where account_id in (select id from gone)), 'resting orders gone';
  assert not exists (select 1 from public.positions where account_id in (select id from gone)), 'positions gone';
  assert not exists (select 1 from public.ledger_entries where account_id in (select id from gone)), 'ledger rows gone';
end $$;
select test.ledger_ok();
