-- Padelworx Summer League migration 007
-- Secure, single-use partner invitations for two-player teams.
-- Run AFTER supabase/setup.sql and migrations 002 through 006.

begin;

create table if not exists public.team_invites (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams(id) on delete cascade,
  created_by uuid not null references public.profiles(id) on delete cascade,
  invite_token uuid not null unique default gen_random_uuid(),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  redeemed_by uuid references public.profiles(id) on delete set null,
  redeemed_at timestamptz,
  revoked_at timestamptz,
  constraint team_invites_expiry_check check (expires_at > created_at)
);

create unique index if not exists team_invites_one_active_per_team
  on public.team_invites(team_id)
  where redeemed_at is null and revoked_at is null;

alter table public.team_invites enable row level security;
revoke all on public.team_invites from anon, authenticated;

-- A team member can create (or reuse) one active invitation while the team
-- has exactly one registered member. Invitations expire after seven days.
create or replace function public.create_team_invite()
returns table (
  invite_token uuid,
  team_name text,
  expires_at timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_team_id uuid;
  v_team_name text;
  v_member_count integer;
  v_token uuid;
  v_expiry timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Please sign in before inviting a partner.';
  end if;

  select tm.team_id
    into v_team_id
  from public.team_members tm
  where tm.user_id = auth.uid();

  if v_team_id is null then
    raise exception 'Join a team before inviting a partner.';
  end if;

  perform 1
  from public.teams t
  where t.id = v_team_id
  for update;

  select t.name
    into v_team_name
  from public.teams t
  where t.id = v_team_id;

  select count(*)::integer
    into v_member_count
  from public.team_members tm
  where tm.team_id = v_team_id;

  if v_member_count <> 1 then
    raise exception 'Partner invitations are available only while your team has one registered player.';
  end if;

  update public.team_invites ti
     set revoked_at = now()
   where ti.team_id = v_team_id
     and ti.redeemed_at is null
     and ti.revoked_at is null
     and ti.expires_at <= now();

  select ti.invite_token, ti.expires_at
    into v_token, v_expiry
  from public.team_invites ti
  where ti.team_id = v_team_id
    and ti.redeemed_at is null
    and ti.revoked_at is null
    and ti.expires_at > now()
  order by ti.created_at desc
  limit 1
  for update;

  if v_token is null then
    insert into public.team_invites(team_id, created_by, expires_at)
    values (v_team_id, auth.uid(), now() + interval '7 days')
    returning team_invites.invite_token, team_invites.expires_at
      into v_token, v_expiry;
  end if;

  return query select v_token, v_team_name, v_expiry;
end;
$$;

-- A registered or newly registered player can accept a valid invite.
-- The account may join only one team, the team may have only two members,
-- and the inviter must still belong to the invited team.
create or replace function public.redeem_team_invite(p_invite_token uuid)
returns table (
  joined_team_id uuid,
  joined_team_name text,
  registered_players integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_team_id uuid;
  v_invite_id uuid;
  v_created_by uuid;
  v_team_name text;
  v_member_count integer;
  v_slot smallint;
begin
  if auth.uid() is null then
    raise exception 'Please sign in before accepting a team invitation.';
  end if;

  select ti.id, ti.team_id
    into v_invite_id, v_team_id
  from public.team_invites ti
  where ti.invite_token = p_invite_token;

  if v_invite_id is null then
    raise exception 'This invitation link is not valid.';
  end if;

  -- Team lock order matches create_team_invite and the normal team join flow.
  -- Lock the team before the recipient profile so this transaction uses the
  -- same team-then-membership order as a normal join_team operation.
  perform 1
  from public.teams t
  where t.id = v_team_id
  for update;

  if not exists (
    select 1 from public.profiles p where p.id = auth.uid()
  ) then
    raise exception 'Your player profile could not be found.';
  end if;

  select ti.created_by
    into v_created_by
  from public.team_invites ti
  where ti.id = v_invite_id
    and ti.invite_token = p_invite_token
    and ti.redeemed_at is null
    and ti.revoked_at is null
    and ti.expires_at > now()
  for update;

  if not found then
    raise exception 'This invitation has expired, has already been used, or is no longer available.';
  end if;

  if not exists (
    select 1
    from public.team_members tm
    where tm.team_id = v_team_id
      and tm.user_id = v_created_by
  ) then
    raise exception 'The player who created this invitation is no longer registered on that team.';
  end if;

  if exists (
    select 1
    from public.team_members tm
    where tm.user_id = auth.uid()
  ) then
    raise exception 'You already belong to a team. Contact an administrator if your allocation needs to change.';
  end if;

  select count(*)::integer
    into v_member_count
  from public.team_members tm
  where tm.team_id = v_team_id;

  if v_member_count >= 2 then
    raise exception 'This team is already full. Ask your partner to check the team registration.';
  end if;

  select t.name
    into v_team_name
  from public.teams t
  where t.id = v_team_id;

  select case
    when exists (
      select 1 from public.team_members tm
      where tm.team_id = v_team_id and tm.slot = 1
    ) then 2::smallint
    else 1::smallint
  end
  into v_slot;

  -- Mark the invite as redeemed before inserting the second member. The
  -- membership trigger below revokes any other unused invitation for a full team.
  update public.team_invites
     set redeemed_by = auth.uid(),
         redeemed_at = now()
   where id = v_invite_id;

  begin
    insert into public.team_members(team_id, user_id, slot)
    values (v_team_id, auth.uid(), v_slot);
  exception
    when unique_violation then
      raise exception 'This account has already joined a team. Contact an administrator if your allocation needs to change.';
  end;

  return query
  select v_team_id, v_team_name,
         (select count(*)::integer
            from public.team_members tm
           where tm.team_id = v_team_id);
end;
$$;

-- If a normal team selection or an administrator move fills a team,
-- immediately revoke any unused partner invitation for that team.
create or replace function public.revoke_full_team_invites()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_team_id uuid;
  v_old_team_id uuid;
begin
  if tg_op = 'DELETE' then
    v_team_id := old.team_id;
  else
    v_team_id := new.team_id;
    if tg_op = 'UPDATE' then
      v_old_team_id := old.team_id;
    end if;
  end if;

  if v_team_id is not null
     and (select count(*) from public.team_members tm where tm.team_id = v_team_id) >= 2 then
    update public.team_invites ti
       set revoked_at = now()
     where ti.team_id = v_team_id
       and ti.redeemed_at is null
       and ti.revoked_at is null;
  end if;

  if v_old_team_id is not null and v_old_team_id <> v_team_id
     and (select count(*) from public.team_members tm where tm.team_id = v_old_team_id) >= 2 then
    update public.team_invites ti
       set revoked_at = now()
     where ti.team_id = v_old_team_id
       and ti.redeemed_at is null
       and ti.revoked_at is null;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists revoke_full_team_invites_after_membership_change on public.team_members;
create trigger revoke_full_team_invites_after_membership_change
after insert or update of team_id, slot or delete
on public.team_members
for each row execute function public.revoke_full_team_invites();

revoke all on function public.create_team_invite() from public;
revoke all on function public.redeem_team_invite(uuid) from public;
revoke all on function public.revoke_full_team_invites() from public;

grant execute on function public.create_team_invite() to authenticated;
grant execute on function public.redeem_team_invite(uuid) to authenticated;

commit;
