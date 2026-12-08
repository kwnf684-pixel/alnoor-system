-- Display uploaded source statements only to the current, verified subscriber link.
create function alnoor_private.citizen_imported_statements(p_subscription bigint)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(r) order by r.issue_date desc),'[]'::jsonb)
 from (
  select distinct on (s.payload->>'issue')
   s.payload->>'issue' issue_date, s.payload->>'previous' previous_reading,
   s.payload->>'later' later_reading, s.payload->>'prior' prior_debt,
   s.payload->>'current' current_amount, s.payload->>'gross' billed_amount
  from public.citizen_subscription_links l
  join public.alnoor_account_overview o on o.subscription_id=l.subscription_id
  join alnoor_private.auditor_excel_snapshot_rows s
   on s.account=o.subscription_number and s.area=o.area and s.mahala=o.mahala
  where l.user_id=auth.uid() and l.subscription_id=p_subscription
    and s.payload->>'pendingPayment'='true'
    and s.payload->>'issue' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  order by s.payload->>'issue' desc,s.created_at desc,s.import_id desc,s.actor_id desc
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
