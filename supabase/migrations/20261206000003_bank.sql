-- Phase 3: the in-game bank. Game money only; these are game settings, not real lending rates.
--
-- Day convention (IST dates):
--   * A loan opened on day O accrues interest for every day it is outstanding, starting with O.
--   * Interest for day X is charged once: by the daily run after X ends, or at repayment on X.
--   * Schedule row k is due on O + k and is collected by the daily run on that date.

insert into public.game_settings (key, value, note) values
  ('loan_cap_per_trust',            1000, 'Debt cap = trust level x this (INR); level 1 = first loan up to ₹1,000'),
  ('max_debt_to_net_worth',         2,    'Total debt may not exceed this multiple of net worth'),
  ('min_loan',                      100,  'Smallest loan (INR)'),
  ('max_new_loans_per_day',         2,    'New loans allowed per IST day'),
  ('liquidation_cooldown_hours',    48,   'No new loans for this long after a liquidation'),
  ('liquidation_grace_hours',       24,   'Time between a missed-EMI warning and liquidation'),
  ('late_lump_days_to_liquidation', 3,    'Days a lump-sum loan may stay late (at penalty rate) before liquidation; 0 = never'),
  ('penalty_multiplier',            2,    'Late lump-sum loans accrue at this multiple of the daily rate'),
  ('max_trust_level',               10,   'Highest trust level');

create table public.loan_tiers (
  tier        text primary key,
  min_days    int not null,
  max_days    int not null,
  daily_rate  numeric(8,6) not null,
  allow_lump  boolean not null,
  allow_emi   boolean not null,
  late_policy text not null check (late_policy in ('penalty', 'liquidate')),
  sort        int not null
);

insert into public.loan_tiers values
  ('overnight', 1,  1,  0.005,  true,  false, 'penalty',   1),
  ('short',     2,  7,  0.004,  true,  true,  'penalty',   2),
  ('standard',  8,  30, 0.003,  false, true,  'liquidate', 3),
  ('long',      31, 90, 0.0025, false, true,  'liquidate', 4);

create table public.loans (
  id              bigserial primary key,
  account_id      uuid not null references public.accounts (id) on delete cascade,
  tier            text not null references public.loan_tiers (tier),
  repayment       text not null check (repayment in ('lump', 'emi')),
  principal       numeric(20,2) not null check (principal > 0),
  term_days       int not null check (term_days between 1 and 90),
  daily_rate      numeric(8,6) not null,
  emi_amount      numeric(20,2),
  balance         numeric(20,2) not null check (balance >= 0),
  interest_charged numeric(20,2) not null default 0,
  status          text not null default 'active' check (status in ('active', 'repaid', 'defaulted')),
  opened_on       date not null,
  due_on          date not null,
  last_accrued_on date not null,
  overdue_since   date,
  warned_at       timestamptz,
  missed_count    int not null default 0,
  created_at      timestamptz not null default now(),
  closed_at       timestamptz
);
create index loans_account_idx on public.loans (account_id, status);

create table public.loan_schedule (
  id          bigserial primary key,
  loan_id     bigint not null references public.loans (id) on delete cascade,
  seq         int not null,
  due_on      date not null,
  amount      numeric(20,2) not null check (amount >= 0),
  paid_amount numeric(20,2) not null default 0,
  status      text not null default 'scheduled' check (status in ('scheduled', 'paid', 'missed', 'cancelled')),
  paid_at     timestamptz,
  unique (loan_id, seq)
);

-- One row per loan per day of interest: makes the daily run safe to re-run.
create table public.loan_accruals (
  loan_id    bigint not null references public.loans (id) on delete cascade,
  accrued_on date not null,
  rate       numeric(8,6) not null,
  interest   numeric(20,2) not null,
  created_at timestamptz not null default now(),
  primary key (loan_id, accrued_on)
);

-- Plain, factual messages about the player's own loans. Never nudges to trade or borrow.
create table public.notices (
  id         bigserial primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  kind       text not null,
  message    text not null,
  created_at timestamptz not null default now()
);
create index notices_account_idx on public.notices (account_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create function public._ist_today() returns date
language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Kolkata')::date
$$;

-- Daily EMI on a reducing balance: P r (1+r)^n / ((1+r)^n - 1), rounded up to the paisa.
create function public._emi(p_principal numeric, p_rate numeric, p_days int) returns numeric
language sql immutable set search_path = '' as $$
  select ceil(p_principal * p_rate * power(1 + p_rate, p_days) / (power(1 + p_rate, p_days) - 1) * 100) / 100
$$;

create function public._tier_for(p_days int) returns public.loan_tiers
language sql stable set search_path = '' as $$
  select * from public.loan_tiers where p_days between min_days and max_days
$$;

create function public._notice(p_account_id uuid, p_kind text, p_message text) returns void
language sql security definer set search_path = '' as $$
  insert into public.notices (account_id, kind, message) values (p_account_id, p_kind, p_message)
$$;

-- How much more this account may borrow right now, and why not if zero.
create function public._borrow_limit(p_account_id uuid, out max_amount numeric, out reason text)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_acc   public.accounts;
  v_trust int;
  v_today int;
  v_nw    numeric;
begin
  select * into v_acc from public.accounts where id = p_account_id;
  select trust_level into v_trust from public.profiles where id = v_acc.user_id;
  v_nw := public._net_worth(p_account_id);

  if v_acc.status <> 'active' then
    max_amount := 0; reason := 'Your season has ended'; return;
  end if;
  if v_acc.cooldown_until is not null and v_acc.cooldown_until > now() then
    max_amount := 0;
    reason := 'Cool-down after a liquidation until ' ||
      to_char(v_acc.cooldown_until at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST';
    return;
  end if;
  select count(*) into v_today from public.loans
  where account_id = p_account_id and opened_on = public._ist_today();
  if v_today >= public.setting('max_new_loans_per_day') then
    max_amount := 0; reason := 'Daily limit on new loans reached; try again tomorrow'; return;
  end if;
  if exists (select 1 from public.loans where account_id = p_account_id and status = 'active' and overdue_since is not null) then
    max_amount := 0; reason := 'Clear your overdue payments first'; return;
  end if;

  max_amount := greatest(0, floor(least(
    v_trust * public.setting('loan_cap_per_trust') - v_acc.debt,
    public.setting('max_debt_to_net_worth') * v_nw - v_acc.debt
  )));
  if max_amount < public.setting('min_loan') then
    max_amount := 0;
    reason := case
      when v_trust * public.setting('loan_cap_per_trust') - v_acc.debt < public.setting('min_loan')
        then 'You are at the loan cap for trust level ' || v_trust
      else 'Total debt cannot exceed ' || public.setting('max_debt_to_net_worth') || 'x your net worth'
    end;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Quote: the full cost, shown before the player confirms (FR-10)
-- ---------------------------------------------------------------------------
create function public.loan_quote(p_principal numeric, p_term_days int, p_repayment text)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_tier     public.loan_tiers := public._tier_for(p_term_days);
  v_acc      public.accounts;
  v_limit    record;
  v_emi      numeric;
  v_total    numeric;
  v_bal      numeric;
  v_i        numeric;
  v_sched    jsonb := '[]'::jsonb;
  v_errors   text[] := '{}';
  v_today    date := public._ist_today();
begin
  if v_tier.tier is null then
    raise exception 'Term must be between 1 and 90 days';
  end if;
  if p_repayment not in ('lump', 'emi')
     or (p_repayment = 'lump' and not v_tier.allow_lump)
     or (p_repayment = 'emi' and not v_tier.allow_emi) then
    raise exception 'A % loan cannot be repaid as %', v_tier.tier,
      case p_repayment when 'emi' then 'daily EMI' else 'a lump sum' end;
  end if;
  if p_principal is null or p_principal <= 0 then
    raise exception 'Enter an amount to borrow';
  end if;
  p_principal := round(p_principal, 2);

  if p_repayment = 'emi' then
    v_emi := public._emi(p_principal, v_tier.daily_rate, p_term_days);
    -- Simulate the schedule exactly as the daily run will apply it.
    v_bal := p_principal;
    v_total := 0;
    for k in 1 .. p_term_days loop
      v_i := round(v_bal * v_tier.daily_rate, 2);
      v_bal := v_bal + v_i;
      v_i := case when k = p_term_days then v_bal else least(v_emi, v_bal) end;
      v_bal := v_bal - v_i;
      v_total := v_total + v_i;
      if k <= 7 or k = p_term_days then
        v_sched := v_sched || jsonb_build_object('seq', k, 'due_on', v_today + k, 'amount', v_i);
      end if;
    end loop;
  else
    v_bal := p_principal;
    for k in 1 .. p_term_days loop
      v_bal := v_bal + round(v_bal * v_tier.daily_rate, 2);
    end loop;
    v_total := v_bal;
    v_sched := jsonb_build_array(jsonb_build_object('seq', 1, 'due_on', v_today + p_term_days, 'amount', v_total));
  end if;

  select * into v_acc from public.accounts
  where user_id = auth.uid() and season_id = public.current_season_id();
  if found then
    select * into v_limit from public._borrow_limit(v_acc.id);
    if v_limit.reason is not null then
      v_errors := array_append(v_errors, v_limit.reason);
    elsif p_principal > v_limit.max_amount then
      v_errors := array_append(v_errors, 'You can borrow at most ₹' || v_limit.max_amount || ' right now');
    end if;
  else
    v_errors := array_append(v_errors, 'No account for the current season');
  end if;
  if p_principal < public.setting('min_loan') then
    v_errors := array_append(v_errors, 'Minimum loan is ₹' || public.setting('min_loan'));
  end if;

  return jsonb_build_object(
    'tier', v_tier.tier,
    'principal', p_principal,
    'term_days', p_term_days,
    'repayment', p_repayment,
    'daily_rate', v_tier.daily_rate,
    'emi', v_emi,
    'total_repayable', v_total,
    'total_interest', v_total - p_principal,
    'effective_annual_rate', round((power(1 + v_tier.daily_rate, 365) - 1) * 100, 2),
    'late_policy', v_tier.late_policy,
    'penalty_rate', v_tier.daily_rate * public.setting('penalty_multiplier'),
    'due_on', v_today + p_term_days,
    'schedule_preview', v_sched,
    'max_borrowable', coalesce(v_limit.max_amount, 0),
    'errors', to_jsonb(v_errors)
  );
end $$;

-- ---------------------------------------------------------------------------
-- Take a loan
-- ---------------------------------------------------------------------------
create function public.take_loan(p_principal numeric, p_term_days int, p_repayment text)
returns public.loans
language plpgsql security definer set search_path = '' as $$
declare
  v_acc   public.accounts := public._my_active_account();  -- locks the account row
  v_quote jsonb := public.loan_quote(p_principal, p_term_days, p_repayment);
  v_loan  public.loans;
  v_today date := public._ist_today();
  v_amt   numeric;
begin
  if jsonb_array_length(v_quote -> 'errors') > 0 then
    raise exception '%', v_quote -> 'errors' ->> 0;
  end if;

  insert into public.loans (account_id, tier, repayment, principal, term_days, daily_rate, emi_amount,
                            balance, opened_on, due_on, last_accrued_on)
  values (v_acc.id, v_quote ->> 'tier', p_repayment, (v_quote ->> 'principal')::numeric, p_term_days,
          (v_quote ->> 'daily_rate')::numeric, (v_quote ->> 'emi')::numeric,
          (v_quote ->> 'principal')::numeric, v_today, v_today + p_term_days, v_today - 1)
  returning * into v_loan;

  if p_repayment = 'emi' then
    insert into public.loan_schedule (loan_id, seq, due_on, amount)
    select v_loan.id, k, v_today + k, v_loan.emi_amount from generate_series(1, p_term_days) k;
  else
    insert into public.loan_schedule (loan_id, seq, due_on, amount)
    values (v_loan.id, 1, v_loan.due_on, (v_quote ->> 'total_repayable')::numeric);
  end if;

  v_amt := v_loan.principal;
  perform public._post_ledger(v_acc.id, 'cash', 'loan_disbursal', v_amt, 'loan', v_loan.id::text);
  perform public._post_ledger(v_acc.id, 'debt', 'loan_principal', v_amt, 'loan', v_loan.id::text);
  return v_loan;
end $$;

-- ---------------------------------------------------------------------------
-- Interest accrual
-- ---------------------------------------------------------------------------
-- Charges interest for each day from last_accrued_on + 1 through p_through. Idempotent.
create function public._accrue_loan(p_loan_id bigint, p_through date) returns numeric
language plpgsql security definer set search_path = '' as $$
declare
  v_loan  public.loans;
  v_tier  public.loan_tiers;
  v_rate  numeric;
  v_int   numeric;
  v_total numeric := 0;
  v_day   date;
begin
  select * into v_loan from public.loans where id = p_loan_id for update;
  if v_loan.status <> 'active' then
    return 0;
  end if;
  select * into v_tier from public.loan_tiers where tier = v_loan.tier;

  v_day := v_loan.last_accrued_on + 1;
  while v_day <= p_through and v_loan.balance > 0 loop
    v_rate := v_loan.daily_rate;
    if v_tier.late_policy = 'penalty' and v_loan.overdue_since is not null and v_day >= v_loan.overdue_since then
      v_rate := v_rate * public.setting('penalty_multiplier');
    end if;
    v_int := round(v_loan.balance * v_rate, 2);
    insert into public.loan_accruals (loan_id, accrued_on, rate, interest)
    values (v_loan.id, v_day, v_rate, v_int)
    on conflict do nothing;
    if found and v_int > 0 then
      perform public._post_ledger(v_loan.account_id, 'debt', 'interest', v_int, 'loan', v_loan.id::text);
      v_loan.balance := v_loan.balance + v_int;
      v_total := v_total + v_int;
    end if;
    v_day := v_day + 1;
  end loop;

  update public.loans
  set balance = v_loan.balance,
      interest_charged = interest_charged + v_total,
      last_accrued_on = greatest(last_accrued_on, p_through)
  where id = v_loan.id;
  return v_total;
end $$;

-- ---------------------------------------------------------------------------
-- Payments
-- ---------------------------------------------------------------------------
-- Moves cash to the loan: cash and debt both fall by p_amount. Applies the money to
-- unpaid schedule rows due on or before p_upto, oldest first (anything left over is a
-- prepayment, handled by _reschedule) and closes the loan when the balance reaches zero.
create function public._apply_payment(p_loan_id bigint, p_amount numeric, p_type text, p_upto date)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_loan public.loans;
  v_left numeric := p_amount;
  v_row  public.loan_schedule;
  v_take numeric;
  v_trust_max int := public.setting('max_trust_level');
begin
  select * into v_loan from public.loans where id = p_loan_id for update;
  if p_amount <= 0 then
    return;
  end if;
  if p_amount > v_loan.balance then
    raise exception 'Payment exceeds loan balance';
  end if;

  perform public._post_ledger(v_loan.account_id, 'cash', p_type, -p_amount, 'loan', v_loan.id::text);
  perform public._post_ledger(v_loan.account_id, 'debt', 'loan_repayment', -p_amount, 'loan', v_loan.id::text);

  update public.loans set balance = balance - p_amount where id = v_loan.id
  returning * into v_loan;

  for v_row in
    select * from public.loan_schedule
    where loan_id = v_loan.id and status in ('scheduled', 'missed') and due_on <= p_upto
    order by seq
  loop
    exit when v_left <= 0;
    v_take := least(v_left, v_row.amount - v_row.paid_amount);
    v_left := v_left - v_take;
    update public.loan_schedule
    set paid_amount = paid_amount + v_take,
        status = case when paid_amount + v_take >= amount then 'paid' else status end,
        paid_at = case when paid_amount + v_take >= amount then now() else paid_at end
    where id = v_row.id;
  end loop;

  if v_loan.balance = 0 then
    update public.loan_schedule set status = 'cancelled'
    where loan_id = v_loan.id and status in ('scheduled', 'missed');
    update public.loans set status = 'repaid', closed_at = now(), overdue_since = null where id = v_loan.id;
    if v_loan.missed_count = 0 then
      update public.profiles p set trust_level = least(p.trust_level + 1, v_trust_max)
      from public.accounts a where a.id = v_loan.account_id and p.id = a.user_id;
    end if;
    perform public._notice(v_loan.account_id, 'loan_repaid',
      format('Loan #%s is fully repaid. Interest charged: ₹%s.', v_loan.id, v_loan.interest_charged));
  elsif not exists (select 1 from public.loan_schedule where loan_id = v_loan.id and status = 'missed') then
    update public.loans set overdue_since = null, warned_at = null where id = v_loan.id;
  end if;
end $$;

-- After an early part-payment, spread the remaining balance over the remaining days.
create function public._reschedule(p_loan_id bigint, p_today date) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_loan public.loans;
  v_days int;
  v_emi  numeric;
begin
  select * into v_loan from public.loans where id = p_loan_id;
  if v_loan.status <> 'active' or v_loan.repayment <> 'emi' then
    if v_loan.status = 'active' then
      update public.loan_schedule set amount = v_loan.balance + paid_amount
      where loan_id = p_loan_id and status = 'scheduled';
    end if;
    return;
  end if;
  delete from public.loan_schedule
  where loan_id = p_loan_id and status = 'scheduled' and due_on > p_today;
  v_days := v_loan.due_on - p_today;
  if v_days <= 0 then
    return;
  end if;
  v_emi := public._emi(v_loan.balance, v_loan.daily_rate, v_days);
  insert into public.loan_schedule (loan_id, seq, due_on, amount)
  select p_loan_id, coalesce((select max(seq) from public.loan_schedule where loan_id = p_loan_id), 0) + k,
         p_today + k, v_emi
  from generate_series(1, v_days) k;
  update public.loans set emi_amount = v_emi where id = p_loan_id;
end $$;

-- Early repayment by the player (FR-13). Interest is charged through today only.
-- p_amount null means repay in full.
create function public.repay_loan(p_loan_id bigint, p_amount numeric default null)
returns public.loans
language plpgsql security definer set search_path = '' as $$
declare
  v_acc   public.accounts := public._my_active_account();
  v_loan  public.loans;
  v_today date := public._ist_today();
  v_amt   numeric;
begin
  select * into v_loan from public.loans where id = p_loan_id and account_id = v_acc.id for update;
  if not found then
    raise exception 'Loan not found';
  end if;
  if v_loan.status <> 'active' then
    raise exception 'This loan is already closed';
  end if;

  -- Interest to the repayment date: every day through today (at least one day).
  perform public._accrue_loan(v_loan.id, v_today);
  select * into v_loan from public.loans where id = p_loan_id;

  v_amt := coalesce(round(p_amount, 2), v_loan.balance);
  if v_amt <= 0 then
    raise exception 'Enter an amount to repay';
  end if;
  if v_amt > v_loan.balance then
    v_amt := v_loan.balance;
  end if;
  select cash into v_acc.cash from public.accounts where id = v_acc.id;
  if v_amt > v_acc.cash then
    raise exception 'Not enough game cash (need ₹%, have ₹%)', v_amt, v_acc.cash;
  end if;

  perform public._apply_payment(v_loan.id, v_amt, 'loan_repayment', v_today);
  perform public._reschedule(v_loan.id, v_today);
  select * into v_loan from public.loans where id = p_loan_id;
  return v_loan;
end $$;

-- ---------------------------------------------------------------------------
-- Liquidation and bankruptcy
-- ---------------------------------------------------------------------------
-- Sells the largest holdings first until the account has p_needed cash, at the stored
-- price with the usual fee. Instruments with a stale price or paused trading are skipped.
create function public._raise_cash(p_account_id uuid, p_needed numeric) returns numeric
language plpgsql security definer set search_path = '' as $$
declare
  v_cash    numeric;
  v_h       record;
  v_qty     numeric;
  v_skip    int[] := '{}';
  v_rate    numeric := public.setting('trade_fee_rate');
begin
  loop
    select cash into v_cash from public.accounts where id = p_account_id;
    exit when v_cash >= p_needed;

    select h.instrument_id, h.quantity, lp.price_inr
      into v_h
    from public.holdings h
    cross join lateral (
      select price_inr from public.prices p where p.instrument_id = h.instrument_id
      order by fetched_at desc limit 1
    ) lp
    where h.account_id = p_account_id and not (h.instrument_id = any (v_skip))
    order by h.quantity * lp.price_inr desc
    limit 1;
    exit when not found;

    v_qty := least(v_h.quantity,
                   ceil((p_needed - v_cash + 0.02) / (v_h.price_inr * (1 - v_rate)) * 1e8) / 1e8);
    begin
      perform public._execute_trade(p_account_id, v_h.instrument_id, 'sell', v_qty, 'liquidation');
    exception when others then
      v_skip := v_skip || v_h.instrument_id;
    end;
  end loop;
  return v_cash;
end $$;

-- Net worth at or below zero ends the player's season (bankruptcy).
create function public._check_bankruptcy(p_account_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_acc public.accounts;
begin
  select * into v_acc from public.accounts where id = p_account_id;
  if v_acc.status <> 'active' or v_acc.debt = 0 or public._net_worth(p_account_id) > 0 then
    return false;
  end if;
  update public.accounts set status = 'bankrupt' where id = p_account_id;
  update public.loans set status = 'defaulted', closed_at = now()
  where account_id = p_account_id and status = 'active';
  update public.loan_schedule s set status = 'cancelled'
  from public.loans l
  where l.id = s.loan_id and l.account_id = p_account_id and s.status in ('scheduled', 'missed');
  update public.profiles set trust_level = 1 where id = v_acc.user_id;
  perform public._notice(p_account_id, 'bankrupt',
    'Your net worth reached zero, so your season has ended. You can play again next season, starting at trust level 1.');
  return true;
end $$;

-- Collects overdue amounts for one loan by selling holdings, then pays what it can.
create function public._liquidate_loan(p_loan_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_loan    public.loans;
  v_overdue numeric;
  v_cash    numeric;
  v_pay     numeric;
begin
  select * into v_loan from public.loans where id = p_loan_id for update;
  if v_loan.status <> 'active' then
    return;
  end if;
  select coalesce(sum(amount - paid_amount), 0) into v_overdue
  from public.loan_schedule where loan_id = p_loan_id and status = 'missed';
  v_overdue := least(v_overdue, v_loan.balance);
  if v_overdue <= 0 then
    return;
  end if;

  v_cash := public._raise_cash(v_loan.account_id, v_overdue);
  v_pay := least(v_cash, v_overdue);
  perform public._apply_payment(p_loan_id, v_pay, 'liquidation_payment',
    (select max(due_on) from public.loan_schedule where loan_id = p_loan_id and status = 'missed'));

  update public.accounts
  set cooldown_until = now() + make_interval(hours => public.setting('liquidation_cooldown_hours')::int)
  where id = v_loan.account_id;
  update public.profiles p set trust_level = greatest(1, p.trust_level - 2)
  from public.accounts a where a.id = v_loan.account_id and p.id = a.user_id;
  perform public._notice(v_loan.account_id, 'liquidation',
    format('Holdings were sold to cover ₹%s overdue on loan #%s; ₹%s was paid. New loans are paused for %s hours.',
           v_overdue, p_loan_id, v_pay, public.setting('liquidation_cooldown_hours')));
end $$;

-- ---------------------------------------------------------------------------
-- Daily job: accrue interest, collect due EMIs, warn, liquidate (FR-11, 12, 14)
-- ---------------------------------------------------------------------------
create function public._process_loan(p_loan_id bigint, p_today date) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_loan public.loans;
  v_tier public.loan_tiers;
  v_last int;
  v_due  numeric;
  v_cash numeric;
  v_new_missed int;
begin
  perform public._accrue_loan(p_loan_id, p_today - 1);
  select * into v_loan from public.loans where id = p_loan_id for update;
  if v_loan.status <> 'active' then
    return 'closed';
  end if;
  select * into v_tier from public.loan_tiers where tier = v_loan.tier;
  select max(seq) into v_last from public.loan_schedule where loan_id = p_loan_id and status <> 'cancelled';

  -- The last instalment is whatever is left, so rounding and penalties are always cleared.
  update public.loan_schedule set amount = v_loan.balance + paid_amount
  where loan_id = p_loan_id and seq = v_last and due_on <= p_today and status in ('scheduled', 'missed');

  -- Everything due so far (earlier missed rows and today's) is collected together, or not at all.
  select coalesce(sum(amount - paid_amount), 0), count(*) filter (where status = 'scheduled')
    into v_due, v_new_missed
  from public.loan_schedule
  where loan_id = p_loan_id and status in ('scheduled', 'missed') and due_on <= p_today;
  v_due := least(v_due, v_loan.balance);

  if v_due > 0 then
    select cash into v_cash from public.accounts where id = v_loan.account_id;
    if v_cash >= v_due then
      perform public._apply_payment(p_loan_id, v_due, 'emi_payment', p_today);
    elsif v_new_missed > 0 then
      update public.loan_schedule set status = 'missed'
      where loan_id = p_loan_id and status = 'scheduled' and due_on <= p_today;
      update public.loans
      set missed_count = missed_count + v_new_missed,
          overdue_since = coalesce(overdue_since, p_today),
          warned_at = coalesce(warned_at, now())
      where id = p_loan_id;
      perform public._notice(v_loan.account_id, 'missed_payment',
        case when v_tier.late_policy = 'liquidate' then
          format('Payment of ₹%s on loan #%s was missed (not enough cash). If it is still unpaid in %s hours, holdings will be sold to cover it.',
                 v_due, p_loan_id, public.setting('liquidation_grace_hours'))
        else
          format('Payment of ₹%s on loan #%s was missed (not enough cash). It now accrues the penalty rate of %s%% a day until paid.',
                 v_due, p_loan_id, round(v_tier.daily_rate * public.setting('penalty_multiplier') * 100, 2))
        end);
    end if;
  end if;

  select * into v_loan from public.loans where id = p_loan_id;
  if v_loan.status = 'active' and v_loan.overdue_since is not null then
    if (v_tier.late_policy = 'liquidate'
          and v_loan.warned_at <= now() - make_interval(hours => public.setting('liquidation_grace_hours')::int))
       or (v_tier.late_policy = 'penalty'
          and public.setting('late_lump_days_to_liquidation') > 0
          and p_today - v_loan.overdue_since >= public.setting('late_lump_days_to_liquidation')) then
      perform public._liquidate_loan(p_loan_id);
      return 'liquidated';
    end if;
    return 'overdue';
  end if;
  return v_loan.status;
end $$;

-- Runs the bank for every active loan. Safe to re-run: interest is keyed by day and
-- schedule rows are only collected once.
create function public.run_daily_bank(p_today date default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_today  date := coalesce(p_today, public._ist_today());
  v_acc    record;
  v_loan   record;
  v_result text;
  v_counts jsonb := '{}'::jsonb;
  v_bankrupt int := 0;
begin
  for v_acc in
    select distinct a.id from public.accounts a
    join public.loans l on l.account_id = a.id and l.status = 'active'
    where a.status = 'active'
  loop
    perform 1 from public.accounts where id = v_acc.id for update;
    for v_loan in
      select id from public.loans where account_id = v_acc.id and status = 'active' order by id
    loop
      v_result := public._process_loan(v_loan.id, v_today);
      v_counts := jsonb_set(v_counts, array[v_result], to_jsonb(coalesce((v_counts ->> v_result)::int, 0) + 1));
    end loop;
    if public._check_bankruptcy(v_acc.id) then
      v_bankrupt := v_bankrupt + 1;
    end if;
  end loop;
  return v_counts || jsonb_build_object('date', v_today, 'bankrupt', v_bankrupt);
end $$;

-- Hourly: liquidate loans whose warning grace period has passed (between daily runs).
create function public.run_liquidations() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_loan record;
  v_n    int := 0;
begin
  for v_loan in
    select l.id, l.account_id from public.loans l
    join public.loan_tiers t on t.tier = l.tier
    join public.accounts a on a.id = l.account_id and a.status = 'active'
    where l.status = 'active' and t.late_policy = 'liquidate' and l.overdue_since is not null
      and l.warned_at <= now() - make_interval(hours => public.setting('liquidation_grace_hours')::int)
  loop
    perform 1 from public.accounts where id = v_loan.account_id for update;
    perform public._liquidate_loan(v_loan.id);
    perform public._check_bankruptcy(v_loan.account_id);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- The caller's borrowing headroom for the bank screen.
create function public.my_borrow_limit() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_acc public.accounts;
  v_lim record;
  v_trust int;
begin
  select * into v_acc from public.accounts
  where user_id = auth.uid() and season_id = public.current_season_id();
  if not found then
    return jsonb_build_object('max_amount', 0, 'reason', 'No account for the current season');
  end if;
  select * into v_lim from public._borrow_limit(v_acc.id);
  select trust_level into v_trust from public.profiles where id = auth.uid();
  return jsonb_build_object(
    'max_amount', v_lim.max_amount,
    'reason', v_lim.reason,
    'trust_level', v_trust,
    'trust_cap', v_trust * public.setting('loan_cap_per_trust'),
    'debt', v_acc.debt,
    'net_worth', public._net_worth(v_acc.id)
  );
end $$;

-- ---------------------------------------------------------------------------
-- Security
-- ---------------------------------------------------------------------------
alter table public.loan_tiers    enable row level security;
alter table public.loans         enable row level security;
alter table public.loan_schedule enable row level security;
alter table public.loan_accruals enable row level security;
alter table public.notices       enable row level security;

create policy "tiers readable" on public.loan_tiers for select using (true);
create policy "own loans" on public.loans for select to authenticated
  using (account_id in (select id from public.accounts where user_id = (select auth.uid())));
create policy "own schedule" on public.loan_schedule for select to authenticated
  using (loan_id in (select l.id from public.loans l join public.accounts a on a.id = l.account_id
                     where a.user_id = (select auth.uid())));
create policy "own accruals" on public.loan_accruals for select to authenticated
  using (loan_id in (select l.id from public.loans l join public.accounts a on a.id = l.account_id
                     where a.user_id = (select auth.uid())));
create policy "own notices" on public.notices for select to authenticated
  using (account_id in (select id from public.accounts where user_id = (select auth.uid())));

revoke all on public.loan_tiers, public.loans, public.loan_schedule, public.loan_accruals,
  public.notices from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
grant select on public.loan_tiers to anon, authenticated;
grant select on public.loans, public.loan_schedule, public.loan_accruals, public.notices to authenticated;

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
grant execute on function public.run_daily_bank(date) to service_role;
grant execute on function public.run_liquidations() to service_role;

-- Schedule the jobs inside the database when pg_cron is available (Supabase).
-- 00:05 IST = 18:35 UTC.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('daily-bank', '35 18 * * *', 'select public.run_daily_bank()');
    perform cron.schedule('hourly-liquidations', '15 * * * *', 'select public.run_liquidations()');
  end if;
end $$;
