-- Padelworx Summer League migration 006
-- Administrator-managed player assignment and team transfers.
-- Run AFTER setup.sql and migrations 002, 003, 004 and 005.

begin;

-- Give administrators a complete roster of registered player accounts,
-- including players who have not yet selected a team.
create or replace function public.admin_player_roster()
returns table (
  player_user_id uuid,
  player_name text,
  player_email text,
  current_team_id uuid,
  current_team_name text,
  current_slot smallint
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
    p.id,
    coalesce(nullif(p.full_name, ''), p.email),
    p.email,
    tm.team_id,
    t.name,
    tm.slot
  from public.profiles p
  left join public.team_members tm on tm.user_id = p.id
  left join public.teams t on t.id = tm.team_id
  where p.role = 'player' or tm.id is not null
  order by coalesce(t.name, 'zzz'), tm.slot nulls last, p.email;
end;
$$;

-- Move an existing team member or assign an unallocated player to a team.
-- A destination can never exceed two members. Moves are blocked once either
-- affected team has a match result, to protect recorded league history.
create or replace function public.admin_move_team_member(
  p_user_id uuid,
  p_target_team_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_source_team_id uuid;
  v_locked_source_team_id uuid;
  v_membership_id uuid;
  v_target_name text;
  v_player_name text;
  v_target_count integer;
  v_target_slot smallint;
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;

  if p_user_id is null or p_target_team_id is null then
    raise exception 'Choose a player and a destination team.';
  end if;

  -- Serialize administrative changes to the same player.
  perform 1
  from public.profiles p
  where p.id = p_user_id
  for update;

  if not found then
    raise exception 'The selected player account could not be found.';
  end if;

  select coalesce(nullif(p.full_name, ''), p.email)
    into v_player_name
  from public.profiles p
  where p.id = p_user_id;

  select tm.team_id
    into v_source_team_id
  from public.team_members tm
  where tm.user_id = p_user_id;

  if v_source_team_id = p_target_team_id then
    raise exception 'This player is already assigned to that team.';
  end if;

  if not exists (
    select 1 from public.teams t where t.id = p_target_team_id
  ) then
    raise exception 'The destination team could not be found.';
  end if;

  -- Lock source and destination in a consistent order to reduce deadlocks.
  perform t.id
  from public.teams t
  where t.id = p_target_team_id
     or (v_source_team_id is not null and t.id = v_source_team_id)
  order by t.id
  for update;

  select t.name
    into v_target_name
  from public.teams t
  where t.id = p_target_team_id;

  -- Re-read membership after team locks. If a player joined a team while
  -- this operation was waiting, stop and ask the administrator to refresh.
  select tm.id, tm.team_id
    into v_membership_id, v_locked_source_team_id
  from public.team_members tm
  where tm.user_id = p_user_id
  for update;

  if v_locked_source_team_id is distinct from v_source_team_id then
    raise exception 'This player''s team allocation changed. Refresh the team list and try again.';
  end if;

  if exists (
    select 1
    from public.match_results mr
    where mr.submitter_team_id = p_target_team_id
       or mr.opponent_team_id = p_target_team_id
       or (
         v_source_team_id is not null
         and (
           mr.submitter_team_id = v_source_team_id
           or mr.opponent_team_id = v_source_team_id
         )
       )
  ) then
    raise exception 'This player cannot be moved because the source or destination team already has a recorded match result.';
  end if;

  select count(*)::integer
    into v_target_count
  from public.team_members tm
  where tm.team_id = p_target_team_id;

  if v_target_count >= 2 then
    raise exception 'The destination team is already full. Each team can have only two players.';
  end if;

  -- Fill the first free slot, including when slot 1 is empty and slot 2 is used.
  select case
    when exists (
      select 1 from public.team_members tm
      where tm.team_id = p_target_team_id and tm.slot = 1
    ) then 2::smallint
    else 1::smallint
  end
  into v_target_slot;

  if v_membership_id is null then
    insert into public.team_members (team_id, user_id, slot, joined_at)
    values (p_target_team_id, p_user_id, v_target_slot, now());
  else
    update public.team_members
       set team_id = p_target_team_id,
           slot = v_target_slot,
           joined_at = now()
     where id = v_membership_id;
  end if;

  return;
end;
$$;

revoke all on function public.admin_player_roster() from public;
revoke all on function public.admin_move_team_member(uuid, uuid) from public;

grant execute on function public.admin_player_roster() to authenticated;
grant execute on function public.admin_move_team_member(uuid, uuid) to authenticated;

commit;
