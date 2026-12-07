-- Scoped reading intake for any recorded month, including mixed-month Excel files.
-- All uploaded readings remain pending; approved readings and financial records are unchanged.
create function alnoor_private.import_readings_by_month(p_rows jsonb,p_commit boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();today date:=(now() at time zone 'Asia/Baghdad')::date;result jsonb;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 if p_rows is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows) not between 1 and 500 or p_commit is null then raise exception 'Invalid batch';end if;
 if p_commit then perform pg_advisory_xact_lock(72053001);end if;
 with raw as materialized (
  select ordinality row_index,trim(coalesce(value->>'account','')) account,trim(coalesce(value->>'reading','')) reading,trim(coalesce(value->>'date','')) date_text
  from jsonb_array_elements(p_rows) with ordinality x(value,ordinality)
 ),parsed as materialized (
  select *,case when reading~'^[0-9]{1,15}$' then reading::bigint end reading_value,
   case when date_text~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and pg_input_is_valid(date_text,'date') then date_text::date end reading_date
  from raw
 ),periods as materialized (
  select *,date_trunc('month',reading_date)::date reading_month,count(*) over(partition by account,date_trunc('month',reading_date)::date) duplicate_count from parsed
 ),scoped as materialized (
  select p.*,o.subscription_id from periods p left join public.alnoor_account_overview o on o.subscription_number=p.account
   and (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=actor)
 ),checked as materialized (
  select s.*,case
   when account!~'^[0-9]{11,30}$' then 'invalid_account'
   when reading_value is null then 'invalid_reading'
   when reading_date is null or reading_date>today or reading_date<'1900-01-01'::date then 'invalid_date'
   when duplicate_count>1 then 'duplicate_file'
   when subscription_id is null then 'not_in_scope'
   when exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and not r.opening and r.reading_date>=s.reading_month and r.reading_date<s.reading_month+interval '1 month') then 'already_approved'
   when exists(select 1 from alnoor_private.monthly_reading_uploads m where m.subscription_id=s.subscription_id and m.reading_month=s.reading_month) then 'already_registered'
   when exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and r.reading_date<=s.reading_date and r.reading_value>s.reading_value)
     or exists(select 1 from alnoor_private.monthly_reading_uploads m where m.subscription_id=s.subscription_id and m.reading_date<s.reading_date and m.reading_value>s.reading_value)
     or exists(select 1 from scoped n where n.subscription_id=s.subscription_id and n.row_index<>s.row_index and n.duplicate_count=1 and n.reading_date>=date '1900-01-01' and n.reading_date<=today and n.reading_date<s.reading_date and n.reading_value>s.reading_value) then 'below_previous'
   when exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and r.reading_date>s.reading_date and r.reading_value<s.reading_value)
     or exists(select 1 from alnoor_private.monthly_reading_uploads m where m.subscription_id=s.subscription_id and m.reading_date>s.reading_date and m.reading_value<s.reading_value)
     or exists(select 1 from scoped n where n.subscription_id=s.subscription_id and n.row_index<>s.row_index and n.duplicate_count=1 and n.reading_date>=date '1900-01-01' and n.reading_date<=today and n.reading_date>s.reading_date and n.reading_value<s.reading_value) then 'above_next'
   else 'ok' end reason
  from scoped s
 ),inserted as (
  insert into alnoor_private.monthly_reading_uploads(subscription_id,reading_month,reading_date,reading_value,auditor_id)
  select subscription_id,reading_month,reading_date,reading_value,actor from checked where p_commit and reason='ok'
  on conflict(subscription_id,reading_month) do nothing returning subscription_id,reading_month
 ),outcomes as (
  select c.row_index,c.account,c.reading_value,c.reading_date,c.reading_month,
   case when p_commit and c.reason='ok' then case when i.subscription_id is not null then 'saved' else 'already_registered' end else c.reason end status
  from checked c left join inserted i on i.subscription_id=c.subscription_id and i.reading_month=c.reading_month
 )
 select jsonb_build_object('today',today,'rows',coalesce(jsonb_agg(to_jsonb(o) order by row_index),'[]'::jsonb),
   'accepted',count(*) filter(where status in ('ok','saved')),'rejected',count(*) filter(where status not in ('ok','saved'))) into result from outcomes o;
 return result;
end $$;
revoke all on function alnoor_private.import_readings_by_month(jsonb,boolean) from public,anon,authenticated;
grant execute on function alnoor_private.import_readings_by_month(jsonb,boolean) to authenticated;
create function public.alnoor_import_readings_by_month(p_rows jsonb,p_commit boolean default false) returns jsonb
language sql security invoker set search_path='' set statement_timeout='25s' as $$select alnoor_private.import_readings_by_month(p_rows,p_commit)$$;
revoke all on function public.alnoor_import_readings_by_month(jsonb,boolean) from public,anon;
grant execute on function public.alnoor_import_readings_by_month(jsonb,boolean) to authenticated;

create function alnoor_private.auditor_register_list_month(p_month date,p_missing_only boolean default false) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;first_day date:=date_trunc('month',p_month)::date;today date:=(now() at time zone 'Asia/Baghdad')::date;
begin
 if auth.uid() is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 if p_month is null or p_month<>first_day or p_month>date_trunc('month',today)::date or p_month<'1900-01-01'::date then raise exception 'Invalid month';end if;
 with scope as materialized(select o.subscription_id,o.subscriber_name,o.area,o.mahala,o.alley,o.house_number,o.subscription_number,o.subscription_reference,o.meter_reference,o.latest_reading,o.debt_amount from public.alnoor_account_overview o where (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=auth.uid())),
 approved as materialized(select distinct on(r.subscription_id) r.subscription_id,r.reading_value,r.reading_date from public.alnoor_readings r join scope s using(subscription_id) where not r.opening and r.reading_date>=first_day and r.reading_date<first_day+interval '1 month' order by r.subscription_id,r.reading_date desc,r.legacy_id desc),
 joined as materialized(select s.*,coalesce(a.reading_value,u.reading_value) monthly_reading,coalesce(a.reading_date,u.reading_date) monthly_reading_date,case when a.subscription_id is not null then 'approved' when u.subscription_id is not null then 'registered' else 'missing' end monthly_status from scope s left join approved a using(subscription_id) left join alnoor_private.monthly_reading_uploads u on u.subscription_id=s.subscription_id and u.reading_month=first_day),
 filtered as materialized(select * from joined where not coalesce(p_missing_only,false) or monthly_status='missing'),limited as(select * from filtered order by subscription_id limit 500)
 select jsonb_build_object('month',first_day,'count',(select count(*) from filtered),'registeredCount',(select count(*) from joined where monthly_status='registered'),'approvedCount',(select count(*) from joined where monthly_status='approved'),'rows',coalesce((select jsonb_agg(to_jsonb(l) order by l.subscription_id) from limited l),'[]'::jsonb)) into result;
 return result;
end $$;
revoke all on function alnoor_private.auditor_register_list_month(date,boolean) from public,anon,authenticated;
grant execute on function alnoor_private.auditor_register_list_month(date,boolean) to authenticated;
create function public.alnoor_auditor_register_list_month(p_month date,p_missing_only boolean default false) returns jsonb
language sql stable security invoker set search_path='' as $$select alnoor_private.auditor_register_list_month(p_month,p_missing_only)$$;
revoke all on function public.alnoor_auditor_register_list_month(date,boolean) from public,anon;
grant execute on function public.alnoor_auditor_register_list_month(date,boolean) to authenticated;
