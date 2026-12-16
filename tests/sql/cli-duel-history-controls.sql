-- Run after cli-duel-results-export.sql in the SAME rolled-back transaction.
do $$
declare actor uuid;admin_id uuid;other_actor uuid;student uuid;other_student uuid;class_id uuid;parent_id uuid;seed public.cli_competitions%rowtype;
 live_ids uuid[]:='{}';new_id uuid;state_name text;preview jsonb;receipt jsonb;foreign_preview jsonb;cancel_preview jsonb;selected_id uuid;kept uuid;tag text;
begin
 select x.teacher,x.admin_id,x.other_teacher,x.student_one,x.class_id,x.prefix into actor,admin_id,other_actor,student,class_id,tag from export_test_context x;
 select c.* into seed from public.cli_competitions c where c.host_id=actor and c.status='completed' and c.title like tag||'%' limit 1;
 select id into parent_id from public.cli_competitions where host_id=actor and status='completed' and title like tag||'%' limit 1;
 select student_id into other_student from public.cli_competition_participants where competition_id=seed.id and student_id<>student limit 1;
 select id into selected_id from public.cli_competition_participants where competition_id=seed.id limit 1;
 insert into public.cli_competition_commands(participant_id,command_id,sequence,expected_revision,client_id,command,accepted,output)
  values(selected_id,gen_random_uuid(),1,0,'history-test-client','enable',true,'');
 insert into public.cli_competition_objective_hits(participant_id,objective_id,damage,command_id,earned_at)
  values(selected_id,'history-test-objective',1,gen_random_uuid(),clock_timestamp());
 insert into public.cli_competition_events(competition_id,participant_id,kind) values(seed.id,selected_id,'history-test');
 perform cli_duel_private.grade_cached(selected_id,seed.definition_snapshot,seed.initial_state);
 perform set_config('request.jwt.claim.sub',actor::text,true);
 receipt:=public.get_cli_duel_selected_results(array[selected_id]);
 if jsonb_array_length(receipt->'rows')<>1 then raise exception 'Selected export lost exact result';end if;
 receipt:=public.get_cli_duel_selected_results((select array_agg(id) from(select p.id from public.cli_competition_participants p join public.cli_competitions c on c.id=p.competition_id where c.host_id=actor and c.title like tag||'%' order by p.id limit 150) selected));
 if jsonb_array_length(receipt->'rows')<>150 then raise exception 'Selected export retained 100-row default';end if;
 begin perform public.get_cli_duel_selected_results(array[selected_id,gen_random_uuid()]);raise exception 'Missing selected row accepted';exception when raise_exception then if sqlerrm='Missing selected row accepted' then raise;end if;end;
 foreach state_name in array array['lobby','waiting','countdown','active','paused'] loop
  new_id:=gen_random_uuid();live_ids:=array_append(live_ids,new_id);
  insert into public.cli_competitions(id,host_id,host_name,title,duration_minutes,definition_snapshot,initial_state,maximum_points,rules_version,rematch_of)
   values(new_id,actor,'Host','Protected '||state_name,30,seed.definition_snapshot,seed.initial_state,10,3,parent_id);
  update public.cli_competitions set status=state_name where id=new_id;
  insert into public.cli_competition_participants(competition_id,student_id,display_name,qualifying_class_id,class_name,state) values
   (new_id,student,'Alice',class_id,'Historical section',seed.initial_state),(new_id,other_student,'Bob',class_id,'Historical section',seed.initial_state);
 end loop;
 preview:=public.prepare_cli_duel_history_action('clear','own',null);
 if (preview->>'matchCount')::integer<106 or (preview->>'protectedCount')::integer<5 or preview->>'code'!~'^[0-9]{4}$' then raise exception 'History preview incomplete';end if;
 perform set_config('request.jwt.claim.sub',other_actor::text,true);
 begin perform public.confirm_cli_duel_history_action((preview->>'token')::uuid,preview->>'code');raise exception 'Another actor used challenge';exception when raise_exception then if sqlerrm='Another actor used challenge' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',actor::text,true);
 begin perform public.prepare_cli_duel_history_action('clear','all',null);raise exception 'Instructor cleared all hosts';exception when raise_exception then if sqlerrm='Instructor cleared all hosts' then raise;end if;end;
 begin perform public.confirm_cli_duel_history_action((preview->>'token')::uuid,case when preview->>'code'='0000' then '1111' else '0000' end);raise exception 'Wrong confirmation code accepted';exception when raise_exception then if sqlerrm='Wrong confirmation code accepted' then raise;end if;end;
 -- A match completed after preview must not be silently added to deletion.
 kept:=gen_random_uuid();insert into public.cli_competitions(id,host_id,host_name,title,duration_minutes,definition_snapshot,initial_state,maximum_points,rules_version)
  values(kept,actor,'Host','Completed after preview',30,seed.definition_snapshot,seed.initial_state,10,3);
 update public.cli_competitions set status='completed' where id=kept;
 receipt:=public.confirm_cli_duel_history_action((preview->>'token')::uuid,preview->>'code');
 if (receipt->>'deletedMatches')::integer<>(preview->>'matchCount')::integer then raise exception 'Deleted set differs from preview';end if;
 if exists(select 1 from public.cli_competitions where id=parent_id) or exists(select 1 from public.cli_competition_participants where id=selected_id) then raise exception 'Shared history survived deletion';end if;
 if exists(select 1 from public.cli_competition_commands where participant_id=selected_id) or exists(select 1 from public.cli_competition_objective_hits where participant_id=selected_id) or exists(select 1 from public.cli_competition_events where participant_id=selected_id) or exists(select 1 from cli_duel_private.grade_cache where participant_id=selected_id) then raise exception 'Dependent attempt history survived deletion';end if;
 if not exists(select 1 from public.cli_competitions where host_id=other_actor and title like tag||'%') then raise exception 'Own scope removed another host history';end if;
 if (select count(*) from public.cli_competitions where id=any(live_ids))<>5 or not exists(select 1 from public.cli_competitions where id=kept) then raise exception 'Ongoing/newly completed match deleted';end if;
 if exists(select 1 from public.cli_competitions where id=any(live_ids) and rematch_of is not null) then raise exception 'Ongoing rematch source was not detached';end if;
 if receipt is distinct from public.confirm_cli_duel_history_action((preview->>'token')::uuid,preview->>'code') then raise exception 'Confirmation retry not idempotent';end if;
 begin perform public.get_cli_duel_selected_results(array[selected_id]);raise exception 'Deleted result still exported';exception when raise_exception then if sqlerrm='Deleted result still exported' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',student::text,true);
 begin perform public.get_cli_duel_review(selected_id);raise exception 'Deleted review visible to student';exception when raise_exception then if sqlerrm='Deleted review visible to student' then raise;end if;end;
 begin perform public.prepare_cli_duel_history_action('clear','own',null);raise exception 'Student prepared deletion';exception when raise_exception then if sqlerrm='Student prepared deletion' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',actor::text,true);
 cancel_preview:=public.prepare_cli_duel_history_action('cancel','own',live_ids[5]);
 select id into selected_id from public.cli_competition_participants where competition_id=live_ids[5] and student_id=student;
 insert into public.active_assessment_sessions(student_id,assessment_type,attempt_id,assessment_id,started_at,expires_at,client_id,client_heartbeat_at)
  values(student,'competition',selected_id,live_ids[5],clock_timestamp(),clock_timestamp()+interval '30 minutes','history-test-client',clock_timestamp())
  on conflict(student_id) do update set assessment_type='competition',attempt_id=excluded.attempt_id,assessment_id=excluded.assessment_id,expires_at=excluded.expires_at,client_id=excluded.client_id;
 begin perform public.manage_cli_duel(live_ids[5],'cancel','Bypass');raise exception 'Confirmation bypass accepted';exception when raise_exception then if sqlerrm='Confirmation bypass accepted' then raise;end if;end;
 receipt:=public.confirm_cli_duel_history_action((cancel_preview->>'token')::uuid,cancel_preview->>'code','Local test cancellation');
 if (select status from public.cli_competitions where id=live_ids[5])<>'cancelled' then raise exception 'Paused match cancellation failed';end if;
 if not exists(select 1 from public.cli_competition_participants where competition_id=live_ids[5]) then raise exception 'Cancellation deleted history';end if;
 if exists(select 1 from public.active_assessment_sessions where assessment_type='competition' and attempt_id=selected_id) then raise exception 'Cancellation left the assessment session locked';end if;
 cancel_preview:=public.prepare_cli_duel_history_action('cancel','own',live_ids[2]);
 update cli_duel_private.history_challenges set expires_at=clock_timestamp()-interval '1 second' where token=(cancel_preview->>'token')::uuid;
 begin perform public.confirm_cli_duel_history_action((cancel_preview->>'token')::uuid,cancel_preview->>'code');raise exception 'Expired confirmation accepted';exception when raise_exception then if sqlerrm='Expired confirmation accepted' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 foreign_preview:=public.prepare_cli_duel_history_action('clear','all',null);
 if (foreign_preview->>'matchCount')::integer=0 then raise exception 'Admin all-host scope missing';end if;
 perform public.confirm_cli_duel_history_action((foreign_preview->>'token')::uuid,foreign_preview->>'code');
 if exists(select 1 from public.cli_competitions where status in('completed','cancelled','voided')) then raise exception 'Admin all-host clear left terminal matches';end if;
 if (select count(*) from public.cli_competitions where id=any(live_ids[1:4]))<>4 then raise exception 'Admin all-host clear removed ongoing matches';end if;
 if has_table_privilege('authenticated','cli_duel_private.history_challenges','SELECT') or has_function_privilege('authenticated','cli_duel_private.manage_confirmed(uuid,text,text)','EXECUTE') then raise exception 'Private confirmation data exposed';end if;
 raise notice 'PASS confirmed cancellation, actor/code/expiry checks, scoped shared deletion, live/new result preservation, rematch handling and selected export';
end $$;
