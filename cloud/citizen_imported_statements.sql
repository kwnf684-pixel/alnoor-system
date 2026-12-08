-- Display uploaded source statements only to the current, verified subscriber link.
create function alnoor_private.citizen_imported_statements(p_subscription bigint)
returns jsonb language sql stable security definer set search_path='' as $$
 with linked as materialized (
  select o.subscription_id,o.subscription_number,o.area,o.mahala,o.subscriber_name,o.meter_reference
  from public.citizen_subscription_links l
  join public.alnoor_account_overview o on o.subscription_id=l.subscription_id
  where l.user_id=auth.uid() and l.subscription_id=p_subscription
 ), sources as (
  select s.payload->>'issue' issue_date,s.payload->>'previous' previous_reading,
   s.payload->>'later' later_reading,s.payload->>'prior' prior_debt,
   s.payload->>'current' current_amount,s.payload->>'gross' billed_amount,
   0 priority,s.created_at
  from linked o join alnoor_private.auditor_excel_snapshot_rows s
   on s.account=o.subscription_number and s.area=o.area and s.mahala=o.mahala
  where s.payload->>'pendingPayment'='true' and nullif(trim(s.payload->>'name'),'')=nullif(trim(o.subscriber_name),'')
  union all
  select coalesce(r.review->'fields'->>'issueOriginal',r.review->'fields'->>'issue'),
   r.review->'fields'->>'previous',r.review->'fields'->>'later',r.review->'fields'->>'prior',
   r.review->'fields'->>'current',r.review->'fields'->>'gross',1,f.created_at
  from linked o
  join alnoor_private.monthly_source_rows r on r.account=o.subscription_number
  join alnoor_private.monthly_source_files f using(actor_id,file_sha)
  where f.sealed_at is not null and r.is_primary and r.review->'fields'->>'paid' is null
   and nullif(trim(r.review->'fields'->>'name'),'')=nullif(trim(o.subscriber_name),'')
   and nullif(trim(r.review->'fields'->>'meter'),'')=nullif(trim(o.meter_reference),'')
   and not coalesce((r.review->'issues') ? 'duplicate_conflict',false)
 )
 select coalesce(jsonb_agg(to_jsonb(r) order by r.issue_date desc),'[]'::jsonb)
 from (
  select distinct on (s.issue_date) s.issue_date,s.previous_reading,s.later_reading,s.prior_debt,s.current_amount,s.billed_amount
  from sources s
  where s.issue_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   and not exists(select 1 from public.alnoor_invoices i join linked o using(subscription_id) where i.issue_date::text=s.issue_date)
  order by s.issue_date desc,s.priority,s.created_at desc,s.billed_amount desc nulls last
  limit 24
 ) r
$$;
revoke all on function alnoor_private.citizen_imported_statements(bigint) from public,anon,authenticated;
grant execute on function alnoor_private.citizen_imported_statements(bigint) to authenticated;
create function public.alnoor_citizen_imported_statements(p_subscription bigint)
returns jsonb language sql stable security invoker set search_path='' as $$
 select alnoor_private.citizen_imported_statements(p_subscription)
$$;
revoke all on function public.alnoor_citizen_imported_statements(bigint) from public,anon,authenticated;
grant execute on function public.alnoor_citizen_imported_statements(bigint) to authenticated;
