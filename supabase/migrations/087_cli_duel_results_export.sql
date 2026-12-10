-- Read-only, host-scoped historical results. No command/state/answer-key data.
begin;
create or replace function public.get_cli_duel_results(
 p_title text default '',p_class_id uuid default null,p_player text default '',
 p_from timestamptz default null,p_until timestamptz default null,p_status text default '',
 p_limit integer default 100,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid();v_role text:=public.cli_duel_actor_role(auth.uid());result jsonb;
begin
 if v_role is null or v_role not in('instructor','administrator') then raise exception 'Host access is required.';end if;
 if p_limit is null or p_limit not between 1 and 250 or p_offset is null or p_offset not between 0 and 1000000
  or length(coalesce(p_title,''))>160 or length(coalesce(p_player,''))>200
  or coalesce(p_status,'') not in('','completed','cancelled','voided')
  or p_from is not null and p_until is not null and p_from>=p_until then raise exception 'Invalid result filters or page.';end if;
 with accessible as materialized(
  select c.id,c.title,c.created_at,c.completed_at,c.status,c.host_name,c.maximum_points,c.winner_participant_id
  from public.cli_competitions c where c.status in('completed','cancelled','voided') and public.cli_duel_can_host(actor,c.id)
 ), filtered as materialized(
  select c.id match_id,c.created_at,p.id participant_id from accessible c join public.cli_competition_participants p on p.competition_id=c.id
  where position(lower(btrim(coalesce(p_title,''))) in lower(c.title))>0
   and position(lower(btrim(coalesce(p_player,''))) in lower(p.display_name))>0
   and (p_class_id is null or p.qualifying_class_id=p_class_id)
   and (p_from is null or c.created_at>=p_from) and (p_until is null or c.created_at<p_until)
   and (coalesce(p_status,'')='' or c.status=p_status)
 ), paged as materialized(
  select * from filtered order by created_at desc,match_id,participant_id limit p_limit offset p_offset
 ), summaries as materialized(
  select id,public.cli_duel_summary(id,actor) data from(select distinct match_id id from paged) ids
 ), items as(
  select f.created_at,f.match_id,f.participant_id,jsonb_build_object(
   'matchId',c.id,'matchTitle',c.title,'createdAt',c.created_at,'completedAt',c.completed_at,'status',c.status,'hostName',c.host_name,
   'participantId',p.id,'playerName',p.display_name,'className',p.class_name,'classId',p.qualifying_class_id,
   'opponentName',(select string_agg(other.display_name,' / ' order by other.id) from public.cli_competition_participants other where other.competition_id=c.id and other.id<>p.id),
   'scorePoints',p.score_points,'maximumPoints',c.maximum_points,'percentage',round(p.score_points/c.maximum_points*100,2),
   'placement',case when c.status='completed' then p.placement else null end,'hp',player->'hp','maximumHp',coalesce(player->'maximumHp','100'::jsonb),
   'elapsedMs',player->'elapsedMs','finishedAt',p.finished_at,
   'winnerName',case when c.status='completed' then(select string_agg(w.display_name,' / ' order by w.id) from public.cli_competition_participants w where w.competition_id=c.id and (w.id=c.winner_participant_id or c.winner_participant_id is null and w.placement=1)) else null end,
   'outcome',case when c.status<>'completed' then initcap(c.status) when c.winner_participant_id=p.id then 'Victory' when c.winner_participant_id is not null then 'Defeated'
    when p.placement=1 and (select count(*) from public.cli_competition_participants w where w.competition_id=c.id and w.placement=1)>1 then 'Tie' when p.placement=1 then 'Victory' when p.placement>1 then 'Defeated' else 'Completed' end
  ) item
  from paged f join accessible c on c.id=f.match_id join public.cli_competition_participants p on p.id=f.participant_id
  join summaries s on s.id=c.id cross join lateral jsonb_array_elements(s.data->'participants') player where player->>'id'=p.id::text
 ) select jsonb_build_object('total',(select count(*) from filtered),'rows',coalesce((select jsonb_agg(item order by created_at desc,match_id,participant_id) from items),'[]'),
  'classes',coalesce((select jsonb_agg(jsonb_build_object('id',class_id,'name',class_name) order by class_name,class_id) from(
   select distinct on(p.qualifying_class_id) p.qualifying_class_id class_id,coalesce(nullif(p.class_name,''),'Unnamed class') class_name from accessible c join public.cli_competition_participants p on p.competition_id=c.id
   where p.qualifying_class_id is not null order by p.qualifying_class_id,c.created_at desc,c.id
  ) classes),'[]')) into result;
 return result;
end;
$$;
revoke all on function public.get_cli_duel_results(text,uuid,text,timestamptz,timestamptz,text,integer,integer) from public,anon,authenticated,service_role;
grant execute on function public.get_cli_duel_results(text,uuid,text,timestamptz,timestamptz,text,integer,integer) to authenticated;
commit;
