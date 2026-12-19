-- Padelworx Summer League migration 003
-- Admin group allocation, self-arranged match results, confirmation/disputes,
-- group leaderboards and match-inclusive backups.
-- Run AFTER supabase/setup.sql and supabase/migrations/002_team_names_and_backup.sql.

begin;

alter table public.teams
  add column if not exists group_name text;

do $$
begin
  alter table public.teams
    add constraint teams_group_name_check
    check (group_name is null or group_name in ('Neon', 'Electric'));
exception when duplicate_object then
  null;
end $$;

create or replace function public.is_valid_padel_set_score(
  p_team_games smallint,
  p_opponent_games smallint
)
returns boolean
language sql
immutable
as $$
  select
    p_team_games between 0 and 7
    and p_opponent_games between 0 and 7
    and (
      (p_team_games = 6 and p_opponent_games between 0 and 4)
      or (p_team_games = 7 and p_opponent_games in (5, 6))
      or (p_opponent_games = 6 and p_team_games between 0 and 4)
      or (p_opponent_games = 7 and p_team_games in (5, 6))
    );
$$;

create table if not exists public.match_results (
  id uuid primary key default gen_random_uuid(),
  group_name text not null check (group_name in ('Neon', 'Electric')),
  submitter_team_id uuid not null references public.teams(id) on delete restrict,
  opponent_team_id uuid not null references public.teams(id) on delete restrict,
  submitted_by uuid not null references public.profiles(id) on delete restrict,
  played_on date not null,
  set1_for smallint not null,
  set1_against smallint not null,
  set2_for smallint not null,
  set2_against smallint not null,
  set3_for smallint not null,
  set3_against smallint not null,
  status text not null default 'pending_confirmation'
    check (status in ('pending_confirmation', 'confirmed', 'disputed')),
  dispute_reason text,
  responded_by uuid references public.profiles(id) on delete set null,
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  admin_updated_by uuid references public.profiles(id) on delete set null,
  constraint match_results_different_teams check (submitter_team_id <> opponent_team_id),
  constraint match_results_valid_group check (group_name in ('Neon', 'Electric')),
  constraint match_results_set1_valid check (public.is_valid_padel_set_score(set1_for, set1_against)),
  constraint match_results_set2_valid check (public.is_valid_padel_set_score(set2_for, set2_against)),
  constraint match_results_set3_valid check (public.is_valid_padel_set_score(set3_for, set3_against))
);

create unique index if not exists match_results_group_pair_once
  on public.match_results (
    least(submitter_team_id, opponent_team_id),
    greatest(submitter_team_id, opponent_team_id)
  );

create index if not exists match_results_group_status_date_idx
  on public.match_results(group_name, status, played_on desc);

alter table public.match_results enable row level security;
revoke all on public.match_results from anon, authenticated;

-- Keep the own-team view private while exposing the allocated group to its members.
drop function if exists public.my_team();
create function public.my_team()
returns table (
  my_team_id uuid,
  my_team_name text,
  my_slot smallint,
  registered_players integer,
  player_one_name text,
  player_two_name text,
  my_group_name text
)
language sql
stable
security definer
set search_path = public
as $$
  select
    t.id,
    t.name,
    mine.slot,
    (select count(*)::integer from public.team_members x where x.team_id = t.id),
    coalesce(nullif(p1.full_name, ''), p1.email),
    coalesce(nullif(p2.full_name, ''), p2.email),
    t.group_name
  from public.team_members mine
  join public.teams t on t.id = mine.team_id
  left join public.team_members tm1 on tm1.team_id = t.id and tm1.slot = 1
  left join public.profiles p1 on p1.id = tm1.user_id
  left join public.team_members tm2 on tm2.team_id = t.id and tm2.slot = 2
  left join public.profiles p2 on p2.id = tm2.user_id
  where mine.user_id = auth.uid();
$$;

create or replace function public.admin_group_roster()
returns table (
  team_id uuid,
  team_name text,
  group_name text,
  registered_players integer
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;

  return query
  select t.id, t.name, t.group_name, count(tm.id)::integer
  from public.teams t
  left join public.team_members tm on tm.team_id = t.id
  group by t.id, t.name, t.group_name
  order by t.name;
end;
$$;

create or replace function public.admin_assign_team_group(
  p_team_id uuid,
  p_group_name text
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_group text;
  v_current text;
begin
  if not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;

  v_group := nullif(trim(coalesce(p_group_name, '')), '');
  if v_group is not null and v_group not in ('Neon', 'Electric') then
    raise exception 'Choose Neon, Electric or Not allocated.';
  end if;

  select t.group_name into v_current
  from public.teams t
  where t.id = p_team_id
  for update;

  if not found then
    raise exception 'Team not found.';
  end if;

  if v_current is distinct from v_group and exists (
    select 1 from public.match_results m
    where m.submitter_team_id = p_team_id or m.opponent_team_id = p_team_id
  ) then
    raise exception 'A team cannot change groups after a match result has been submitted. Ask an administrator to resolve existing results first.';
  end if;

  update public.teams set group_name = v_group where id = p_team_id;
  return coalesce(v_group, 'Not allocated');
end;
$$;

create or replace function public.group_opponents()
returns table (
  opponent_team_id uuid,
  opponent_team_name text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_my_team uuid;
  v_my_group text;
begin
  select t.id, t.group_name into v_my_team, v_my_group
  from public.team_members tm
  join public.teams t on t.id = tm.team_id
  where tm.user_id = auth.uid();

  if v_my_team is null then
    return;
  end if;

  if v_my_group is null then
    raise exception 'Your team has not been allocated to Neon or Electric yet.';
  end if;

  return query
  select t.id, t.name
  from public.teams t
  where t.group_name = v_my_group
    and t.id <> v_my_team
    and not exists (
      select 1 from public.match_results m
      where least(m.submitter_team_id, m.opponent_team_id) = least(v_my_team, t.id)
        and greatest(m.submitter_team_id, m.opponent_team_id) = greatest(v_my_team, t.id)
    )
  order by t.name;
end;
$$;

create or replace function public.submit_match_result(
  p_opponent_team_id uuid,
  p_played_on date,
  p_set1_for smallint,
  p_set1_against smallint,
  p_set2_for smallint,
  p_set2_against smallint,
  p_set3_for smallint,
  p_set3_against smallint
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_my_team uuid;
  v_my_group text;
  v_opponent_group text;
  v_match_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Please sign in before submitting a result.';
  end if;

  select t.id, t.group_name into v_my_team, v_my_group
  from public.team_members tm
  join public.teams t on t.id = tm.team_id
  where tm.user_id = auth.uid();

  if v_my_team is null then
    raise exception 'You must be registered in a team before submitting a result.';
  end if;
  if v_my_group is null then
    raise exception 'Your team has not been allocated to a group yet.';
  end if;
  if p_opponent_team_id = v_my_team then
    raise exception 'Choose the opposing team, not your own team.';
  end if;

  select t.group_name into v_opponent_group
  from public.teams t where t.id = p_opponent_team_id;

  if not found then
    raise exception 'The opposing team could not be found.';
  end if;
  if v_opponent_group is distinct from v_my_group then
    raise exception 'You can only submit results against a team in your own group.';
  end if;
  if p_played_on is null or p_played_on > current_date then
    raise exception 'Enter the actual date the match was played.';
  end if;

  if not public.is_valid_padel_set_score(p_set1_for, p_set1_against)
     or not public.is_valid_padel_set_score(p_set2_for, p_set2_against)
     or not public.is_valid_padel_set_score(p_set3_for, p_set3_against) then
    raise exception 'Enter three valid full-set scores, for example 6–4, 4–6, 7–5.';
  end if;

  insert into public.match_results (
    group_name, submitter_team_id, opponent_team_id, submitted_by, played_on,
    set1_for, set1_against, set2_for, set2_against, set3_for, set3_against
  ) values (
    v_my_group, v_my_team, p_opponent_team_id, auth.uid(), p_played_on,
    p_set1_for, p_set1_against, p_set2_for, p_set2_against, p_set3_for, p_set3_against
  )
  returning id into v_match_id;

  return v_match_id;
exception when unique_violation then
  raise exception 'A result has already been submitted for this team pairing. If it needs correction, contact an administrator.';
end;
$$;

create or replace function public.respond_to_match_result(
  p_match_id uuid,
  p_decision text,
  p_dispute_reason text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_opponent_team uuid;
  v_status text;
begin
  if p_decision is null or p_decision not in ('confirm', 'dispute') then
    raise exception 'Choose confirm or dispute.';
  end if;

  select m.opponent_team_id, m.status
    into v_opponent_team, v_status
  from public.match_results m
  where m.id = p_match_id
  for update;

  if not found then
    raise exception 'Match result not found.';
  end if;
  if not exists (
    select 1 from public.team_members tm
    where tm.team_id = v_opponent_team and tm.user_id = auth.uid()
  ) then
    raise exception 'Only a player from the opposing team can respond to this result.';
  end if;
  if v_status <> 'pending_confirmation' then
    raise exception 'This result is no longer awaiting confirmation.';
  end if;
  if p_decision = 'dispute' and length(trim(coalesce(p_dispute_reason, ''))) < 5 then
    raise exception 'Please explain the issue (at least 5 characters) so the administrator can resolve it.';
  end if;

  update public.match_results
  set status = case when p_decision = 'confirm' then 'confirmed' else 'disputed' end,
      dispute_reason = case when p_decision = 'dispute' then trim(p_dispute_reason) else null end,
      responded_by = auth.uid(),
      responded_at = now(),
      updated_at = now()
  where id = p_match_id;

  return case when p_decision = 'confirm' then 'Result confirmed.' else 'Result disputed and sent to the administrator.' end;
end;
$$;

create or replace function public.group_leaderboard(p_group_name text)
returns table (
  team_id uuid,
  team_name text,
  player_one_name text,
  player_two_name text,
  matches_played bigint,
  wins bigint,
  losses bigint,
  sets_won bigint,
  sets_lost bigint,
  league_points bigint
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if p_group_name is null or p_group_name not in ('Neon', 'Electric') then
    raise exception 'Choose Neon or Electric.';
  end if;

  return query
  with side_rows as (
    select
      m.submitter_team_id as team_id,
      (case when (m.set1_for > m.set1_against)::integer + (m.set2_for > m.set2_against)::integer + (m.set3_for > m.set3_against)::integer >= 2 then 1 else 0 end)::integer as wins,
      ((m.set1_for > m.set1_against)::integer + (m.set2_for > m.set2_against)::integer + (m.set3_for > m.set3_against)::integer) as sets_won,
      3 - ((m.set1_for > m.set1_against)::integer + (m.set2_for > m.set2_against)::integer + (m.set3_for > m.set3_against)::integer) as sets_lost,
      case
        when (m.set1_for > m.set1_against)::integer + (m.set2_for > m.set2_against)::integer + (m.set3_for > m.set3_against)::integer = 3 then 4
        when (m.set1_for > m.set1_against)::integer + (m.set2_for > m.set2_against)::integer + (m.set3_for > m.set3_against)::integer = 2 then 3
        when (m.set1_for > m.set1_against)::integer + (m.set2_for > m.set2_against)::integer + (m.set3_for > m.set3_against)::integer = 1 then 2
        else 1
      end::integer as points
    from public.match_results m where m.status = 'confirmed' and m.group_name = p_group_name
    union all
    select
      m.opponent_team_id,
      (case when (m.set1_for < m.set1_against)::integer + (m.set2_for < m.set2_against)::integer + (m.set3_for < m.set3_against)::integer >= 2 then 1 else 0 end)::integer,
      ((m.set1_for < m.set1_against)::integer + (m.set2_for < m.set2_against)::integer + (m.set3_for < m.set3_against)::integer),
      3 - ((m.set1_for < m.set1_against)::integer + (m.set2_for < m.set2_against)::integer + (m.set3_for < m.set3_against)::integer),
      case
        when (m.set1_for < m.set1_against)::integer + (m.set2_for < m.set2_against)::integer + (m.set3_for < m.set3_against)::integer = 3 then 4
        when (m.set1_for < m.set1_against)::integer + (m.set2_for < m.set2_against)::integer + (m.set3_for < m.set3_against)::integer = 2 then 3
        when (m.set1_for < m.set1_against)::integer + (m.set2_for < m.set2_against)::integer + (m.set3_for < m.set3_against)::integer = 1 then 2
        else 1
      end
    from public.match_results m where m.status = 'confirmed' and m.group_name = p_group_name
  ), totals as (
    select
      s.team_id,
      count(*)::bigint as matches_played,
      sum(s.wins)::bigint as wins,
      (count(*) - sum(s.wins))::bigint as losses,
      sum(s.sets_won)::bigint as sets_won,
      sum(s.sets_lost)::bigint as sets_lost,
      sum(s.points)::bigint as league_points
    from side_rows s
    group by s.team_id
  )
  select
    t.id,
    t.name,
    max(case when tm1.slot = 1 then coalesce(nullif(p1.full_name, ''), p1.email) end),
    max(case when tm2.slot = 2 then coalesce(nullif(p2.full_name, ''), p2.email) end),
    coalesce(x.matches_played, 0),
    coalesce(x.wins, 0),
    coalesce(x.losses, 0),
    coalesce(x.sets_won, 0),
    coalesce(x.sets_lost, 0),
    coalesce(x.league_points, 0)
  from public.teams t
  left join totals x on x.team_id = t.id
  left join public.team_members tm1 on tm1.team_id = t.id and tm1.slot = 1
  left join public.profiles p1 on p1.id = tm1.user_id
  left join public.team_members tm2 on tm2.team_id = t.id and tm2.slot = 2
  left join public.profiles p2 on p2.id = tm2.user_id
  where t.group_name = p_group_name
  group by t.id, t.name, x.matches_played, x.wins, x.losses, x.sets_won, x.sets_lost, x.league_points
  order by coalesce(x.league_points, 0) desc, coalesce(x.wins, 0) desc,
           coalesce(x.sets_won, 0) desc, t.name;
end;
$$;

create or replace function public.league_results()
returns table (
  match_id uuid,
  group_name text,
  played_on date,
  submitter_team_id uuid,
  submitter_team_name text,
  opponent_team_id uuid,
  opponent_team_name text,
  submitter_player_name text,
  set1_for smallint,
  set1_against smallint,
  set2_for smallint,
  set2_against smallint,
  set3_for smallint,
  set3_against smallint,
  status text,
  dispute_reason text,
  submitted_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_my_group text;
begin
  select t.group_name into v_my_group
  from public.team_members tm
  join public.teams t on t.id = tm.team_id
  where tm.user_id = auth.uid()
  limit 1;

  return query
  select
    m.id, m.group_name, m.played_on,
    m.submitter_team_id, st.name,
    m.opponent_team_id, ot.name,
    coalesce(nullif(p.full_name, ''), p.email),
    m.set1_for, m.set1_against, m.set2_for, m.set2_against, m.set3_for, m.set3_against,
    m.status, m.dispute_reason, m.created_at
  from public.match_results m
  join public.teams st on st.id = m.submitter_team_id
  join public.teams ot on ot.id = m.opponent_team_id
  join public.profiles p on p.id = m.submitted_by
  where
    public.is_admin()
    or (
      v_my_group is not null and m.group_name = v_my_group and m.status = 'confirmed'
    )
    or (
      m.status <> 'confirmed'
      and exists (
        select 1 from public.team_members tm
        where tm.user_id = auth.uid()
          and tm.team_id in (m.submitter_team_id, m.opponent_team_id)
      )
    )
  order by m.played_on desc, m.created_at desc;
end;
$$;

create or replace function public.admin_match_list()
returns table (
  match_id uuid,
  group_name text,
  played_on date,
  submitter_team_id uuid,
  submitter_team_name text,
  opponent_team_id uuid,
  opponent_team_name text,
  submitter_player_name text,
  set1_for smallint,
  set1_against smallint,
  set2_for smallint,
  set2_against smallint,
  set3_for smallint,
  set3_against smallint,
  status text,
  dispute_reason text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;

  return query
  select
    m.id, m.group_name, m.played_on,
    m.submitter_team_id, st.name,
    m.opponent_team_id, ot.name,
    coalesce(nullif(p.full_name, ''), p.email),
    m.set1_for, m.set1_against, m.set2_for, m.set2_against, m.set3_for, m.set3_against,
    m.status, m.dispute_reason
  from public.match_results m
  join public.teams st on st.id = m.submitter_team_id
  join public.teams ot on ot.id = m.opponent_team_id
  join public.profiles p on p.id = m.submitted_by
  order by m.played_on desc, m.created_at desc;
end;
$$;

create or replace function public.admin_update_match_result(
  p_match_id uuid,
  p_played_on date,
  p_set1_for smallint,
  p_set1_against smallint,
  p_set2_for smallint,
  p_set2_against smallint,
  p_set3_for smallint,
  p_set3_against smallint,
  p_confirm boolean default true
)
returns text
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;
  if p_played_on is null or p_played_on > current_date then
    raise exception 'Enter a valid match date.';
  end if;
  if not public.is_valid_padel_set_score(p_set1_for, p_set1_against)
     or not public.is_valid_padel_set_score(p_set2_for, p_set2_against)
     or not public.is_valid_padel_set_score(p_set3_for, p_set3_against) then
    raise exception 'Enter three valid full-set scores.';
  end if;

  update public.match_results
  set played_on = p_played_on,
      set1_for = p_set1_for, set1_against = p_set1_against,
      set2_for = p_set2_for, set2_against = p_set2_against,
      set3_for = p_set3_for, set3_against = p_set3_against,
      status = case when p_confirm then 'confirmed' else status end,
      dispute_reason = case when p_confirm then null else dispute_reason end,
      responded_by = case when p_confirm then auth.uid() else responded_by end,
      responded_at = case when p_confirm then now() else responded_at end,
      admin_updated_by = auth.uid(),
      updated_at = now()
  where id = p_match_id;

  if not found then
    raise exception 'Match result not found.';
  end if;
  return 'Match result updated.';
end;
$$;

-- Extend JSON backup so group allocations and all submitted match results travel with it.
create or replace function public.admin_export_backup()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_backup jsonb;
begin
  if not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;

  select jsonb_build_object(
    'application', 'Padelworx Summer League',
    'backup_version', 2,
    'exported_at', now(),
    'data_scope', 'profiles, teams, memberships, group allocations and match results',
    'teams', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', t.name, 'group', t.group_name, 'created_at', t.created_at,
        'players', coalesce((
          select jsonb_agg(jsonb_build_object(
            'user_id', tm.user_id, 'slot', tm.slot,
            'full_name', p.full_name, 'email', p.email, 'joined_at', tm.joined_at
          ) order by tm.slot)
          from public.team_members tm
          join public.profiles p on p.id = tm.user_id
          where tm.team_id = t.id
        ), '[]'::jsonb)
      ) order by t.name)
      from public.teams t
    ), '[]'::jsonb),
    'profiles', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'email', p.email, 'full_name', p.full_name,
        'role', p.role, 'created_at', p.created_at
      ) order by p.email)
      from public.profiles p
    ), '[]'::jsonb),
    'match_results', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', m.id, 'group', m.group_name,
        'submitter_team_id', m.submitter_team_id, 'submitter_team', st.name,
        'opponent_team_id', m.opponent_team_id, 'opponent_team', ot.name,
        'submitted_by', m.submitted_by, 'played_on', m.played_on,
        'sets', jsonb_build_array(
          jsonb_build_array(m.set1_for, m.set1_against),
          jsonb_build_array(m.set2_for, m.set2_against),
          jsonb_build_array(m.set3_for, m.set3_against)
        ),
        'status', m.status, 'dispute_reason', m.dispute_reason,
        'created_at', m.created_at, 'updated_at', m.updated_at
      ) order by m.played_on, m.created_at)
      from public.match_results m
      join public.teams st on st.id = m.submitter_team_id
      join public.teams ot on ot.id = m.opponent_team_id
    ), '[]'::jsonb)
  )
  into v_backup;

  return v_backup;
end;
$$;

revoke all on function public.my_team() from public;
revoke all on function public.admin_group_roster() from public;
revoke all on function public.admin_assign_team_group(uuid, text) from public;
revoke all on function public.group_opponents() from public;
revoke all on function public.submit_match_result(uuid, date, smallint, smallint, smallint, smallint, smallint, smallint) from public;
revoke all on function public.respond_to_match_result(uuid, text, text) from public;
revoke all on function public.group_leaderboard(text) from public;
revoke all on function public.league_results() from public;
revoke all on function public.admin_match_list() from public;
revoke all on function public.admin_update_match_result(uuid, date, smallint, smallint, smallint, smallint, smallint, smallint, boolean) from public;
revoke all on function public.admin_export_backup() from public;

grant execute on function public.my_team() to authenticated;
grant execute on function public.admin_group_roster() to authenticated;
grant execute on function public.admin_assign_team_group(uuid, text) to authenticated;
grant execute on function public.group_opponents() to authenticated;
grant execute on function public.submit_match_result(uuid, date, smallint, smallint, smallint, smallint, smallint, smallint) to authenticated;
grant execute on function public.respond_to_match_result(uuid, text, text) to authenticated;
grant execute on function public.group_leaderboard(text) to authenticated;
grant execute on function public.league_results() to authenticated;
grant execute on function public.admin_match_list() to authenticated;
grant execute on function public.admin_update_match_result(uuid, date, smallint, smallint, smallint, smallint, smallint, smallint, boolean) to authenticated;
grant execute on function public.admin_export_backup() to authenticated;

commit;
