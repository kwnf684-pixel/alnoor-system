-- Include sealed historical source statements in scoped searches. Operational copies take precedence.
do $migration$
declare
 definition text:=pg_get_functiondef('alnoor_private.manager_imported_statements(text,text,integer)'::regprocedure);
 start_at int:=strpos(definition,'), statements as materialized (');
 end_at int:=strpos(definition,'), totals as (select count(*) n from statements)');
begin
 if start_at=0 or end_at<=start_at then raise exception 'Unexpected manager source report definition'; end if;
 execute substr(definition,1,start_at-1) || $body$
 ), live_source as materialized (
   select o.subscription_number,o.subscriber_name,o.area,o.mahala,o.meter_reference,
    s.payload->>'issue' issue_date,s.payload->>'previous' previous_reading,
    s.payload->>'later' later_reading,s.payload->>'prior' prior_debt,
    s.payload->>'current' current_amount,s.payload->>'gross' billed_amount,
    0 priority,s.created_at
   from scope o join alnoor_private.auditor_excel_snapshot_rows s
     on s.account=o.subscription_number and s.area=o.area and s.mahala=o.mahala
   where s.payload->>'pendingPayment'='true' and s.payload->>'issue' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 ), archive_values as materialized (
   select r.account as subscription_number,r.review->'fields' as fields,
    coalesce(r.review->'fields'->>'issueOriginal',r.review->'fields'->>'issue') as issue_date,
    coalesce(o.area,case when substring(r.account from 2 for 3) in ('710','712','714','716','718') then 'زيونة'
      when substring(r.account from 2 for 3) in ('704','706') then 'الغدير'
      when substring(r.account from 2 for 3) in ('105','506','508','510','720','722','724') then 'شارع فلسطين' end) as area,
    coalesce(o.mahala,substring(r.account from 2 for 3)) as mahala,
    coalesce(o.subscriber_name,r.review->'fields'->>'name') as subscriber_name,
    coalesce(o.meter_reference,r.review->'fields'->>'meter') as meter_reference,
    f.created_at
   from alnoor_private.monthly_source_rows r
   join alnoor_private.monthly_source_files f using(actor_id,file_sha)
   left join public.alnoor_account_overview o on o.subscription_number=r.account
   where f.sealed_at is not null and r.is_primary and r.account ~ '^[0-9]{11}$'
    and r.review->'fields'->>'paid' is null
    and not coalesce((r.review->'issues') ? 'duplicate_conflict',false)
 ), archive_source as (
   select v.subscription_number,v.subscriber_name,v.area,v.mahala,v.meter_reference,v.issue_date,
    v.fields->>'previous' previous_reading,v.fields->>'later' later_reading,
    v.fields->>'prior' prior_debt,v.fields->>'current' current_amount,v.fields->>'gross' billed_amount,
    1 priority,v.created_at
   from archive_values v
   where v.area is not null and v.issue_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
    and (global_access or exists(select 1 from public.staff_mahala_assignments a
       where a.staff_user_id=actor and a.area=v.area and a.mahala=v.mahala))
    and (query_text='' or position(query_text in lower(coalesce(v.subscriber_name,'')))>0
       or position(query_text in v.subscription_number)>0
       or position(query_text in lower(coalesce(v.meter_reference,'')))>0)
 ), statements as materialized (
   select distinct on (s.subscription_number,s.issue_date)
    s.subscription_number,s.subscriber_name,s.area,s.mahala,s.meter_reference,s.issue_date,
    s.previous_reading,s.later_reading,s.prior_debt,s.current_amount,s.billed_amount,
    case when s.priority=0 then 'registered_source' else 'sealed_archive' end as source_status
   from (select * from live_source union all select * from archive_source) s
   where (month_text='' or left(s.issue_date,7)=month_text)
    and not exists (
     select 1 from public.alnoor_account_overview a
     join public.alnoor_invoices i on i.subscription_id=a.subscription_id
     where a.subscription_number=s.subscription_number and i.issue_date::text=s.issue_date
    )
   order by s.subscription_number,s.issue_date,s.priority,s.created_at desc,s.billed_amount desc nulls last
 $body$ || substr(definition,end_at);
end
$migration$;
