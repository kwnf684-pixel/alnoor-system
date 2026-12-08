-- Only enrich results the authenticated collector can already find through the existing search.
create function alnoor_private.collector_search_approved_excel(
 p_name text,p_meter text,p_subscription text,p_account text)
returns jsonb language sql stable security definer set search_path='' as $$
 with found as materialized (
  select * from alnoor_private.collector_lookup(p_name,p_meter,p_subscription,p_account)
 ), latest as materialized (
  select actor_id,import_id from alnoor_private.citizen_approved_excel_imports
  order by approved_at desc,actor_id,import_id limit 1
 )
 select coalesce(jsonb_agg(to_jsonb(f)||jsonb_build_object('imported_bill',b.bill) order by f.subscription_number),'[]'::jsonb)
 from found f
 left join lateral (
  select jsonb_build_object(
   'issue_date',case when s.payload ? 'issueOriginal' then s.payload->>'issueOriginal' else s.payload->>'issue' end,
   'previous_reading',s.payload->'previous','later_reading',s.payload->'later',
   'prior_debt',s.payload->'prior','current_amount',s.payload->'current','billed_amount',s.payload->'gross',
   'source_paid',s.payload->'paid','payment_date',s.payload->>'paymentDate','source_remaining',s.payload->'remaining'
  ) bill
  from latest a
  join alnoor_private.auditor_excel_snapshot_rows s using(actor_id,import_id)
  join public.electricity_subscriptions p on p.subscription_number=s.account and p.area=s.area and p.mahala=s.mahala
  where p.subscription_number=f.subscription_number and p.area=f.area and p.mahala=f.mahala
    and s.payload->>'gross' is not null
    and (s.before_snapshot->>'subscription_id'=p.id::text
        or exists(select 1 from alnoor_private.auditor_excel_registered r where r.subscription_id=p.id and r.actor_id=s.actor_id and r.import_id=s.import_id))
 ) b on true
$$;

create function public.alnoor_collector_search_approved_excel(
 p_name text,p_meter text,p_subscription text,p_account text)
returns jsonb language sql stable security invoker set search_path='' as $$
 select alnoor_private.collector_search_approved_excel(p_name,p_meter,p_subscription,p_account)
$$;

revoke all on function alnoor_private.collector_search_approved_excel(text,text,text,text),
 public.alnoor_collector_search_approved_excel(text,text,text,text) from public,anon,authenticated;
grant execute on function alnoor_private.collector_search_approved_excel(text,text,text,text),
 public.alnoor_collector_search_approved_excel(text,text,text,text) to authenticated;

