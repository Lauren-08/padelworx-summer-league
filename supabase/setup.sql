-- Padelworx Summer League: authentication and team registration
-- Run this entire script in Supabase SQL Editor for the new project.
-- Safe for first setup; all player/team access is enforced with RLS and RPCs.

begin;

-- 1. Approved administrators. The first admin is pre-approved here.
create table if not exists public.admin_allowlist (
  email text primary key,
  created_at timestamptz not null default now(),
  constraint admin_allowlist_email_lowercase check (email = lower(email))
);

-- Bootstrap your first administrator AFTER running this script.
-- In the Supabase SQL Editor, run the following separately and replace the placeholder:
-- insert into public.admin_allowlist(email) values (lower('YOUR-ADMIN-EMAIL'));
-- Keep the administrator email in Supabase, not in this public GitHub repository.

-- 2. Every authenticated user gets one profile. Role is assigned by the
-- auth.users trigger and can never be supplied by public signup metadata.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique,
  full_name text,
  role text not null default 'player' check (role in ('admin', 'player')),
  created_at timestamptz not null default now()
);

-- 3. Team list. Group allocation is intentionally NOT part of this phase.
create table if not exists public.teams (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  created_at timestamptz not null default now(),
  constraint teams_name_not_blank check (length(trim(name)) > 0)
);

create unique index if not exists teams_name_case_insensitive_unique on public.teams (lower(name));

-- 4. One user can join one team; each team has exactly two available slots.
create table if not exists public.team_members (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams(id) on delete restrict,
  user_id uuid not null unique references public.profiles(id) on delete cascade,
  slot smallint not null check (slot in (1, 2)),
  joined_at timestamptz not null default now(),
  constraint team_members_unique_slot unique(team_id, slot)
);

-- 5. Admin check helper. SECURITY DEFINER avoids recursive profile RLS checks.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.role = 'admin'
  );
$$;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

-- 6. Assign profile role strictly from the server-side allowlist.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
begin
  v_email := lower(trim(coalesce(new.email, '')));
  v_name := nullif(trim(coalesce(new.raw_user_meta_data ->> 'full_name', '')), '');

  insert into public.profiles (id, email, full_name, role)
  values (
    new.id,
    v_email,
    v_name,
    case when exists (
      select 1 from public.admin_allowlist a where a.email = v_email
    ) then 'admin' else 'player' end
  )
  on conflict (id) do update
    set email = excluded.email,
        role = case when exists (
          select 1 from public.admin_allowlist a where a.email = v_email
        ) then 'admin' else public.profiles.role end;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert or update of email on auth.users
for each row execute procedure public.handle_new_auth_user();

-- Backfill profiles if an auth user already exists before this script is run.
insert into public.profiles (id, email, full_name, role)
select
  u.id,
  lower(u.email),
  nullif(trim(coalesce(u.raw_user_meta_data ->> 'full_name', '')), ''),
  case when exists (
    select 1 from public.admin_allowlist a where a.email = lower(u.email)
  ) then 'admin' else 'player' end
from auth.users u
where u.email is not null
on conflict (id) do update
  set email = excluded.email,
      role = case when excluded.role = 'admin' then 'admin' else public.profiles.role end;

-- 7. Player team allocation: one atomic transaction, locks the team row,
-- and assigns the first free slot. Two simultaneous clicks cannot overbook.
create or replace function public.join_team(p_team_id uuid)
returns table (
  joined_team_id uuid,
  joined_team_name text,
  assigned_slot smallint,
  registered_players integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_team_name text;
  v_slot smallint;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Please sign in before selecting a team.';
  end if;

  if exists (select 1 from public.team_members tm where tm.user_id = v_user_id) then
    raise exception 'You have already selected a team. Contact an administrator if this needs to change.';
  end if;

  select t.name
    into v_team_name
  from public.teams t
  where t.id = p_team_id
  for update;

  if v_team_name is null then
    raise exception 'This team is no longer available.';
  end if;

  select coalesce(max(tm.slot), 0) + 1
    into v_slot
  from public.team_members tm
  where tm.team_id = p_team_id;

  if v_slot > 2 then
    raise exception 'Both places on this team have already been taken. Please choose another team.';
  end if;

  insert into public.team_members (team_id, user_id, slot)
  values (p_team_id, v_user_id, v_slot);

  return query
  select p_team_id, v_team_name, v_slot,
         (select count(*)::integer from public.team_members tm where tm.team_id = p_team_id);
end;
$$;

-- 8. Safe player-facing list: only teams with at least one free place appear.
create or replace function public.available_teams()
returns table (
  available_team_id uuid,
  available_team_name text,
  registered_players integer,
  spaces_left integer
)
language sql
stable
security definer
set search_path = public
as $$
  select
    t.id,
    t.name,
    count(tm.id)::integer,
    (2 - count(tm.id))::integer
  from public.teams t
  left join public.team_members tm on tm.team_id = t.id
  where auth.uid() is not null
    and not exists (
      select 1 from public.team_members mine where mine.user_id = auth.uid()
    )
  group by t.id, t.name
  having count(tm.id) < 2
  order by t.name;
$$;

-- 9. Signed-in user can see their own team assignment and its occupancy.
create or replace function public.my_team()
returns table (
  my_team_id uuid,
  my_team_name text,
  my_slot smallint,
  registered_players integer
)
language sql
stable
security definer
set search_path = public
as $$
  select
    t.id,
    t.name,
    tm.slot,
    (select count(*)::integer from public.team_members x where x.team_id = t.id)
  from public.team_members tm
  join public.teams t on t.id = tm.team_id
  where tm.user_id = auth.uid();
$$;

-- 10. Admin roster gives an overview without exposing player records to other players.
create or replace function public.admin_team_roster()
returns table (
  roster_team_id uuid,
  roster_team_name text,
  registered_players integer,
  player_one_name text,
  player_one_email text,
  player_two_name text,
  player_two_email text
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
    t.id,
    t.name,
    count(tm.id)::integer,
    max(coalesce(nullif(p1.full_name, ''), p1.email)),
    max(p1.email),
    max(coalesce(nullif(p2.full_name, ''), p2.email)),
    max(p2.email)
  from public.teams t
  left join public.team_members tm on tm.team_id = t.id
  left join public.team_members tm1 on tm1.team_id = t.id and tm1.slot = 1
  left join public.profiles p1 on p1.id = tm1.user_id
  left join public.team_members tm2 on tm2.team_id = t.id and tm2.slot = 2
  left join public.profiles p2 on p2.id = tm2.user_id
  group by t.id, t.name
  order by t.name;
end;
$$;

-- 11. Admin can grant admin rights by email. Existing account is upgraded now;
-- future signups with this address become admins through the auth trigger.
create or replace function public.admin_grant_admin(p_email text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  if not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;

  v_email := lower(trim(coalesce(p_email, '')));
  if v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
    raise exception 'Enter a valid email address.';
  end if;

  insert into public.admin_allowlist(email)
  values (v_email)
  on conflict (email) do nothing;

  update public.profiles
     set role = 'admin'
   where lower(email) = v_email;

  return true;
end;
$$;

-- 12. Row Level Security. All direct team writes are admin-only.
alter table public.admin_allowlist enable row level security;
alter table public.profiles enable row level security;
alter table public.teams enable row level security;
alter table public.team_members enable row level security;

drop policy if exists "admins manage allowlist" on public.admin_allowlist;
create policy "admins manage allowlist"
on public.admin_allowlist for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

drop policy if exists "users see own profile and admins see all" on public.profiles;
create policy "users see own profile and admins see all"
on public.profiles for select
to authenticated
using (id = auth.uid() or public.is_admin());

drop policy if exists "users update own profile name" on public.profiles;
create policy "users update own profile name"
on public.profiles for update
to authenticated
using (id = auth.uid())
with check (id = auth.uid());

drop policy if exists "admins read teams" on public.teams;
create policy "admins read teams"
on public.teams for select
to authenticated
using (public.is_admin());

drop policy if exists "admins add teams" on public.teams;
create policy "admins add teams"
on public.teams for insert
to authenticated
with check (public.is_admin());

drop policy if exists "admins update teams" on public.teams;
create policy "admins update teams"
on public.teams for update
to authenticated
using (public.is_admin())
with check (public.is_admin());

drop policy if exists "admins delete empty teams" on public.teams;
create policy "admins delete empty teams"
on public.teams for delete
to authenticated
using (
  public.is_admin()
  and not exists (
    select 1 from public.team_members tm where tm.team_id = teams.id
  )
);

drop policy if exists "users see own team membership and admins see all" on public.team_members;
create policy "users see own team membership and admins see all"
on public.team_members for select
to authenticated
using (user_id = auth.uid() or public.is_admin());

-- Explicit grants; no public/anonymous access to league records.
revoke all on public.admin_allowlist from anon, authenticated;
revoke all on public.profiles from anon, authenticated;
revoke all on public.teams from anon, authenticated;
revoke all on public.team_members from anon, authenticated;

grant select on public.profiles to authenticated;
grant update(full_name) on public.profiles to authenticated;
grant select, insert, update, delete on public.teams to authenticated;
grant select on public.team_members to authenticated;

revoke all on function public.join_team(uuid) from public;
revoke all on function public.available_teams() from public;
revoke all on function public.my_team() from public;
revoke all on function public.admin_team_roster() from public;
revoke all on function public.admin_grant_admin(text) from public;

grant execute on function public.join_team(uuid) to authenticated;
grant execute on function public.available_teams() to authenticated;
grant execute on function public.my_team() to authenticated;
grant execute on function public.admin_team_roster() to authenticated;
grant execute on function public.admin_grant_admin(text) to authenticated;

commit;

-- Phase 1 deliberately has no Neon/Electric group assignment column.
-- Groups can be introduced later without changing the two-person team registration flow.
