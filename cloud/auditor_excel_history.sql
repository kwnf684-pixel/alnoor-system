create function alnoor_private.auditor_excel_snapshot_history() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(b) order by b.created_at desc),'[]'::jsonb) from (select import_id,max(created_at) created_at,count(*) records,count(*) filter(where coalesce((payload->>'noData')::boolean,false)) no_data from alnoor_private.auditor_excel_snapshot_rows where actor_id=(select auth.uid()) and (select alnoor_private.staff_has_role(array['auditor'])) group by import_id order by max(created_at) desc limit 20)b;
$$;
revoke execute on function alnoor_private.auditor_excel_snapshot_history() from public,anon,authenticated;
grant execute on function alnoor_private.auditor_excel_snapshot_history() to authenticated;
create function public.alnoor_auditor_excel_snapshot_history() returns jsonb language sql stable security invoker set search_path='' as $$select alnoor_private.auditor_excel_snapshot_history();$$;
revoke execute on function public.alnoor_auditor_excel_snapshot_history() from public,anon;
grant execute on function public.alnoor_auditor_excel_snapshot_history() to authenticated;
