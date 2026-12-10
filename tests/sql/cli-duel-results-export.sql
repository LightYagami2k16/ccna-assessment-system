-- Roll back every fixture and role change after this contract.
create temp table export_test_context(teacher uuid,other_teacher uuid,admin_id uuid,student_one uuid,class_id uuid,other_class uuid,prefix text);
do $$
declare seed public.cli_competitions%rowtype;admin_id uuid;teacher uuid;other_teacher uuid;class_id uuid;other_class uuid;
 student_one uuid;student_two uuid;game uuid;first_player uuid;second_player uuid;report jsonb;prefix text:='ExportProbe-'||gen_random_uuid();n integer;ids uuid[]:='{}';
begin
 select * into seed from public.cli_competitions where rules_version=3 and (select count(*) from public.cli_competition_participants p where p.competition_id=cli_competitions.id)=2 limit 1;
 select student_id into student_one from public.cli_competition_participants where competition_id=seed.id limit 1;
 select student_id into student_two from public.cli_competition_participants where competition_id=seed.id and student_id<>student_one limit 1;
 select id into teacher from public.profiles where id not in(student_one,student_two) order by (role::text='instructor') desc,id limit 1;
 select id into other_teacher from public.profiles where id not in(student_one,student_two,teacher) order by (role::text='instructor') desc,id limit 1;
 select id into admin_id from public.profiles where id not in(teacher,other_teacher,student_one,student_two) limit 1;
 update public.profiles set role='instructor' where id in(teacher,other_teacher);
 update public.profiles set role='admin' where id=admin_id;
 update public.profiles set role='student' where id in(student_one,student_two);
 update auth.users set banned_until=null where id in(teacher,other_teacher,admin_id,student_one,student_two);
 if seed.id is null or admin_id is null or other_teacher is null or student_two is null then raise exception 'Disposable export fixtures missing: seed %, admin %, teacher %, other %, students % / %',seed.id,admin_id,teacher,other_teacher,student_one,student_two;end if;
 class_id:=gen_random_uuid();other_class:=gen_random_uuid();
 perform set_config('request.jwt.claim.sub',teacher::text,true);
 insert into public.class_sections(id,created_by,code,name) values(class_id,teacher,'EX-'||left(class_id::text,8),'Historical section');
 perform set_config('request.jwt.claim.sub',other_teacher::text,true);
 insert into public.class_sections(id,created_by,code,name) values(other_class,other_teacher,'EX-'||left(other_class::text,8),'Other section');
 for n in 1..107 loop
  game:=gen_random_uuid();first_player:=gen_random_uuid();second_player:=gen_random_uuid();ids:=array_append(ids,game);
  insert into public.cli_competitions(id,host_id,host_name,title,duration_minutes,status,definition_snapshot,initial_state,maximum_points,rules_version,starting_hp,host_controlled,created_at,starts_at,completed_at)
  values(game,case when n=107 then other_teacher else teacher end,'Host',prefix||case when n=107 then ' Foreign' else ' Midterm' end,30,
   case when n=105 then 'cancelled' when n=106 then 'voided' else 'completed' end,seed.definition_snapshot,seed.initial_state,10,3,100,true,'2026-12-10 04:00:00Z','2026-12-10 04:00:00Z','2026-12-10 04:10:00Z');
  insert into public.cli_competition_participants(id,competition_id,student_id,display_name,qualifying_class_id,class_name,state,status,score_points,placement,finished_at,active_elapsed_ms)
  values(first_player,game,student_one,'Alice',case when n=107 then other_class else class_id end,case when n=107 then 'Other section' else 'Historical section' end,seed.initial_state,'submitted',10,1,'2026-12-10 04:01:00Z',1250),
   (second_player,game,student_two,'Bob',case when n=107 then other_class else class_id end,case when n=107 then 'Other section' else 'Historical section' end,seed.initial_state,'submitted',0,2,'2026-12-10 04:01:00Z',1250);
  update public.cli_competitions set winner_participant_id=first_player,status=case when n=105 then 'cancelled' when n=106 then 'voided' else 'completed' end where id=game;
 end loop;
 insert into export_test_context values(teacher,other_teacher,admin_id,student_one,class_id,other_class,prefix);
end $$;

do $$
declare teacher uuid;other_teacher uuid;admin_id uuid;student_one uuid;class_id uuid;other_class uuid;prefix text;report jsonb;
begin
 select x.teacher,x.other_teacher,x.admin_id,x.student_one,x.class_id,x.other_class,x.prefix into teacher,other_teacher,admin_id,student_one,class_id,other_class,prefix from export_test_context x;
 perform set_config('request.jwt.claim.sub',teacher::text,true);
 report:=public.get_cli_duel_results(prefix,null,'',null,null,'',250,0);
 if (report->>'total')::integer<>212 or jsonb_array_length(report->'rows')<>212 then raise exception 'Export retained workspace 100-match limit or leaked other host results: total %, rows %',report->>'total',jsonb_array_length(report->'rows');end if;
 if exists(select 1 from jsonb_array_elements(report->'rows') r where r->>'matchTitle' like '%Foreign%') then raise exception 'Instructor exported another class';end if;
 if not exists(select 1 from jsonb_array_elements(report->'classes') r where r->>'id'=class_id::text and r->>'name'='Historical section') then raise exception 'Historical class options missing';end if;
 report:=public.get_cli_duel_results(prefix,class_id,'aLiCe','2026-12-10 00:00:00Z','2026-12-11 00:00:00Z','completed',10,100);
 if (report->>'total')::integer<>104 or jsonb_array_length(report->'rows')<>4 then raise exception 'Combined filters/pagination incorrect';end if;
 if exists(select 1 from jsonb_array_elements(report->'rows') r where r->>'winnerName'<>'Alice' or r->>'outcome'<>'Victory' or (r->>'elapsedMs')::integer<>1250 or (r->>'hp')::integer<>100 or r ? 'state' or r ? 'criteria' or r ? 'commands') then raise exception 'Result metadata or privacy incorrect';end if;
 if (public.get_cli_duel_results(prefix,null,'',null,'2026-12-10 04:00:00Z','',10,0)->>'total')::integer<>0 then raise exception 'Exclusive date end ignored';end if;
 if (public.get_cli_duel_results(prefix,other_class,'',null,null,'',10,0)->>'total')::integer<>0 then raise exception 'Unowned class ID bypassed scope';end if;
  report:=public.get_cli_duel_results(prefix,null,'',null,null,'cancelled',10,0);
  if (report->>'total')::integer<>2 or exists(select 1 from jsonb_array_elements(report->'rows') r where r->>'winnerName' is not null or r->>'placement' is not null) then raise exception 'Cancelled results imply a winner/rank';end if;
  if (public.get_cli_duel_results(prefix,null,'',null,null,'voided',10,0)->>'total')::integer<>2 then raise exception 'Voided filter failed';end if;
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 if (public.get_cli_duel_results(prefix,null,'',null,null,'',250,0)->>'total')::integer<>214 then raise exception 'Admin cannot export across hosts';end if;
 begin perform public.get_cli_duel_results(prefix,null,'',null,null,'active',10,0);raise exception 'Bad status accepted';exception when raise_exception then if sqlerrm='Bad status accepted' then raise;end if;end;
 begin perform public.get_cli_duel_results(prefix,null,'',null,null,'',251,0);raise exception 'Unbounded page accepted';exception when raise_exception then if sqlerrm='Unbounded page accepted' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',student_one::text,true);
 begin perform public.get_cli_duel_results();raise exception 'Student export accepted';exception when raise_exception then if sqlerrm='Student export accepted' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','',true);
 begin perform public.get_cli_duel_results();raise exception 'Anonymous export accepted';exception when raise_exception then if sqlerrm='Anonymous export accepted' then raise;end if;end;
 if has_function_privilege('anon','public.get_cli_duel_results(text,uuid,text,timestamptz,timestamptz,text,integer,integer)','EXECUTE') then raise exception 'Anonymous export grant';end if;
 raise notice 'PASS result export: 107 historical matches, host/class scope, admin, filters, paging, active-time metadata, safe cancelled/voided outcomes and answer privacy';
end $$;
