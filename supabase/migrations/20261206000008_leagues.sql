-- Phase 2c: private friend leagues (FR-23). A league is a private leaderboard over the
-- normal season: same game money, same rules, ranked among the people who joined with the
-- invite code. Badges and titles only; nothing of value is at stake.

insert into public.game_settings (key, value, note) values
  ('max_leagues_per_player', 5,  'Leagues one player can be in'),
  ('max_league_members',     50, 'Players in one league'),
  ('league_join_attempts',   20, 'Wrong invite codes allowed per player per hour')
on conflict (key) do nothing;

create table public.leagues (
  id         bigserial primary key,
  name       text not null check (char_length(name) between 3 and 40),
  code       text not null unique check (code ~ '^[0-9A-F]{10}$'),
  created_at timestamptz not null default now()
);

create table public.league_members (
  id        bigserial primary key,
  league_id bigint not null references public.leagues (id) on delete cascade,
  user_id   uuid not null references public.profiles (id) on delete cascade,
  role      text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  unique (league_id, user_id)
);
create index league_members_user_idx on public.league_members (user_id);
create unique index league_one_owner on public.league_members (league_id) where role = 'owner';

-- Failed invite-code attempts, to stop guessing.
create table public.league_join_attempts (
  id      bigserial primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  at      timestamptz not null default now()
);
create index league_join_attempts_idx on public.league_join_attempts (user_id, at desc);

-- When a member leaves (or deletes their account), an empty league is removed and a league
-- that lost its owner passes to the longest-standing member.
create function public._league_member_gone() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.league_members where league_id = old.league_id) then
    delete from public.leagues where id = old.league_id;
  elsif old.role = 'owner' then
    update public.league_members set role = 'owner'
    where id = (select id from public.league_members where league_id = old.league_id
                order by joined_at, id limit 1);
  end if;
  return null;
end $$;

create trigger league_member_gone after delete on public.league_members
  for each row execute function public._league_member_gone();

alter table public.leagues              enable row level security;
alter table public.league_members       enable row level security;
alter table public.league_join_attempts enable row level security;
create policy "own memberships" on public.league_members for select to authenticated
  using (user_id = (select auth.uid()));
create policy "my leagues" on public.leagues for select to authenticated
  using (id in (select league_id from public.league_members where user_id = (select auth.uid())));
revoke all on public.leagues, public.league_members, public.league_join_attempts from anon, authenticated;
grant select on public.leagues, public.league_members to authenticated;

-- ---------------------------------------------------------------------------
-- Player entry points
-- ---------------------------------------------------------------------------
create function public._require_player() returns uuid
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  if not exists (select 1 from auth.users where id = auth.uid() and email_confirmed_at is not null) then
    raise exception 'Verify your email before playing';
  end if;
  return auth.uid();
end $$;

create function public.create_league(p_name text) returns public.leagues
language plpgsql security definer set search_path = '' as $$
declare
  v_uid    uuid := public._require_player();
  v_name   text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_league public.leagues;
begin
  if char_length(v_name) < 3 or char_length(v_name) > 40 then
    raise exception 'League name must be 3 to 40 characters';
  end if;
  perform 1 from public.profiles where id = v_uid for update;  -- one create/join at a time
  if (select count(*) from public.league_members where user_id = v_uid) >= public.setting('max_leagues_per_player') then
    raise exception 'You can be in at most % leagues', public.setting('max_leagues_per_player');
  end if;
  loop
    begin
      -- 40 random bits from the strong UUID generator; guessing is also rate-limited.
      insert into public.leagues (name, code)
      values (v_name, upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)))
      returning * into v_league;
      exit;
    exception when unique_violation then
      -- extremely rare: draw another code
    end;
  end loop;
  insert into public.league_members (league_id, user_id, role) values (v_league.id, v_uid, 'owner');
  return v_league;
end $$;

-- Returns {league_id, name} on success or {error} (an error is not raised, so the failed
-- attempt is still recorded for the rate limit).
create function public.join_league(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid    uuid := public._require_player();
  v_code   text := upper(regexp_replace(coalesce(p_code, ''), '[^0-9A-Fa-f]', '', 'g'));
  v_league public.leagues;
begin
  perform 1 from public.profiles where id = v_uid for update;
  if (select count(*) from public.league_join_attempts
      where user_id = v_uid and at > now() - interval '1 hour') >= public.setting('league_join_attempts') then
    return jsonb_build_object('error', 'Too many wrong codes. Try again in an hour.');
  end if;

  select * into v_league from public.leagues where code = v_code for update;
  if not found then
    insert into public.league_join_attempts (user_id) values (v_uid);
    return jsonb_build_object('error', 'No league has that invite code.');
  end if;
  if exists (select 1 from public.league_members where league_id = v_league.id and user_id = v_uid) then
    return jsonb_build_object('league_id', v_league.id, 'name', v_league.name, 'already', true);
  end if;
  if (select count(*) from public.league_members where user_id = v_uid) >= public.setting('max_leagues_per_player') then
    return jsonb_build_object('error', format('You can be in at most %s leagues.', public.setting('max_leagues_per_player')));
  end if;
  if (select count(*) from public.league_members where league_id = v_league.id) >= public.setting('max_league_members') then
    return jsonb_build_object('error', 'That league is full.');
  end if;
  insert into public.league_members (league_id, user_id) values (v_league.id, v_uid);
  return jsonb_build_object('league_id', v_league.id, 'name', v_league.name);
end $$;

-- What an invite code points to, before joining (name and size only).
create function public.league_preview(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid  uuid := public._require_player();
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '[^0-9A-Fa-f]', '', 'g'));
  v_l    public.leagues;
begin
  if (select count(*) from public.league_join_attempts
      where user_id = v_uid and at > now() - interval '1 hour') >= public.setting('league_join_attempts') then
    return jsonb_build_object('error', 'Too many wrong codes. Try again in an hour.');
  end if;
  select * into v_l from public.leagues where code = v_code;
  if not found then
    insert into public.league_join_attempts (user_id) values (v_uid);
    return jsonb_build_object('error', 'No league has that invite code.');
  end if;
  return jsonb_build_object(
    'name', v_l.name,
    'members', (select count(*) from public.league_members where league_id = v_l.id),
    'is_member', exists (select 1 from public.league_members where league_id = v_l.id and user_id = v_uid));
end $$;

create function public.leave_league(p_league_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_player();
begin
  perform 1 from public.leagues where id = p_league_id for update;
  delete from public.league_members where league_id = p_league_id and user_id = v_uid;
  if not found then
    raise exception 'You are not in that league';
  end if;
end $$;

-- The owner can remove a member (by the member id shown on the board, never a user id).
create function public.remove_league_member(p_member_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_player();
  v_m   public.league_members;
begin
  select * into v_m from public.league_members where id = p_member_id;
  if not found or not exists (select 1 from public.league_members
                              where league_id = v_m.league_id and user_id = v_uid and role = 'owner') then
    raise exception 'Only the league owner can remove members';
  end if;
  if v_m.user_id = v_uid then
    raise exception 'To leave your own league, use Leave';
  end if;
  perform 1 from public.leagues where id = v_m.league_id for update;
  delete from public.league_members where id = p_member_id;
end $$;

create function public.my_leagues()
returns table (league_id bigint, name text, code text, role text, members bigint, my_rank bigint)
language sql stable security definer set search_path = '' as $$
  with mine as (
    select m.league_id, m.role from public.league_members m where m.user_id = auth.uid()
  ), board as (
    select m.league_id, m.user_id,
           rank() over (partition by m.league_id
                        order by (a.id is null), a.status = 'bankrupt', public._net_worth(a.id) desc nulls last) as rank
    from public.league_members m
    left join public.accounts a on a.user_id = m.user_id and a.season_id = public.current_season_id()
    where m.league_id in (select league_id from mine)
  )
  select l.id, l.name, l.code, mine.role,
         (select count(*) from public.league_members x where x.league_id = l.id),
         (select b.rank from board b where b.league_id = l.id and b.user_id = auth.uid())
  from mine join public.leagues l on l.id = mine.league_id
  order by l.name
$$;

-- League leaderboard for the current season (live) or a closed one (stored results).
-- Members only. Shows display names and net worth, nothing else about other players.
create function public.league_board(p_league_id bigint, p_season_id int default null)
returns table (rank bigint, member_id bigint, display_name text, role text, net_worth numeric,
               bankrupt boolean, started boolean, is_me boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_season public.seasons;
begin
  if not exists (select 1 from public.league_members m where m.league_id = p_league_id and m.user_id = auth.uid()) then
    raise exception 'You are not in that league';
  end if;
  select * into v_season from public.seasons where id = coalesce(p_season_id, public.current_season_id());
  if not found then
    return;
  end if;
  if v_season.status = 'closed' then
    return query
      select rank() over (order by (r.account_id is null), r.bankrupt, r.net_worth desc nulls last),
             m.id, p.display_name, m.role, r.net_worth, coalesce(r.bankrupt, false),
             r.account_id is not null, m.user_id = auth.uid()
      from public.league_members m
      join public.profiles p on p.id = m.user_id
      left join public.season_results r on r.user_id = m.user_id and r.season_id = v_season.id
      where m.league_id = p_league_id
      order by 1, 3;
  else
    return query
      with nw as (
        select m.id, p.display_name, m.role, m.user_id, a.id as account_id,
               case when a.id is not null then public._net_worth(a.id) end as net_worth,
               coalesce(a.status = 'bankrupt', false) as bankrupt
        from public.league_members m
        join public.profiles p on p.id = m.user_id
        left join public.accounts a on a.user_id = m.user_id and a.season_id = v_season.id
        where m.league_id = p_league_id
      )
      select rank() over (order by (nw.account_id is null), nw.bankrupt, nw.net_worth desc nulls last),
             nw.id, nw.display_name, nw.role, nw.net_worth, nw.bankrupt,
             nw.account_id is not null, nw.user_id = auth.uid()
      from nw
      order by 1, 3;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Function privileges: deny by default, then grant only player entry points.
-- ---------------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.setting(text) to anon, authenticated;
grant execute on function public.current_season_id() to anon, authenticated;
grant execute on function public.ensure_account() to authenticated;
grant execute on function public.place_order(int, text, numeric, numeric) to authenticated;
grant execute on function public.place_pending_order(int, text, text, numeric, numeric, numeric) to authenticated;
grant execute on function public.cancel_pending_order(bigint) to authenticated;
grant execute on function public.my_summary() to authenticated;
grant execute on function public.my_state() to authenticated;
grant execute on function public.market_feed(timestamptz) to authenticated;
grant execute on function public.market_overview() to authenticated;
grant execute on function public.market_candles(int, int, int) to authenticated;
grant execute on function public.loan_quote(numeric, int, text) to authenticated;
grant execute on function public.take_loan(numeric, int, text) to authenticated;
grant execute on function public.repay_loan(bigint, numeric) to authenticated;
grant execute on function public.my_borrow_limit() to authenticated;
grant execute on function public.leaderboard(int, int) to authenticated;
grant execute on function public.my_rank() to authenticated;
grant execute on function public.admin_set_trading(int, boolean) to authenticated;
grant execute on function public.admin_audit() to authenticated;
grant execute on function public.admin_audit_runs(int) to authenticated;
grant execute on function public.admin_ledger(text, int) to authenticated;
grant execute on function public.delete_my_account() to authenticated;
grant execute on function public.my_season_report(int) to authenticated;
grant execute on function public.my_seasons() to authenticated;
grant execute on function public.my_credit() to authenticated;
grant execute on function public.create_league(text) to authenticated;
grant execute on function public.join_league(text) to authenticated;
grant execute on function public.league_preview(text) to authenticated;
grant execute on function public.leave_league(bigint) to authenticated;
grant execute on function public.remove_league_member(bigint) to authenticated;
grant execute on function public.my_leagues() to authenticated;
grant execute on function public.league_board(bigint, int) to authenticated;
grant execute on function public.run_daily_bank(date) to service_role;
grant execute on function public.run_liquidations() to service_role;
grant execute on function public.run_season_rollover() to service_role;
grant execute on function public.run_ledger_audit() to service_role;
grant execute on function public.run_price_prune() to service_role;
