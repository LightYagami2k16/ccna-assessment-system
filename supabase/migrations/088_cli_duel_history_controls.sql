-- Confirmed host cancellation, shared terminal-history deletion and selected exports.
begin;
create table if not exists cli_duel_private.history_challenges(
 token uuid primary key default gen_random_uuid(),actor_id uuid not null,action text not null check(action in('cancel','clear')),
 scope text not null check(scope in('own','all')),code text not null check(code~'^[0-9]{4}$'),target_ids uuid[] not null,
 match_count integer not null,participant_count integer not null,expires_at timestamptz not null,
 consumed_at timestamptz,result jsonb,created_at timestamptz not null default clock_timestamp()
);
alter table cli_duel_private.history_challenges enable row level security;
revoke all on cli_duel_private.history_challenges from public,anon,authenticated,service_role;

-- Preserve the established guarded cancellation/void implementation privately.
do $$ declare definition text;begin
 select pg_get_functiondef('public.manage_cli_duel(uuid,text,text)'::regprocedure) into definition;
 if position('cli_duel_private.manage_confirmed' in definition)=0 then
  execute replace(definition,'public.manage_cli_duel(','cli_duel_private.manage_confirmed(');
 end if;
end $$;
revoke all on function cli_duel_private.manage_confirmed(uuid,text,text) from public,anon,authenticated,service_role;
create or replace function public.manage_cli_duel(p_competition_id uuid,p_action text,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
 if p_action='cancel' then raise exception 'Confirm the four-digit code before cancelling this match.';end if;
 return cli_duel_private.manage_confirmed(p_competition_id,p_action,p_reason);
end;
$$;

create or replace function public.prepare_cli_duel_history_action(p_action text,p_scope text default 'own',p_competition_id uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid();v_role text:=public.cli_duel_actor_role(auth.uid());ids uuid[];matches integer;players integer;protected integer;v_token uuid;v_code text;v_title text;
begin
 if v_role is null or v_role not in('instructor','administrator') then raise exception 'Host access is required.';end if;
 if p_action is null or p_action not in('cancel','clear') or p_scope is null or p_scope not in('own','all') then raise exception 'Invalid history action.';end if;
 if p_scope='all' and v_role<>'administrator' then raise exception 'Administrator access is required for all hosts.';end if;
 delete from cli_duel_private.history_challenges where expires_at<clock_timestamp()-interval '1 day';
 if p_action='cancel' then
  if p_scope<>'own' or p_competition_id is null then raise exception 'Choose a match to cancel.';end if;
  perform public.cli_duel_require_access(actor,p_competition_id,true);
  select array[c.id],c.title into ids,v_title from public.cli_competitions c where c.id=p_competition_id and c.status in('lobby','waiting','countdown','active','paused');
  if ids is null then raise exception 'This match is no longer ongoing.';end if;
 else
  if p_competition_id is not null then raise exception 'History clearing cannot target a live match.';end if;
  select coalesce(array_agg(c.id order by c.id),'{}') into ids from public.cli_competitions c
   where c.status in('completed','cancelled','voided') and (p_scope='all' or c.host_id=actor) and public.cli_duel_can_host(actor,c.id);
 end if;
 matches:=cardinality(ids);
 select count(*)::integer into players from public.cli_competition_participants where competition_id=any(ids);
 select count(*)::integer into protected from public.cli_competitions c where c.status in('lobby','waiting','countdown','active','paused') and (p_scope='all' or c.host_id=actor) and public.cli_duel_can_host(actor,c.id);
 v_code:=lpad(floor(random()*10000)::integer::text,4,'0');
 insert into cli_duel_private.history_challenges(actor_id,action,scope,code,target_ids,match_count,participant_count,expires_at)
  values(actor,p_action,p_scope,v_code,ids,matches,players,clock_timestamp()+interval '5 minutes') returning token into v_token;
 return jsonb_build_object('token',v_token,'code',v_code,'action',p_action,'scope',p_scope,'matchTitle',v_title,'matchCount',matches,'playerCount',players,'protectedCount',protected,'expiresInSeconds',300,'canClearAll',v_role='administrator');
end;
$$;

create or replace function public.confirm_cli_duel_history_action(p_token uuid,p_code text,p_reason text default 'Cancelled by host.')
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid();v_role text:=public.cli_duel_actor_role(auth.uid());challenge cli_duel_private.history_challenges%rowtype;
 ids uuid[];participants uuid[];c public.cli_competitions%rowtype;found_count integer:=0;v_result jsonb;
begin
 if v_role is null or v_role not in('instructor','administrator') then raise exception 'Host access is required.';end if;
 select * into challenge from cli_duel_private.history_challenges where token=p_token and actor_id=actor for update;
 if not found or p_code is null or p_code!~'^[0-9]{4}$' or p_code is distinct from challenge.code then raise exception 'The confirmation code is incorrect. Please try again.';end if;
 if challenge.scope='all' and v_role<>'administrator' then raise exception 'Administrator access is required for all hosts.';end if;
 if challenge.consumed_at is not null then return challenge.result;end if;
 if challenge.expires_at<=clock_timestamp() then raise exception 'This confirmation expired. Reopen it for a new code.';end if;
 ids:=challenge.target_ids;
 -- Match locks precede participant locks, and only the previewed IDs are affected.
 for c in select * from public.cli_competitions where id=any(ids) order by id for update loop
  found_count:=found_count+1;
  perform public.cli_duel_require_access(actor,c.id,true);
  if challenge.action='clear' and (c.status not in('completed','cancelled','voided') or challenge.scope='own' and c.host_id<>actor) then raise exception 'History changed. Reopen the confirmation before continuing.';end if;
  if challenge.action='cancel' and c.status not in('lobby','waiting','countdown','active','paused') then raise exception 'This match is no longer ongoing.';end if;
 end loop;
 if found_count<>challenge.match_count then raise exception 'History changed. Reopen the confirmation before continuing.';end if;
 if challenge.action='cancel' then
  perform cli_duel_private.manage_confirmed(ids[1],'cancel',coalesce(nullif(btrim(p_reason),''),'Cancelled by host.'));
  v_result:=jsonb_build_object('cancelledMatches',1,'deletedMatches',0,'deletedPlayers',0);
 else
  perform 1 from public.cli_competition_participants where competition_id=any(ids) order by student_id,id for update;
  select coalesce(array_agg(id),'{}') into participants from public.cli_competition_participants where competition_id=any(ids);
  if cardinality(participants)<>challenge.participant_count then raise exception 'History changed. Reopen the confirmation before continuing.';end if;
  delete from public.active_assessment_sessions where assessment_type='competition' and attempt_id=any(participants);
  delete from public.cli_competition_commands where participant_id=any(participants);
  delete from public.cli_competition_objective_hits where participant_id=any(participants);
  delete from public.cli_competition_events where competition_id=any(ids);
  delete from public.cli_competition_participants where id=any(participants);
  -- Detach sources last so live rematch rows are locked only for the final cleanup.
  -- Their frozen definitions and ongoing lifecycle remain intact.
  update public.cli_competitions set rematch_of=null where rematch_of=any(ids);
  delete from public.cli_competitions where id=any(ids);
  v_result:=jsonb_build_object('deletedMatches',challenge.match_count,'deletedPlayers',challenge.participant_count);
 end if;
 update cli_duel_private.history_challenges set consumed_at=clock_timestamp(),result=v_result,target_ids='{}' where token=p_token;
 return v_result;
end;
$$;
revoke all on function public.prepare_cli_duel_history_action(text,text,uuid),public.confirm_cli_duel_history_action(uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.prepare_cli_duel_history_action(text,text,uuid),public.confirm_cli_duel_history_action(uuid,text,text) to authenticated;

-- Reuse the existing metadata-only result projection and host/filter policy for exact IDs.
do $$ declare definition text;begin
 select pg_get_functiondef('public.get_cli_duel_results(text,uuid,text,timestamptz,timestamptz,text,integer,integer)'::regprocedure) into definition;
 if position('with accessible as materialized(' in definition)=0 or position('where position(lower' in definition)=0 then raise exception 'Unexpected result reader implementation';end if;
 definition:=replace(definition,'public.get_cli_duel_results(','public.get_cli_duel_selected_results(p_ids uuid[], ');
 definition:=replace(definition,'p_limit integer DEFAULT 100','p_limit integer DEFAULT 250');
 definition:=replace(definition,'with accessible as materialized(', $patch$
 if p_ids is null or cardinality(p_ids) not between 1 and 250 or exists(select 1 from unnest(p_ids) id where id is null) or cardinality(p_ids)<>(select count(distinct id) from unnest(p_ids) id) then raise exception 'Select between 1 and 250 unique player results per request.';end if;
 with accessible as materialized($patch$);
 definition:=replace(definition,'where position(lower','where p.id=any(p_ids) and position(lower');
 definition:=replace(definition,'return result;', $patch$
 if jsonb_array_length(result->'rows')<>cardinality(p_ids) then raise exception 'Selected results changed or are unavailable. Refresh results and select them again.';end if;
 return result;$patch$);
 execute definition;
end $$;
revoke all on function public.get_cli_duel_selected_results(uuid[],text,uuid,text,timestamptz,timestamptz,text,integer,integer) from public,anon,authenticated,service_role;
grant execute on function public.get_cli_duel_selected_results(uuid[],text,uuid,text,timestamptz,timestamptz,text,integer,integer) to authenticated;
commit;
