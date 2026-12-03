-- V53 monthly-readings list, including opening readings that do not count as monthly approvals.
create function alnoor_private.auditor_register_list(p_missing_only boolean default false) returns jsonb language sql stable security definer set search_path='' as $$
 with scope as materialized(select o.subscription_id,o.subscriber_name,o.area,o.mahala,o.alley,o.house_number,o.subscription_reference,o.meter_reference,o.latest_reading,o.debt_amount from public.alnoor_account_overview o where (select auth.uid()) is not null and (select alnoor_private.staff_has_role(array['auditor'])) and (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=(select auth.uid()))),
 filtered as materialized(select * from scope s where not coalesce(p_missing_only,false) or not exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and not r.opening and r.reading_date>=date_trunc('month',now() at time zone 'Asia/Baghdad')::date and r.reading_date<(date_trunc('month',now() at time zone 'Asia/Baghdad')+interval '1 month')::date)),
 limited as(select * from filtered order by subscription_id limit 500)
 select jsonb_build_object('count',(select count(*) from filtered),'rows',coalesce((select jsonb_agg(to_jsonb(l) order by l.subscription_id) from limited l),'[]'::jsonb));
$$;
revoke execute on function alnoor_private.auditor_register_list(boolean) from public,anon,authenticated;
grant execute on function alnoor_private.auditor_register_list(boolean) to authenticated;
create function public.alnoor_auditor_register_list(p_missing_only boolean default false) returns jsonb language sql stable security invoker set search_path='' as $$select alnoor_private.auditor_register_list(p_missing_only);$$;
revoke execute on function public.alnoor_auditor_register_list(boolean) from public,anon;
grant execute on function public.alnoor_auditor_register_list(boolean) to authenticated;
