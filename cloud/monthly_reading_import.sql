-- Excel readings for the current Baghdad month only. Staging preserves the approved ledger.
create table alnoor_private.monthly_reading_uploads (
 subscription_id bigint not null references public.electricity_subscriptions(id),
 reading_month date not null,reading_date date not null,reading_value bigint not null check(reading_value between 0 and 999999999999999),
 auditor_id uuid not null,created_at timestamptz not null default now(),
 primary key(subscription_id,reading_month),check(reading_month=date_trunc('month',reading_date)::date)
);
alter table alnoor_private.monthly_reading_uploads enable row level security;
revoke all on alnoor_private.monthly_reading_uploads from public,anon,authenticated;
create index monthly_reading_uploads_month_idx on alnoor_private.monthly_reading_uploads(reading_month,subscription_id);

create function alnoor_private.import_current_month_readings(p_rows jsonb,p_commit boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); today date:=(now() at time zone 'Asia/Baghdad')::date; month_start date:=date_trunc('month',today)::date; result jsonb;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['auditor'])) then raise exception 'Not authorized'; end if;
 if p_rows is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows) not between 1 and 500 or p_commit is null then raise exception 'Invalid batch'; end if;
 with raw as materialized(select ordinality as row_index,trim(coalesce(value->>'account','')) as account,trim(coalesce(value->>'reading','')) as reading,trim(coalesce(value->>'date','')) as date_text from jsonb_array_elements(p_rows) with ordinality as x(value,ordinality)),
 parsed as materialized(select *,count(*) over(partition by account) duplicate_count,case when reading~'^[0-9]{1,15}$' then reading::bigint end reading_value,
 case when date_text~'^\d{4}-\d{2}-\d{2}$' and date_text>=month_start::text and date_text<=today::text and right(date_text,2)>='01' then date_text::date end reading_date from raw),
 scoped as materialized(select p.*,o.subscription_id,o.latest_reading,o.latest_reading_date,o.data_status
 from parsed p left join public.alnoor_account_overview o on p.account=o.subscription_number and (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=actor)),
 checked as materialized(select s.*,case when account!~'^[0-9]{11,30}$' then 'invalid_account' when duplicate_count>1 then 'duplicate_file' when reading_value is null then 'invalid_reading' when reading_date is null then 'invalid_date' when subscription_id is null then 'not_in_scope' when data_status='no_data' or latest_reading is null then 'no_baseline' when reading_value<latest_reading or reading_date<latest_reading_date then 'below_previous' when exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and not r.opening and r.reading_date>=month_start and r.reading_date<month_start+interval '1 month') then 'already_approved' when exists(select 1 from alnoor_private.monthly_reading_uploads m where m.subscription_id=s.subscription_id and m.reading_month=month_start) then 'already_registered' else 'ok' end reason from scoped s),
 inserted as (insert into alnoor_private.monthly_reading_uploads(subscription_id,reading_month,reading_date,reading_value,auditor_id) select subscription_id,month_start,reading_date,reading_value,actor from checked where p_commit and reason='ok' on conflict(subscription_id,reading_month) do nothing returning subscription_id),
 outcomes as(select c.row_index,c.account,c.reading_value,c.reading_date,case when p_commit and c.reason='ok' then case when i.subscription_id is not null then 'saved' else 'already_registered' end else c.reason end status from checked c left join inserted i using(subscription_id))
 select jsonb_build_object('month',to_char(month_start,'YYYY-MM'),'today',today,'rows',coalesce(jsonb_agg(to_jsonb(o) order by row_index),'[]'::jsonb),'accepted',count(*) filter(where status in ('ok','saved')),'rejected',count(*) filter(where status not in ('ok','saved'))) into result from outcomes o;
 return result;
end $$;
revoke execute on function alnoor_private.import_current_month_readings(jsonb,boolean) from public,anon,authenticated;
grant execute on function alnoor_private.import_current_month_readings(jsonb,boolean) to authenticated;
create function public.alnoor_import_current_month_readings(p_rows jsonb,p_commit boolean default false) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.import_current_month_readings(p_rows,p_commit);$$;
revoke execute on function public.alnoor_import_current_month_readings(jsonb,boolean) from public,anon;
grant execute on function public.alnoor_import_current_month_readings(jsonb,boolean) to authenticated;

create or replace function alnoor_private.auditor_register_list(p_missing_only boolean default false) returns jsonb language sql stable security definer set search_path='' as $$
 with month as(select date_trunc('month',now() at time zone 'Asia/Baghdad')::date as first_day),
 scope as materialized(select o.subscription_id,o.subscriber_name,o.area,o.mahala,o.alley,o.house_number,o.subscription_number,o.subscription_reference,o.meter_reference,o.latest_reading,o.debt_amount from public.alnoor_account_overview o where (select auth.uid()) is not null and (select alnoor_private.staff_has_role(array['auditor'])) and (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=(select auth.uid()))),
 approved as materialized(select distinct on(r.subscription_id) r.subscription_id,r.reading_value,r.reading_date from public.alnoor_readings r join scope s using(subscription_id) cross join month where not r.opening and r.reading_date>=first_day and r.reading_date<first_day+interval '1 month' order by r.subscription_id,r.reading_date desc,r.legacy_id desc),
 joined as materialized(select s.*,coalesce(a.reading_value,u.reading_value) monthly_reading,coalesce(a.reading_date,u.reading_date) monthly_reading_date,case when a.subscription_id is not null then 'approved' when u.subscription_id is not null then 'registered' else 'missing' end monthly_status from scope s cross join month left join approved a using(subscription_id) left join alnoor_private.monthly_reading_uploads u on u.subscription_id=s.subscription_id and u.reading_month=month.first_day),
 filtered as materialized(select * from joined where not coalesce(p_missing_only,false) or monthly_status='missing'),limited as(select * from filtered order by subscription_id limit 500)
 select jsonb_build_object('count',(select count(*) from filtered),'registeredCount',(select count(*) from joined where monthly_status='registered'),'approvedCount',(select count(*) from joined where monthly_status='approved'),'rows',coalesce((select jsonb_agg(to_jsonb(l) order by l.subscription_id) from limited l),'[]'::jsonb));
$$;
