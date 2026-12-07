-- Only unresolved, unregistered source rows appear in the auditor's missing-data list.
-- Both underlying tables continue to enforce the caller's existing RLS policies.
create view public.alnoor_auditor_unregistered_rows with(security_invoker=true) as
select r.actor_id,r.import_id,r.row_number,r.payload,r.created_at
from public.alnoor_auditor_import_review_rows r
where coalesce(r.payload->>'status','') not in ('registered','staged_existing')
 and not exists(
  select 1 from public.alnoor_account_overview o
  where o.subscription_number=trim(coalesce(r.payload->>'account',''))
 );
revoke all on public.alnoor_auditor_unregistered_rows from public,anon,authenticated;
grant select on public.alnoor_auditor_unregistered_rows to authenticated;
