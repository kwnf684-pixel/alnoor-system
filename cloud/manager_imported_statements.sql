-- Read-only source statements, kept out of the collectible ledger.
create index if not exists auditor_pending_statement_account_issue_idx
on alnoor_private.auditor_excel_snapshot_rows (account, (payload->>'issue'), created_at desc)
where payload->>'pendingPayment'='true';

create function alnoor_private.manager_imported_statements(p_query text,p_month text,p_page int)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
 actor uuid:=auth.uid();
 global_access boolean:=coalesce(alnoor_private.staff_has_role(array['general_manager']),false);
 query_text text:=lower(translate(trim(coalesce(p_query,'')),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789'));
 month_text text:=coalesce(p_month,'');
 output jsonb;
begin
 if actor is null or not (global_access or coalesce(alnoor_private.staff_has_role(array['district_manager']),false)) then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 if length(query_text)>180 or (month_text<>'' and month_text!~'^[0-9]{4}-(0[1-9]|1[0-2])$') then
  raise exception 'Invalid report filter' using errcode='22023';
 end if;
 with scope as materialized (
   select o.subscription_number,o.subscriber_name,o.area,o.mahala,o.meter_reference
   from public.alnoor_account_overview o
   where (global_access or exists (
    select 1 from public.staff_mahala_assignments a
    where a.staff_user_id=actor and a.area=o.area and a.mahala=o.mahala
   )) and (query_text='' or position(query_text in lower(coalesce(o.subscriber_name,'')))>0
    or position(query_text in o.subscription_number)>0
    or position(query_text in lower(coalesce(o.meter_reference,'')))>0)
 ), statements as materialized (
   select distinct on (o.subscription_number,s.payload->>'issue')
    o.subscription_number,o.subscriber_name,o.area,o.mahala,o.meter_reference,
    s.payload->>'issue' as issue_date,s.payload->>'previous' as previous_reading,
    s.payload->>'later' as later_reading,s.payload->>'prior' as prior_debt,
    s.payload->>'current' as current_amount,s.payload->>'gross' as billed_amount
   from scope o
   join alnoor_private.auditor_excel_snapshot_rows s
     on s.account=o.subscription_number and s.area=o.area and s.mahala=o.mahala
   where s.payload->>'pendingPayment'='true'
     and s.payload->>'issue' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
     and (month_text='' or left(s.payload->>'issue',7)=month_text)
   order by o.subscription_number,s.payload->>'issue',s.created_at desc,s.import_id desc,s.actor_id desc
 ), totals as (select count(*) n from statements),
 bounds as (
   select n,greatest(1,((n+49)/50)::int) pages,
     least(greatest(1,coalesce(p_page,1)),greatest(1,((n+49)/50)::int)) page
   from totals
 )
 select jsonb_build_object('count',n,'page',page,'pages',pages,'rows',
   coalesce((select jsonb_agg(to_jsonb(r) order by r.issue_date desc,r.subscription_number)
    from (select * from statements order by issue_date desc,subscription_number
      limit 50 offset (bounds.page-1)*50) r),'[]'::jsonb))
 into output from bounds;
 return output;
end $$;
revoke all on function alnoor_private.manager_imported_statements(text,text,int) from public,anon,authenticated;
grant execute on function alnoor_private.manager_imported_statements(text,text,int) to authenticated;

create function public.alnoor_manager_imported_statements(p_query text default '',p_month text default '',p_page int default 1)
returns jsonb language sql stable security invoker set search_path='' as $$
 select alnoor_private.manager_imported_statements(p_query,p_month,p_page)
$$;
revoke all on function public.alnoor_manager_imported_statements(text,text,int) from public,anon,authenticated;
grant execute on function public.alnoor_manager_imported_statements(text,text,int) to authenticated;
