-- A collector may search existing audit records, not browse the entire database.
create function alnoor_private.collector_lookup(p_name text,p_meter text,p_subscription text,p_account text)
returns table(subscriber_name text,subscription_number text,meter_reference text,subscription_reference text,area text,mahala text,debt_amount numeric,credit_amount numeric,data_status text)
language sql stable security definer set search_path='' as $$
 select o.subscriber_name,o.subscription_number,o.meter_reference,o.subscription_reference,o.area,o.mahala,o.debt_amount,o.credit_amount,o.data_status
 from public.alnoor_account_overview o
 where (select auth.uid()) is not null and (select alnoor_private.staff_has_role(array['collector']))
 and ((length(trim(coalesce(p_name,'')))>=3) or trim(coalesce(p_meter,''))<>'' or trim(coalesce(p_subscription,''))<>'' or trim(coalesce(p_account,''))<>'')
 and (trim(coalesce(p_name,''))='' or position(lower(trim(p_name)) in lower(o.subscriber_name))>0)
 and (trim(coalesce(p_meter,''))='' or o.meter_reference=trim(p_meter))
 and (trim(coalesce(p_subscription,''))='' or o.subscription_reference=trim(p_subscription))
 and (trim(coalesce(p_account,''))='' or o.subscription_number=trim(p_account))
 order by o.subscription_number limit 50;
$$;
revoke execute on function alnoor_private.collector_lookup(text,text,text,text) from public,anon,authenticated;
grant execute on function alnoor_private.collector_lookup(text,text,text,text) to authenticated;
create function public.alnoor_collector_search(p_name text default '',p_meter text default '',p_subscription text default '',p_account text default '')
returns table(subscriber_name text,subscription_number text,meter_reference text,subscription_reference text,area text,mahala text,debt_amount numeric,credit_amount numeric,data_status text)
language sql stable security invoker set search_path='' as $$ select * from alnoor_private.collector_lookup(p_name,p_meter,p_subscription,p_account); $$;
revoke execute on function public.alnoor_collector_search(text,text,text,text) from public,anon;
grant execute on function public.alnoor_collector_search(text,text,text,text) to authenticated;
