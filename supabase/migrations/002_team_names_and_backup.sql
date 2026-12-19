-- Padelworx Summer League migration 002
-- Team name editing, teammate visibility and downloadable admin backup.
-- Run this AFTER supabase/setup.sql in the Supabase SQL Editor.

begin;

-- Enforce unique team names regardless of capitalisation.
create unique index if not exists teams_name_case_insensitive_unique
  on public.teams (lower(name));

-- Replace my_team() so both teammates can see the names on their own team,
-- without exposing other teams' player details.
drop function if exists public.my_team();

create function public.my_team()
returns table (
  my_team_id uuid,
  my_team_name text,
  my_slot smallint,
  registered_players integer,
  player_one_name text,
  player_two_name text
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
    coalesce(nullif(p2.full_name, ''), p2.email)
  from public.team_members mine
  join public.teams t on t.id = mine.team_id
  left join public.team_members tm1 on tm1.team_id = t.id and tm1.slot = 1
  left join public.profiles p1 on p1.id = tm1.user_id
  left join public.team_members tm2 on tm2.team_id = t.id and tm2.slot = 2
  left join public.profiles p2 on p2.id = tm2.user_id
  where mine.user_id = auth.uid();
$$;

-- Either member of a team can rename that team. Administrators can rename any team.
-- This function checks membership/role server-side and never permits changing other data.
create or replace function public.rename_team(
  p_team_id uuid,
  p_new_name text
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text;
  v_allowed boolean;
begin
  if auth.uid() is null then
    raise exception 'Please sign in first.';
  end if;

  v_name := trim(coalesce(p_new_name, ''));
  if length(v_name) < 2 or length(v_name) > 60 then
    raise exception 'Team names must be between 2 and 60 characters.';
  end if;

  v_allowed := public.is_admin() or exists (
    select 1
    from public.team_members tm
    where tm.team_id = p_team_id
      and tm.user_id = auth.uid()
  );

  if not v_allowed then
    raise exception 'Only a member of this team or an administrator can change its name.';
  end if;

  perform 1 from public.teams t where t.id = p_team_id for update;
  if not found then
    raise exception 'Team not found.';
  end if;

  if exists (
    select 1 from public.teams t
    where t.id <> p_team_id
      and lower(t.name) = lower(v_name)
  ) then
    raise exception 'That team name is already in use. Choose a unique name.';
  end if;

  update public.teams
     set name = v_name
   where id = p_team_id;

  return v_name;
end;
$$;

-- Admin-only JSON backup of all current account, team and membership records.
-- Match results are not included because the match/results database tables
-- have not been implemented yet. Extend this function when that module is added.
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
    'backup_version', 1,
    'exported_at', now(),
    'data_scope', 'profiles, teams and team memberships; match results are not yet stored in the database',
    'teams',
      coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', t.id,
            'name', t.name,
            'created_at', t.created_at,
            'players', coalesce((
              select jsonb_agg(
                jsonb_build_object(
                  'user_id', tm.user_id,
                  'slot', tm.slot,
                  'full_name', p.full_name,
                  'email', p.email,
                  'joined_at', tm.joined_at
                ) order by tm.slot
              )
              from public.team_members tm
              join public.profiles p on p.id = tm.user_id
              where tm.team_id = t.id
            ), '[]'::jsonb)
          ) order by t.name
        )
        from public.teams t
      ), '[]'::jsonb),
    'profiles',
      coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', p.id,
            'email', p.email,
            'full_name', p.full_name,
            'role', p.role,
            'created_at', p.created_at
          ) order by p.email
        )
        from public.profiles p
      ), '[]'::jsonb)
  )
  into v_backup;

  return v_backup;
end;
$$;

revoke all on function public.my_team() from public;
revoke all on function public.rename_team(uuid, text) from public;
revoke all on function public.admin_export_backup() from public;

grant execute on function public.my_team() to authenticated;
grant execute on function public.rename_team(uuid, text) to authenticated;
grant execute on function public.admin_export_backup() to authenticated;

commit;
