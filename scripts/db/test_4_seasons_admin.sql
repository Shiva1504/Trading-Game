-- Phase 4 tests: leaderboard, admin, audit, season rollover, badges, account deletion.
\set ON_ERROR_STOP 1

-- Leaderboard: everyone in the season, bankrupt players last, only names and net worth
select set_config('test.n_acc', count(*)::text, false)
from public.accounts where season_id = public.current_season_id();
select test.as_user('00000000-0000-0000-0000-00000000000c');
do $$
declare n int; me int; last_bankrupt boolean;
begin
  select count(*), count(*) filter (where is_me) into n, me from public.leaderboard();
  assert n = current_setting('test.n_acc')::int, format('rows %s', n);
  assert me = 1, 'exactly one row is me';
  select bankrupt into last_bankrupt from public.leaderboard() order by rank desc limit 1;
  assert last_bankrupt, 'bankrupt players rank last';
  assert (public.my_rank() ->> 'rank') is not null, 'my rank';
end $$;
reset role;

-- Admin functions are refused to players
select test.as_user('00000000-0000-0000-0000-00000000000c');
select test.expect_error($$select public.admin_set_trading(1, false)$$, '%Admins only%');
select test.expect_error($$select public.admin_audit()$$, '%Admins only%');
select test.expect_error($$select * from public.admin_ledger('%')$$, '%Admins only%');
select test.expect_error($$select public.run_season_rollover()$$, '%permission denied%');
select test.expect_error($$select public.run_ledger_audit()$$, '%permission denied%');
select test.expect_error($$select * from public.audit_runs$$, '%permission denied%');
reset role;

-- Admin can pause and resume an instrument, and every action is recorded
update public.profiles set is_admin = true where display_name = 'Asha';
select test.as_user('00000000-0000-0000-0000-00000000000a');
select public.admin_set_trading((select id from public.instruments where symbol = 'ETH'), false);
do $$ begin
  assert not (select trading_enabled from public.instruments where symbol = 'ETH'), 'paused';
  assert (select count(*) from public.admin_ledger('Chitra')) > 0, 'admin sees a ledger';
  assert (public.admin_audit() ->> 'mismatches')::int = 0, 'audit clean';
end $$;
select public.admin_set_trading((select id from public.instruments where symbol = 'ETH'), true);
reset role;
do $$ begin
  assert (select count(*) from public.admin_actions) = 3, 'actions logged';
end $$;

-- Audit catches a balance that does not match the ledger
update public.accounts set cash = cash + 1
where id = (test.acc('00000000-0000-0000-0000-00000000000c')).id;
set role service_role;
do $$ begin
  assert (public.run_ledger_audit() ->> 'mismatches')::int = 1, 'mismatch flagged';
end $$;
reset role;
update public.accounts set cash = cash - 1
where id = (test.acc('00000000-0000-0000-0000-00000000000c')).id;

-- Season rollover: results, badges, reset, trust carried over
update public.seasons
set starts_at = starts_at - interval '1 month', ends_at = now() - interval '1 second'
where id = public.current_season_id();
set role service_role;
select public.run_season_rollover();
select public.run_season_rollover();  -- re-run is harmless
reset role;
do $$
declare old_id int := (select max(id) from public.seasons where status = 'closed');
begin
  assert (select count(*) from public.seasons where status = 'closed') = 1, 'one season closed';
  assert public.current_season_id() is not null and public.current_season_id() <> old_id, 'new season open';
  assert (select count(*) from public.season_results where season_id = old_id)
       = (select count(*) from public.accounts where season_id = old_id), 'results for every account';
  assert not exists (select 1 from public.accounts where season_id = old_id and status = 'active'), 'accounts closed';
  assert not exists (select 1 from public.loans where status = 'active'), 'loans closed';
  assert (select count(*) from public.badges where code = 'champion') = 1, 'one champion';
  assert exists (select 1 from public.badges b join public.profiles p on p.id = b.user_id
                 where p.display_name = 'Chitra' and b.code = 'disciplined'), 'disciplined borrower';
  assert not exists (select 1 from public.badges b join public.profiles p on p.id = b.user_id
                     where p.display_name = 'Gopal'), 'no badges when bankrupt';
end $$;

select test.as_user('00000000-0000-0000-0000-00000000000c');
select public.ensure_account();
do $$ begin
  assert (select cash from public.accounts where season_id = public.current_season_id()) = 1000, 'fresh ₹1,000';
  assert (select trust_level from public.profiles) = 2, 'trust carries over';
  assert (select count(*) from public.leaderboard((select max(id) from public.seasons where status = 'closed'))) > 1, 'past leaderboard';
  assert (select count(*) from public.badges) >= 1, 'own badges visible';
end $$;
reset role;

-- Account deletion removes the player and all their data
select test.as_user('00000000-0000-0000-0000-00000000000b');
select public.delete_my_account();
reset role;
do $$ begin
  assert not exists (select 1 from auth.users where email = 'ravi@x.in'), 'auth user gone';
  assert not exists (select 1 from public.profiles where display_name = 'Ravi'), 'profile gone';
  assert not exists (select 1 from public.accounts where user_id = '00000000-0000-0000-0000-00000000000b'), 'accounts gone';
  assert current_setting('app.purge', true) is distinct from 'on', 'purge flag not left on';
end $$;
select test.expect_error($$delete from public.ledger_entries$$, '%append-only%');
select test.ledger_ok();
