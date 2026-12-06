-- Phase 3 tests: loans, interest, EMI, early repayment, liquidation, penalty, bankruptcy.
\set ON_ERROR_STOP 1

create or replace function test.new_player(p_id uuid, p_name text) returns void
language plpgsql as $$
begin
  reset role;
  insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  values (p_id, lower(p_name) || '@x.in', now(), jsonb_build_object('display_name', p_name, 'adult_confirmed', true));
  perform test.as_user(p_id);
  perform public.ensure_account();
  reset role;
end $$;

create or replace function test.acc(p_id uuid) returns public.accounts language sql as $$
  select * from public.accounts where user_id = p_id and season_id = public.current_season_id()
$$;

create or replace function test.loan(p_id uuid) returns public.loans language sql as $$
  select l.* from public.loans l join public.accounts a on a.id = l.account_id
  where a.user_id = p_id order by l.id desc limit 1
$$;

create or replace function test.run(p_days int) returns jsonb language sql as $$
  select public.run_daily_bank(public._ist_today() + p_days)
$$;

select test.set_price('BTC', 7000000);
select test.set_price('ETH', 250000);

-- ---------------------------------------------------------------------------
-- A. Quote shows the full cost before confirming
-- ---------------------------------------------------------------------------
select test.new_player('00000000-0000-0000-0000-00000000000c', 'Chitra');
select test.as_user('00000000-0000-0000-0000-00000000000c');
do $$
declare q jsonb := public.loan_quote(1000, 10, 'emi');
begin
  assert q ->> 'tier' = 'standard', 'tier';
  assert (q ->> 'daily_rate')::numeric = 0.003, 'rate';
  assert (q ->> 'emi')::numeric = ceil(1000 * 0.003 * power(1.003, 10) / (power(1.003, 10) - 1) * 100) / 100,
    format('emi %s', q ->> 'emi');
  assert (q ->> 'effective_annual_rate')::numeric = round((power(1.003, 365) - 1) * 100, 2), 'EAR';
  assert (q ->> 'total_interest')::numeric between 16 and 17, format('interest %s', q ->> 'total_interest');
  assert jsonb_array_length(q -> 'errors') = 0, format('errors %s', q -> 'errors');
  assert (q ->> 'max_borrowable')::numeric = 1000, 'first loan cap 1000';

  q := public.loan_quote(1001, 10, 'emi');
  assert q -> 'errors' ->> 0 like '%at most%', format('cap error %s', q -> 'errors');
  q := public.loan_quote(1000, 1, 'lump');
  assert q ->> 'tier' = 'overnight' and (q ->> 'total_repayable')::numeric = 1005, 'overnight 0.5%';
end $$;
select test.expect_error($$select public.loan_quote(1000, 10, 'lump')$$, '%cannot be repaid as a lump sum%');
select test.expect_error($$select public.loan_quote(1000, 1, 'emi')$$, '%cannot be repaid as daily EMI%');
select test.expect_error($$select public.loan_quote(1000, 91, 'emi')$$, '%between 1 and 90%');

-- ---------------------------------------------------------------------------
-- B. Take a loan; cap blocks a second one
-- ---------------------------------------------------------------------------
select public.take_loan(1000, 10, 'emi');
do $$ begin
  assert (select cash from public.accounts) = 2000, 'cash after disbursal';
  assert (select debt from public.accounts) = 1000, 'debt after disbursal';
  assert (select count(*) from public.loan_schedule) = 10, 'ten EMI rows';
end $$;
select test.expect_error($$select public.take_loan(100, 10, 'emi')$$, '%loan cap for trust level 1%');
select test.expect_error($$select public.run_daily_bank()$$, '%permission denied%');
select test.expect_error($$select public.run_liquidations()$$, '%permission denied%');
select test.expect_error($$select public._accrue_loan(1, current_date)$$, '%permission denied%');
reset role;

-- ---------------------------------------------------------------------------
-- C. Daily run: interest then EMI; re-running the same day changes nothing
-- ---------------------------------------------------------------------------
select test.run(1);
select test.run(1);
do $$
declare l public.loans := test.loan('00000000-0000-0000-0000-00000000000c');
begin
  assert (select count(*) from public.loan_accruals where loan_id = l.id) = 1, 'one accrual';
  assert (select interest from public.loan_accruals where loan_id = l.id) = 3.00, 'day 1 interest 0.3%';
  assert l.balance = 1003 - l.emi_amount, format('balance %s', l.balance);
  assert (select count(*) from public.loan_schedule where loan_id = l.id and status = 'paid') = 1, 'one EMI paid';
  assert (test.acc('00000000-0000-0000-0000-00000000000c')).debt = l.balance, 'debt = balance';
end $$;

select test.run(d) from generate_series(2, 10) d;
do $$
declare
  l public.loans := test.loan('00000000-0000-0000-0000-00000000000c');
  q jsonb;
begin
  perform test.as_user('00000000-0000-0000-0000-00000000000c');
  q := public.loan_quote(1000, 10, 'emi');
  reset role;
  assert l.status = 'repaid', format('status %s balance %s', l.status, l.balance);
  assert l.interest_charged = (q ->> 'total_interest')::numeric,
    format('interest %s vs quote %s', l.interest_charged, q ->> 'total_interest');
  assert (test.acc('00000000-0000-0000-0000-00000000000c')).debt = 0, 'debt cleared';
  assert (test.acc('00000000-0000-0000-0000-00000000000c')).cash = 2000 - 1000 - l.interest_charged, 'cash';
  assert (select trust_level from public.profiles where display_name = 'Chitra') = 2, 'trust up after on-time repayment';
end $$;
select test.ledger_ok();

-- ---------------------------------------------------------------------------
-- D. Early repayment charges interest only through today (min one day)
-- ---------------------------------------------------------------------------
select test.new_player('00000000-0000-0000-0000-00000000000d', 'Dev');
select test.as_user('00000000-0000-0000-0000-00000000000d');
select public.take_loan(500, 5, 'lump');
select public.repay_loan((select max(id) from public.loans));
do $$ begin
  assert (select status from public.loans) = 'repaid', 'repaid early';
  assert (select interest_charged from public.loans) = 2.00, 'one day at 0.4%';
  assert (select cash from public.accounts) = 998.00, 'cash after early repay';
  assert (select debt from public.accounts) = 0, 'no debt';
end $$;

-- E. Debt may not exceed 2x net worth; daily limit on new loans
do $$
declare q jsonb := public.loan_quote(1997, 30, 'emi');
begin
  -- trust 2 -> cap 2000; 2 x net worth 998 = 1996
  assert q -> 'errors' ->> 0 like '%at most ₹1996%', format('2x net worth %s', q -> 'errors');
end $$;
select public.take_loan(1000, 30, 'emi');
select test.expect_error($$select public.take_loan(100, 30, 'emi')$$, '%Daily limit%');
-- Partial early repayment reschedules the remaining EMIs
select public.repay_loan((select max(id) from public.loans), 400);
reset role;
do $$
declare l public.loans := (select l from public.loans l order by id desc limit 1);
begin
  assert l.balance = 1000 + 3.00 - 400, format('balance after part-payment %s', l.balance);
  assert l.emi_amount = public._emi(603, 0.003, 30), format('new emi %s', l.emi_amount);
  assert (select count(*) from public.loan_schedule where loan_id = l.id and status = 'scheduled') = 30, 'rescheduled rows';
end $$;
select test.ledger_ok();

-- ---------------------------------------------------------------------------
-- F. Missed EMI -> warning -> liquidation of the largest holding first
-- ---------------------------------------------------------------------------
select test.new_player('00000000-0000-0000-0000-00000000000e', 'Esha');
select test.as_user('00000000-0000-0000-0000-00000000000e');
select public.place_order((select id from public.instruments where symbol = 'ETH'), 'buy', null, 100);
select public.take_loan(1000, 10, 'emi');
select public.place_order((select id from public.instruments where symbol = 'BTC'), 'buy', null, 1880);
reset role;
do $$ begin
  assert (test.acc('00000000-0000-0000-0000-00000000000e')).cash < 50, 'cash spent';
end $$;

select test.run(1);
do $$
declare l public.loans := test.loan('00000000-0000-0000-0000-00000000000e');
begin
  assert l.overdue_since is not null and l.warned_at is not null, 'warned';
  assert l.missed_count = 1, 'missed count';
  assert (select count(*) from public.notices n where n.account_id = l.account_id and kind = 'missed_payment') = 1, 'notice';
  assert (select count(*) from public.orders o where o.account_id = l.account_id and reason = 'liquidation') = 0, 'no sale yet';
end $$;

set role service_role;
select public.run_liquidations();  -- still inside grace period
reset role;
do $$ begin
  assert (select count(*) from public.orders where reason = 'liquidation') = 0, 'grace respected';
end $$;

update public.loans set warned_at = now() - interval '25 hours'
where id = (test.loan('00000000-0000-0000-0000-00000000000e')).id;
set role service_role;
select public.run_liquidations();
reset role;
do $$
declare
  l public.loans := test.loan('00000000-0000-0000-0000-00000000000e');
  a public.accounts := test.acc('00000000-0000-0000-0000-00000000000e');
begin
  assert (select count(*) from public.orders where account_id = a.id and reason = 'liquidation') = 1, 'one sale covers it';
  assert (select i.symbol from public.orders o join public.instruments i on i.id = o.instrument_id
          where o.account_id = a.id and o.reason = 'liquidation') = 'BTC', 'largest holding sold first';
  assert l.overdue_since is null and l.status = 'active', format('overdue cleared %s', l.overdue_since);
  assert (select status from public.loan_schedule where loan_id = l.id and seq = 1) = 'paid', 'row paid';
  assert a.cooldown_until > now() + interval '47 hours', 'cool-down set';
  assert (select count(*) from public.notices where account_id = a.id and kind = 'liquidation') = 1, 'notice';
end $$;
select test.as_user('00000000-0000-0000-0000-00000000000e');
do $$ begin
  assert public.my_borrow_limit() ->> 'reason' like 'Cool-down%', 'no loans in cool-down';
end $$;
reset role;
select test.ledger_ok();

-- ---------------------------------------------------------------------------
-- G. Late lump-sum loan accrues the penalty rate, then is liquidated
-- ---------------------------------------------------------------------------
select test.new_player('00000000-0000-0000-0000-00000000000f', 'Farah');
select test.as_user('00000000-0000-0000-0000-00000000000f');
select public.take_loan(500, 3, 'lump');
select public.place_order((select id from public.instruments where symbol = 'BTC'), 'buy', null, 1490);
reset role;
select test.set_price('BTC', 7000000);
select test.set_price('ETH', 250000);
select test.run(d) from generate_series(1, 3) d;
do $$
declare l public.loans := test.loan('00000000-0000-0000-0000-00000000000f');
begin
  assert l.overdue_since = public._ist_today() + 3, format('late from due date %s', l.overdue_since);
  assert (select rate from public.loan_accruals where loan_id = l.id and accrued_on = public._ist_today() + 2) = 0.004, 'normal rate before due';
end $$;
select test.run(4);
do $$
declare l public.loans := test.loan('00000000-0000-0000-0000-00000000000f');
begin
  assert (select rate from public.loan_accruals where loan_id = l.id and accrued_on = public._ist_today() + 3) = 0.008, 'penalty 2x';
  assert l.status = 'active', 'not yet liquidated';
end $$;
select test.run(d) from generate_series(5, 6) d;
do $$
declare l public.loans := test.loan('00000000-0000-0000-0000-00000000000f');
begin
  assert l.status = 'repaid', format('liquidated and repaid: %s %s', l.status, l.balance);
  assert (select count(*) from public.orders where account_id = l.account_id and reason = 'liquidation') >= 1, 'sold';
  assert (select trust_level from public.profiles where display_name = 'Farah') = 1, 'no trust gain when late';
end $$;
select test.ledger_ok();

-- ---------------------------------------------------------------------------
-- H. Bankruptcy when net worth reaches zero
-- ---------------------------------------------------------------------------
select test.new_player('00000000-0000-0000-0000-000000000010', 'Gopal');
select test.as_user('00000000-0000-0000-0000-000000000010');
select public.take_loan(1000, 5, 'emi');
select public.place_order((select id from public.instruments where symbol = 'BTC'), 'buy', null, 1990);
reset role;
select test.set_price('BTC', 1000);  -- crash
select test.set_price('ETH', 250000);
select test.run(1);
do $$
declare a public.accounts := test.acc('00000000-0000-0000-0000-000000000010');
begin
  assert a.status = 'bankrupt', format('bankrupt? %s nw %s', a.status, public._net_worth(a.id));
  assert (select status from public.loans where account_id = a.id) = 'defaulted', 'loan closed';
  assert (select trust_level from public.profiles where display_name = 'Gopal') = 1, 'trust reset';
end $$;
select test.as_user('00000000-0000-0000-0000-000000000010');
select test.expect_error($$select public.place_order((select id from public.instruments where symbol = 'ETH'), 'buy', null, 1)$$, '%season has ended%');
select test.expect_error($$select public.take_loan(100, 5, 'emi')$$, '%season has ended%');
reset role;
select test.set_price('BTC', 7000000);

-- I. A missed EMI on a short loan switches it to the penalty rate straight away
select test.new_player('00000000-0000-0000-0000-000000000011', 'Hema');
select test.as_user('00000000-0000-0000-0000-000000000011');
select public.take_loan(1000, 7, 'emi');
select public.place_order((select id from public.instruments where symbol = 'BTC'), 'buy', null, 1995);
reset role;
select test.run(1);
select test.run(2);
do $$
declare l public.loans := test.loan('00000000-0000-0000-0000-000000000011');
begin
  assert l.overdue_since = public._ist_today() + 1, format('missed day-1 EMI %s', l.overdue_since);
  assert (select rate from public.loan_accruals where loan_id = l.id and accrued_on = public._ist_today()) = 0.004, 'normal before miss';
  assert (select rate from public.loan_accruals where loan_id = l.id and accrued_on = public._ist_today() + 1) = 0.008,
    'penalty from the missed date';
end $$;

-- RLS: players see only their own loans and notices
select test.as_user('00000000-0000-0000-0000-00000000000c');
do $$ begin
  assert (select count(*) from public.loans) = 1, 'own loans only';
  assert (select count(*) from public.notices) = 1, 'own notices only';
end $$;
select test.expect_error($$update public.loans set balance = 0$$, '%permission denied%');
select test.expect_error($$insert into public.notices (account_id, kind, message) select id, 'x', 'y' from public.accounts$$, '%permission denied%');
reset role;

select test.ledger_ok();
-- Account debt equals the sum of its open loan balances
do $$ begin
  assert not exists (
    select 1 from public.accounts a
    where a.status = 'active'
      and a.debt <> coalesce((select sum(balance) from public.loans l where l.account_id = a.id and l.status = 'active'), 0)
  ), 'debt matches loans';
end $$;
