-- Phase 2c tests: friend leagues.
\set ON_ERROR_STOP 1

update public.game_settings set value = 0 where key = 'market_sim';
select test.set_price('BTC', 7000000);
select test.set_price('ETH', 250000);

select test.new_player('00000000-0000-0000-0000-000000000091', 'Meera');
select test.new_player('00000000-0000-0000-0000-000000000092', 'Nikhil');
select test.new_player('00000000-0000-0000-0000-000000000093', 'Omar');
-- A player who signed up but has not opened this season's account yet
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
values ('00000000-0000-0000-0000-000000000094', 'pooja@x.in', now(), '{"display_name":"Pooja","adult_confirmed":true}');

-- 1. Create: name rules, a 10-character hex code, creator is owner
select test.as_user('00000000-0000-0000-0000-000000000091');
select test.expect_error($$select public.create_league('  x ')$$, '%3 to 40 characters%');
create temp table lg as select * from public.create_league('  Hostel   Traders ');
grant select on lg to authenticated;
do $$
declare l public.leagues := (select l from lg l);
begin
  assert l.name = 'Hostel Traders', format('name tidied: %s', l.name);
  assert l.code ~ '^[0-9A-F]{10}$', format('code %s', l.code);
  assert (select role from public.league_members where league_id = l.id) = 'owner', 'creator owns it';
end $$;
select public.place_order((select id from public.instruments where symbol = 'BTC'), 'buy', null, 500);
reset role;

-- 2. Join with the code (any case, with spaces or dashes); joining twice is harmless
select test.as_user('00000000-0000-0000-0000-000000000092');
do $$
declare
  c text := (select code from lg);
  p jsonb := public.league_preview(lower(substr(c, 1, 5)) || '-' || substr(c, 6));
  r jsonb := public.join_league(lower(substr(c, 1, 5)) || ' - ' || substr(c, 6));
begin
  assert p ->> 'name' = 'Hostel Traders' and (p ->> 'members')::int = 1 and not (p ->> 'is_member')::boolean, format('preview %s', p);
  assert (r ->> 'league_id')::bigint = (select id from lg), format('joined %s', r);
  r := public.join_league(c);
  assert (r ->> 'already')::boolean, 'already a member';
end $$;
reset role;
select test.as_user('00000000-0000-0000-0000-000000000094');
do $$ begin
  perform public.join_league((select code from lg));
end $$;
reset role;

-- 3. Board: members only, ranked by net worth, players who have not started last
select test.as_user('00000000-0000-0000-0000-000000000092');
do $$
declare b record;
begin
  select * into b from public.league_board((select id from lg)) where display_name = 'Pooja';
  assert not b.started and b.rank = 3, format('not started ranks last: %s', b);
  select * into b from public.league_board((select id from lg)) where is_me;
  assert b.display_name = 'Nikhil' and b.role = 'member' and b.started, 'my row';
  assert (select count(*) from public.league_board((select id from lg))) = 3, 'three members';
  assert (select count(*) from public.league_members) = 1, 'sees only own membership rows';
  assert (select count(*) from public.leagues) = 1, 'sees leagues it is in';
  assert (select members from public.my_leagues()) = 3, 'member count';
end $$;
reset role;
select test.as_user('00000000-0000-0000-0000-000000000093');
select test.expect_error($$select * from public.league_board((select id from lg))$$, '%not in that league%');
do $$ begin
  assert (select count(*) from public.leagues) = 0, 'outsider sees no leagues';
end $$;
select test.expect_error($$insert into public.league_members (league_id, user_id) select id, auth.uid() from lg$$, '%permission denied%');

-- 4. Wrong codes are rate-limited, even for the right code afterwards
reset role;
update public.game_settings set value = 3 where key = 'league_join_attempts';
select test.as_user('00000000-0000-0000-0000-000000000093');
do $$
declare r jsonb;
begin
  r := public.join_league('0000000000');
  assert r ->> 'error' like 'No league%', format('wrong code %s', r);
  perform public.join_league('0000000001');
  perform public.league_preview('0000000002');
  r := public.join_league((select code from lg));
  assert r ->> 'error' like 'Too many%', format('rate limited %s', r);
end $$;
reset role;
update public.game_settings set value = 20 where key = 'league_join_attempts';

-- 5. Only the owner removes members, by member id
select test.as_user('00000000-0000-0000-0000-000000000092');
select test.expect_error($$select public.remove_league_member((select member_id from public.league_board((select id from lg)) where display_name = 'Pooja'))$$, '%Only the league owner%');
reset role;
select test.as_user('00000000-0000-0000-0000-000000000091');
select public.remove_league_member((select member_id from public.league_board((select id from lg)) where display_name = 'Pooja'));
select test.expect_error($$select public.remove_league_member((select member_id from public.league_board((select id from lg)) where is_me))$$, '%use Leave%');
reset role;

-- 6. The owner leaving hands the league on; the last one out removes it
select test.as_user('00000000-0000-0000-0000-000000000091');
select public.leave_league((select id from lg));
select test.expect_error($$select public.leave_league((select id from lg))$$, '%not in that league%');
reset role;
do $$ begin
  assert (select role from public.league_members m join public.profiles p on p.id = m.user_id
          where p.display_name = 'Nikhil') = 'owner', 'ownership passed on';
end $$;
select test.as_user('00000000-0000-0000-0000-000000000092');
select public.leave_league((select id from lg));
reset role;
do $$ begin
  assert not exists (select 1 from public.leagues where id = (select id from lg)), 'empty league removed';
end $$;

-- 7. Deleting an account removes its memberships and passes ownership on
update public.game_settings set value = 2 where key = 'max_leagues_per_player';
select test.as_user('00000000-0000-0000-0000-000000000093');
select public.create_league('Omar League');
select public.create_league('Second');
select test.expect_error($$select public.create_league('Third')$$, '%at most 2 leagues%');
reset role;
create temp table omar_code as select code from public.leagues where name = 'Omar League';
grant select on omar_code to authenticated;
select test.as_user('00000000-0000-0000-0000-000000000092');
do $$ begin
  assert public.join_league((select code from omar_code)) ? 'league_id', 'Nikhil joins';
end $$;
reset role;
select test.as_user('00000000-0000-0000-0000-000000000093');
select public.delete_my_account();
reset role;
update public.game_settings set value = 5 where key = 'max_leagues_per_player';
do $$ begin
  assert (select role from public.league_members m join public.leagues l on l.id = m.league_id
          where l.name = 'Omar League') = 'owner', 'Nikhil owns Omar League now';
  assert not exists (select 1 from public.leagues where name = 'Second'), 'league with no one left is gone';
end $$;
select test.ledger_ok();
