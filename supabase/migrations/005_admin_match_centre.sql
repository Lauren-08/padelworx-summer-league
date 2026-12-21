-- Admin Match Centre support.
-- Run AFTER migrations 002, 003 and 004 in the Supabase SQL Editor.
-- Admin-created results are recorded as pending_confirmation so the opposing team
-- can still validate them. An administrator can also confirm/publish a result
-- from Match Centre using admin_update_match_result().

begin;

create or replace function public.admin_submit_match_result(
  p_submitter_team_id uuid,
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
  v_group_name text;
  v_opponent_group text;
  v_match_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Please sign in before recording a match result.';
  end if;

  if not public.is_admin() then
    raise exception 'Administrator access required.';
  end if;

  if p_submitter_team_id is null or p_opponent_team_id is null
     or p_submitter_team_id = p_opponent_team_id then
    raise exception 'Choose two different teams.';
  end if;

  select t.group_name into v_group_name
  from public.teams t
  where t.id = p_submitter_team_id
  for share;

  if not found then
    raise exception 'The submitting team could not be found.';
  end if;

  select t.group_name into v_opponent_group
  from public.teams t
  where t.id = p_opponent_team_id
  for share;

  if not found then
    raise exception 'The opposing team could not be found.';
  end if;

  if v_group_name is null or v_opponent_group is null then
    raise exception 'Both teams must be allocated to a group before a result can be recorded.';
  end if;

  if v_group_name is distinct from v_opponent_group then
    raise exception 'You can only record a result between teams in the same group.';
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
    set1_for, set1_against, set2_for, set2_against, set3_for, set3_against,
    status
  ) values (
    v_group_name, p_submitter_team_id, p_opponent_team_id, auth.uid(), p_played_on,
    p_set1_for, p_set1_against, p_set2_for, p_set2_against, p_set3_for, p_set3_against,
    'pending_confirmation'
  )
  returning id into v_match_id;

  return v_match_id;
exception when unique_violation then
  raise exception 'A result has already been recorded for this team pairing. Open the existing match to review or correct it.';
end;
$$;

revoke all on function public.admin_submit_match_result(uuid, uuid, date, smallint, smallint, smallint, smallint, smallint, smallint) from public;
grant execute on function public.admin_submit_match_result(uuid, uuid, date, smallint, smallint, smallint, smallint, smallint, smallint) to authenticated;

commit;
