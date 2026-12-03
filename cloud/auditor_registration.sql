-- V53 subscriber registration: a single scoped transaction with a founding reading, no invoice.
create table alnoor_private.registration_events(id bigint generated always as identity primary key,subscription_id bigint not null references public.electricity_subscriptions(id),auditor_id uuid not null,created_at timestamptz not null default now());
alter table alnoor_private.registration_events enable row level security;
revoke all on alnoor_private.registration_events from public,anon,authenticated;
-- Route new registrations through the atomic validated function, not separate browser inserts.
revoke insert on public.electricity_subscriptions,public.electricity_meters from authenticated;
revoke insert(subscription_number,subscriber_name,area,mahala,alley,house_number,created_by) on public.electricity_subscriptions from authenticated;
revoke insert(subscription_id,meter_number,consumer_type,founding_reading,created_by) on public.electricity_meters from authenticated;

create function alnoor_private.register_subscriber(p_name text,p_subscription text,p_account text,p_meter text,p_area text,p_mahala text,p_alley text,p_house text,p_category text,p_opening bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); sid bigint; today date:=(now() at time zone 'Asia/Baghdad')::date;
begin
 if actor is null or not coalesce(alnoor_private.staff_in_scope(array['auditor'],p_area,p_mahala),false) then raise exception 'Not authorized'; end if;
 if p_name is null or length(trim(p_name)) not between 1 and 180 or p_subscription is null or length(trim(p_subscription)) not between 1 and 80 or p_account is null or trim(p_account)!~'^[0-9]{11,30}$' or p_meter is null or length(trim(p_meter)) not between 4 and 48 or p_alley is null or length(trim(p_alley)) not between 1 and 80 or p_house is null or length(trim(p_house)) not between 1 and 80 or p_category is null or p_category not in ('منزل','شقة','تجاري') or p_opening is null or p_opening<0 or p_opening>999999999999999 then raise exception 'Invalid fields'; end if;
 -- Serializes duplicate checks for the three separate identifiers without altering existing records.
 perform pg_advisory_xact_lock(72053001);
 if exists(select 1 from public.electricity_subscriptions s where s.subscription_number=trim(p_account) or s.subscription_reference=trim(p_subscription) or s.meter_reference=trim(p_meter)) or exists(select 1 from public.electricity_meters m where m.meter_number=trim(p_meter)) then raise exception 'Duplicate identifier'; end if;
 insert into public.electricity_subscriptions(subscription_number,subscriber_name,area,mahala,alley,house_number,created_by,subscription_reference,legacy_category,meter_reference,data_status) values(trim(p_account),trim(p_name),p_area,p_mahala,trim(p_alley),trim(p_house),actor,trim(p_subscription),p_category,trim(p_meter),'complete') returning id into sid;
 insert into public.electricity_meters(subscription_id,meter_number,consumer_type,founding_reading,created_by) values(sid,trim(p_meter),case when p_category='تجاري' then 'commercial' else 'residential' end,p_opening,actor);
 insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values('registered:'||sid,sid,today,p_opening,true);
 insert into public.alnoor_account_overview(subscription_id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,category,alley,house_number,data_status,invoice_count,latest_reading_date,latest_reading,billed_amount,paid_amount,debt_amount,credit_amount) values(sid,trim(p_account),trim(p_name),p_area,p_mahala,trim(p_meter),trim(p_subscription),p_category,trim(p_alley),trim(p_house),'complete',0,today,p_opening,0,0,0,0);
 insert into public.alnoor_import_details(subscription_id) values(sid);
 insert into alnoor_private.registration_events(subscription_id,auditor_id) values(sid,actor);
 return jsonb_build_object('ok',true,'id',sid);
end $$;
revoke execute on function alnoor_private.register_subscriber(text,text,text,text,text,text,text,text,text,bigint) from public,anon,authenticated;
grant execute on function alnoor_private.register_subscriber(text,text,text,text,text,text,text,text,text,bigint) to authenticated;
create function public.alnoor_register_subscriber(p_name text,p_subscription text,p_account text,p_meter text,p_area text,p_mahala text,p_alley text,p_house text,p_category text,p_opening bigint) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.register_subscriber(p_name,p_subscription,p_account,p_meter,p_area,p_mahala,p_alley,p_house,p_category,p_opening);$$;
revoke execute on function public.alnoor_register_subscriber(text,text,text,text,text,text,text,text,text,bigint) from public,anon;
grant execute on function public.alnoor_register_subscriber(text,text,text,text,text,text,text,text,text,bigint) to authenticated;
