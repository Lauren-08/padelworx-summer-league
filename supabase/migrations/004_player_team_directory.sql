-- Padelworx Summer League 2027 migration 004
-- Authenticated player directory: team names, registered player names and groups.
-- Run AFTER migrations 002 and 003 in the Supabase SQL Editor.

begin;

create or replace function public.player_team_directory()
returns table (
  directory_team_id uuid,
  directory_team_name text,
  directory_group_name text,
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
    t.group_name,
    count(distinct tm.id)::integer,
    nullif(btrim(p1.full_name), ''),
    nullif(btrim(p2.full_name), '')
  from public.teams t
  left join public.team_members tm
    on tm.team_id = t.id
  left join public.team_members tm1
    on tm1.team_id = t.id and tm1.slot = 1
  left join public.profiles p1
    on p1.id = tm1.user_id
  left join public.team_members tm2
    on tm2.team_id = t.id and tm2.slot = 2
  left join public.profiles p2
    on p2.id = tm2.user_id
  where auth.uid() is not null
  group by t.id, t.name, t.group_name, p1.full_name, p2.full_name
  having count(distinct tm.id) > 0
  order by
    case t.group_name
      when 'Neon' then 1
      when 'Electric' then 2
      else 3
    end,
    lower(t.name);
$$;

-- The directory intentionally returns names only, never email addresses or profile IDs.
-- It is available to signed-in league members, not anonymous website visitors.
revoke all on function public.player_team_directory() from public, anon, authenticated;
grant execute on function public.player_team_directory() to authenticated;

commit;
