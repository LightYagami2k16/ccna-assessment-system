-- Reduce verified transaction work and combine arena presence with player reads.
-- Apply after 085. No academic assessments or hosting limits are changed.
begin;

create or replace function cli_duel_private.grading_state(p_state jsonb)
returns jsonb language sql immutable security definer set search_path=pg_catalog as $$
 select (p_state-array['mode','activeVlan','activeInterface','activeLine','activeOspfProcess','activeAccessList','activeDhcpPool','activeDeviceId'])
 ||case when jsonb_typeof(p_state->'deviceStates')='object' then jsonb_build_object('deviceStates',
  (select coalesce(jsonb_object_agg(key,value-array['mode','activeVlan','activeInterface','activeLine','activeOspfProcess','activeAccessList','activeDhcpPool']),'{}') from jsonb_each(p_state->'deviceStates')))
 else '{}'::jsonb end;
$$;
revoke all on function cli_duel_private.grading_state(jsonb) from public,anon,authenticated,service_role;

create or replace function cli_duel_private.evaluator_fingerprint()
returns text language sql stable security definer set search_path=pg_catalog as $$
 select md5(coalesce(string_agg(pg_get_functiondef(p.oid),E'\n' order by n.nspname,p.proname,p.oid),''))
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where p.prokind='f' and ((n.nspname='public' and (p.proname like '%criterion%' or p.proname like 'canonical_cli_%' or p.proname='cli_duel_grade'))
 or (n.nspname='cli_duel_private' and p.proname in('criterion_input','grade_cached','grading_state')));
$$;
revoke all on function cli_duel_private.evaluator_fingerprint() from public,anon,authenticated,service_role;

do $$ declare definition text;begin
 select pg_get_functiondef('cli_duel_private.grade_cached(uuid,jsonb,jsonb)'::regprocedure) into definition;
 if position('-- navigation-grade-reuse' in definition)=0 then
  if position('-- One opportunistic cleaner' in definition)=0 then raise exception 'Unexpected grading cache implementation';end if;
  definition:=replace(definition,'-- One opportunistic cleaner',$patch$
 -- navigation-grade-reuse: only mapped criteria may ignore known navigation fields.
 if warm and not exists(select 1 from jsonb_array_elements(cached.inputs) value where value='null'::jsonb)
  and cli_duel_private.grading_state(cached.state)=cli_duel_private.grading_state(p_state) then
  if settings.audit then
   if cached.grading is distinct from public.cli_duel_grade(p_definition,p_state) then raise exception 'Cached grading verification failed; resynchronize and retry.';end if;
  end if;
  update cli_duel_private.grade_cache set state=p_state,evaluated=0,reused=jsonb_array_length(p_definition->'criteria'),updated_at=clock_timestamp() where participant_id=p_participant;
  return cached.grading;
 end if;
 -- One opportunistic cleaner$patch$);
  execute definition;
 end if;
end $$;

-- No new objective means no enemy lock or repeated objective insert/broadcast work.
do $$ declare definition text;begin
 select pg_get_functiondef('public.cli_duel_apply_damage(uuid,uuid,timestamp with time zone,jsonb)'::regprocedure) into definition;
 if position('-- due-objectives-only' in definition)=0 then
  if position('select * into enemy' in definition)=0 then raise exception 'Unexpected damage implementation';end if;
  execute replace(definition,'select * into enemy',$patch$
 -- due-objectives-only. Met zero-damage objectives are still recorded once.
 if not exists(select 1 from jsonb_array_elements(p_grading->'criteria') with ordinality x(criterion,ordinal)
  where (x.criterion->>'met')::boolean and not exists(select 1 from public.cli_competition_objective_hits hit where hit.participant_id=p.id and hit.objective_id='objective-'||x.ordinal)) then return;end if;
 select * into enemy$patch$);
 end if;
end $$;

-- One transaction revalidation and one ACK snapshot for a full device operation.
-- Only service_role can provide the Edge simulator's verified outcome.
create or replace function public.cli_duel_commit_operation_updates(p_actor_id uuid,p_request jsonb,p_outcome jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare previous text:=current_setting('cli_duel.commands_after',true);ctx jsonb;p public.cli_competition_participants%rowtype;c public.cli_competitions%rowtype;g jsonb;v_clock timestamptz;result jsonb;command text;client text;command_id uuid;sequence bigint;expected_revision bigint;
begin
 perform set_config('cli_duel.commands_after',coalesce(p_request->>'expectedRevision','0'),true);
 ctx:=public.cli_duel_operation_context(p_actor_id,p_request);
 if ctx ? 'duplicateResult' then result:=ctx->'duplicateResult';perform set_config('cli_duel.commands_after',coalesce(previous,''),true);return result;end if;
 select * into p from public.cli_competition_participants where id=(p_request->>'participantId')::uuid;
 select * into c from public.cli_competitions where id=p.competition_id;
 command:=public.cli_duel_operation_command(p_request);client:=p_request->>'clientId';command_id:=(p_request->>'commandId')::uuid;sequence:=(p_request->>'sequence')::bigint;expected_revision:=(p_request->>'expectedRevision')::bigint;
 v_clock:=clock_timestamp();if v_clock>=c.deadline then raise exception 'Ranked input is closed at the deadline.';end if;
 if jsonb_typeof(p_outcome->'state') is distinct from 'object' or jsonb_typeof(p_outcome->'accepted') is distinct from 'boolean' or jsonb_typeof(p_outcome->'state'->'deviceStates'->(c.definition_snapshot->'devices'->0->>'id')) is distinct from 'object' then raise exception 'Invalid trusted command outcome.';end if;
 perform 1 from public.active_assessment_sessions where student_id=p_actor_id and assessment_type='competition' and attempt_id=p.id and client_id=client and expires_at>clock_timestamp() for update;
 if not found then raise exception 'This browser no longer controls the assessment session.';end if;
 g:=cli_duel_private.grade_cached(p.id,c.definition_snapshot,p_outcome->'state');
 v_clock:=clock_timestamp();if v_clock>=c.deadline then raise exception 'Ranked input is closed at the deadline.';end if;
 insert into public.cli_competition_commands(participant_id,command_id,sequence,expected_revision,client_id,command,accepted,output,mode_before,mode_after,committed_at,device_id,request_metadata,prompt_before)
 values(p.id,command_id,sequence,expected_revision,client,command,(p_outcome->>'accepted')::boolean,left(coalesce(p_outcome->>'output',''),5000),p_outcome->>'modeBefore',p_outcome->>'modeAfter',v_clock,p_request->>'deviceId',p_request,left(p_outcome->>'promptBefore',160));
 update public.cli_competition_participants set state=p_outcome->'state',revision=revision+1,score_points=(g->>'scorePoints')::numeric,
  arena_seen_at=case when arena_seen_at is not null and arena_client_id=client then v_clock else arena_seen_at end where id=p.id;
 update public.active_assessment_sessions set client_heartbeat_at=v_clock,updated_at=v_clock where student_id=p_actor_id and assessment_type='competition' and attempt_id=p.id and client_id=client;
 perform public.cli_duel_bump(c.id,'command',p_actor_id,p.id,jsonb_build_object('sequence',sequence,'scorePoints',g->'scorePoints','delta',(g->>'scorePoints')::numeric-p.score_points));
 if (p_outcome->>'accepted')::boolean then perform public.cli_duel_apply_damage(p.id,command_id,v_clock,g);end if;
 perform public.cli_duel_settle(c.id);
 result:=public.cli_duel_existing_command(p.id,p_actor_id,client,command_id,sequence,expected_revision,command)||jsonb_build_object('duplicate',false);
 if clock_timestamp()>=c.deadline then raise exception 'Ranked input is closed at the deadline.';end if;
 perform set_config('cli_duel.commands_after',coalesce(previous,''),true);return result;
end $$;
revoke all on function public.cli_duel_commit_operation_updates(uuid,jsonb,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.cli_duel_commit_operation_updates(uuid,jsonb,jsonb) to service_role;

-- Exact IDs permit a protected read to confirm a command whose HTTP ACK was lost.
do $$ declare definition text;begin
 select pg_get_functiondef('public.cli_duel_player_data(uuid,uuid)'::regprocedure) into definition;
 if position('''commandId'',cmd.command_id' in definition)=0 then
  if position('''sequence'',cmd.sequence' in definition)=0 then raise exception 'Unexpected transcript implementation';end if;
  execute replace(definition,'''sequence'',cmd.sequence','''commandId'',cmd.command_id,''sequence'',cmd.sequence');
 end if;
end $$;

create or replace function public.sync_cli_duel_player(p_participant_id uuid,p_client_id text,p_entered boolean,p_after_sequence bigint default 0)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare p public.cli_competition_participants%rowtype;c public.cli_competitions%rowtype;previous text:=current_setting('cli_duel.commands_after',true);result jsonb;
begin
 if p_after_sequence is null or p_after_sequence<0 or p_entered is null then raise exception 'A valid presence and command cursor are required.';end if;
 select * into p from public.cli_competition_participants where id=p_participant_id and student_id=auth.uid();
 if not found or public.cli_duel_actor_role(auth.uid()) is distinct from 'student' then raise exception 'Participant access is required.';end if;
 perform public.cli_duel_require_access(auth.uid(),p.competition_id);
 select * into c from public.cli_competitions where id=p.competition_id;
 -- Countdown/expiry can settle a match: take its lock before the participant.
 if c.status='countdown' or c.status='active' and c.deadline<=clock_timestamp() then
  select * into c from public.cli_competitions where id=c.id for update;
  if c.status='active' and c.deadline<=clock_timestamp() then perform public.cli_duel_settle(c.id);select * into c from public.cli_competitions where id=c.id;end if;
 end if;
 select * into p from public.cli_competition_participants where id=p_participant_id and student_id=auth.uid() for update;
 if p.status='in_progress' then perform cli_duel_private.assert_session_readonly(p.id,p_client_id);
 elsif p.status='submitted' and c.has_started then
  perform public.validate_assessment_client_id(p_client_id);
  if not p_entered and p.arena_client_id is distinct from p_client_id then p_entered:=null;end if;
 elsif c.status not in('completed','cancelled','voided') then raise exception 'Active player or submitted spectator access is required.';
 end if;
 if c.status in('waiting','countdown','active','paused') and p_entered is not null then
  if not public.cli_duel_host_player_eligible(p.id) then raise exception 'The player is no longer eligible for this class.';end if;
  update public.cli_competition_participants set arena_seen_at=case when p_entered then clock_timestamp() else null end,arena_client_id=case when p_entered then p_client_id else null end where id=p.id;
  if c.status='countdown' then
   if not p_entered then perform public.cli_duel_abort_host_countdown(c.id);else perform public.cli_duel_settle(c.id);end if;
  end if;
 end if;
 perform set_config('cli_duel.commands_after',p_after_sequence::text,true);
 result:=public.cli_duel_player_data(p.id,auth.uid());
 perform set_config('cli_duel.commands_after',coalesce(previous,''),true);return result;
end $$;
revoke all on function public.sync_cli_duel_player(uuid,text,boolean,bigint) from public,anon,authenticated,service_role;
grant execute on function public.sync_cli_duel_player(uuid,text,boolean,bigint) to authenticated;

-- Both browsers must still be fresh (3 seconds) and eligible. A phase ACK may
-- take longer to process without mistaking a still-active player for a departure.
do $$ declare definition text;begin
 select pg_get_functiondef('cli_duel_private.settle_before_concurrency(uuid)'::regprocedure) into definition;
 if position('v_boundary+interval ''3 seconds''' in definition)>0 then execute replace(definition,'v_boundary+interval ''3 seconds''','v_boundary+interval ''5 seconds''');end if;
end $$;

-- Begin a fresh validated cache generation; this table stores disposable cache only.
-- Workspace rows have already passed cli_duel_can_access. Reuse that decision
-- rather than performing the same role/class checks three times for each row.
-- Private copies retain the exact presentation; any source/policy change makes
-- the workspace fall back to the original guarded summary until regenerated.
create table if not exists cli_duel_private.workspace_summary_settings(
 id boolean primary key default true check(id),fingerprint text not null
);
alter table cli_duel_private.workspace_summary_settings enable row level security;
revoke all on cli_duel_private.workspace_summary_settings from public,anon,authenticated,service_role;
do $$ declare definition text;begin
 select pg_get_functiondef('public.cli_duel_summary_v1(uuid,uuid)'::regprocedure) into definition;
 if position('perform public.cli_duel_require_access(p_actor,p_competition);' in definition)=0 or position('v_host:=public.cli_duel_can_host(p_actor,p_competition);' in definition)=0 then raise exception 'Unexpected workspace summary base';end if;
 definition:=replace(definition,'public.cli_duel_summary_v1(', 'cli_duel_private.workspace_summary_base(');
 definition:=replace(definition,'p_actor uuid)', 'p_actor uuid, p_can_host boolean)');
 definition:=replace(definition,'perform public.cli_duel_require_access(p_actor,p_competition);','');
 definition:=replace(definition,'v_host:=public.cli_duel_can_host(p_actor,p_competition);','v_host:=p_can_host;');execute definition;
 select pg_get_functiondef('public.cli_duel_summary(uuid,uuid)'::regprocedure) into definition;
 if position('public.cli_duel_summary_v1(p_competition,p_actor)' in definition)=0 then raise exception 'Unexpected workspace summary presentation';end if;
 definition:=replace(definition,'public.cli_duel_summary(', 'cli_duel_private.workspace_summary(');
 definition:=replace(definition,'p_actor uuid)', 'p_actor uuid, p_can_host boolean)');
 execute replace(definition,'public.cli_duel_summary_v1(p_competition,p_actor)','cli_duel_private.workspace_summary_base(p_competition,p_actor,p_can_host)');
end $$;
revoke all on function cli_duel_private.workspace_summary_base(uuid,uuid,boolean),cli_duel_private.workspace_summary(uuid,uuid,boolean) from public,anon,authenticated,service_role;
create or replace function cli_duel_private.workspace_summary_fingerprint()
returns text language sql stable security definer set search_path=pg_catalog as $$
 select md5(string_agg(pg_get_functiondef(oid),E'\n' order by oid)) from pg_proc
 where oid in('public.cli_duel_summary_v1(uuid,uuid)'::regprocedure,'public.cli_duel_summary(uuid,uuid)'::regprocedure,
 'public.cli_duel_require_access(uuid,uuid,boolean)'::regprocedure,
 'public.cli_duel_can_access(uuid,uuid)'::regprocedure,'public.cli_duel_can_host(uuid,uuid)'::regprocedure,'public.cli_duel_actor_role(uuid)'::regprocedure,
 'cli_duel_private.workspace_summary_base(uuid,uuid,boolean)'::regprocedure,'cli_duel_private.workspace_summary(uuid,uuid,boolean)'::regprocedure);
$$;
create or replace function cli_duel_private.workspace_summary_current()
returns boolean language sql stable security definer set search_path=pg_catalog as $$
 select coalesce((select fingerprint=cli_duel_private.workspace_summary_fingerprint() from cli_duel_private.workspace_summary_settings where id),false);
$$;
revoke all on function cli_duel_private.workspace_summary_fingerprint(),cli_duel_private.workspace_summary_current() from public,anon,authenticated,service_role;
do $$ declare definition text;begin
 select pg_get_functiondef('public.get_cli_duel_workspace()'::regprocedure) into definition;
 if position('-- scoped-workspace-summary' in definition)=0 then
  if position('v_lab record;def jsonb;' in definition)=0 or position('public.cli_duel_summary(c.id,actor)' in definition)=0 then raise exception 'Unexpected workspace reader';end if;
  definition:=replace(definition,'v_lab record;def jsonb;','v_lab record;def jsonb;v_fast_summaries boolean;');
  definition:=replace(definition,'perform public.cli_duel_settle_for_actor(actor);',E'-- scoped-workspace-summary\n v_fast_summaries:=cli_duel_private.workspace_summary_current();\n perform public.cli_duel_settle_for_actor(actor);');
  definition:=replace(definition,'public.cli_duel_summary(c.id,actor)','case when v_fast_summaries then cli_duel_private.workspace_summary(c.id,actor,v_role in(''instructor'',''administrator'')) else public.cli_duel_summary(c.id,actor) end');
  -- The original cli_duel_can_access filter, ordering and 100-row limit remain.
  execute definition;
 end if;
end $$;
insert into cli_duel_private.workspace_summary_settings values(true,cli_duel_private.workspace_summary_fingerprint()) on conflict(id) do update set fingerprint=excluded.fingerprint;

delete from cli_duel_private.grade_cache;
update cli_duel_private.grading_settings set grader_fingerprint=cli_duel_private.evaluator_fingerprint() where id;
commit;
