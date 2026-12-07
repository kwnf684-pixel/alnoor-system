-- New links may only consume a trusted, independently established authorization.
-- No client can create an authorization. Never issue these based on the three IDs alone.
create table alnoor_private.citizen_link_settings (
 singleton boolean primary key default true check(singleton),enabled boolean not null default false
);
insert into alnoor_private.citizen_link_settings values(true,false);
create table alnoor_private.citizen_link_authorizations (
 user_id uuid not null references auth.users(id) on delete cascade,
 subscription_id bigint not null references public.electricity_subscriptions(id) on delete cascade,
 expires_at timestamptz not null,consumed_at timestamptz,
 primary key(user_id,subscription_id)
);
create table alnoor_private.citizen_link_events (
 actor_hash text not null, event_type text not null check(event_type in ('linked','conflict','denied')),
 occurred_at timestamptz not null default now()
);
alter table alnoor_private.citizen_link_settings enable row level security;
alter table alnoor_private.citizen_link_authorizations enable row level security;
alter table alnoor_private.citizen_link_events enable row level security;
revoke all on alnoor_private.citizen_link_settings,alnoor_private.citizen_link_authorizations,alnoor_private.citizen_link_events from public,anon,authenticated;

create function alnoor_private.consume_citizen_link_authorization(p_name text,p_account text,p_meter text) returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); target bigint; owner_id uuid; nm text; acc text; meter text;
begin
 if actor is null or not alnoor_private.citizen_lookup_guard() then return false;end if;
 if not coalesce((select enabled from alnoor_private.citizen_link_settings where singleton),false) then return false;end if;
 if p_name is null or p_account is null or p_meter is null or length(trim(p_name)) not between 2 and 180 or length(trim(p_account)) not between 1 and 32 or length(trim(p_meter)) not between 1 and 80 then return false;end if;
 nm:=regexp_replace(translate(trim(p_name),'أإآٱىـًٌٍَُِّْ','ااااي'),'[[:space:]]+',' ','g');
 acc:=translate(trim(p_account),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789');
 meter:=translate(trim(p_meter),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789');
 if length(nm)<2 or nm in ('لا توجد بيانات','مفقود','-') or acc!~'^[0-9]{1,32}$' or meter in ('','0','-','مفقود','لا توجد بيانات') then return false;end if;
 -- Restrict all matching to grants already bound to the authenticated user.
 begin
 select g.subscription_id into strict target
 from alnoor_private.citizen_link_authorizations g join public.alnoor_account_overview o on o.subscription_id=g.subscription_id
 where g.user_id=actor and g.consumed_at is null and g.expires_at>now()
 and o.subscription_number=acc
 and regexp_replace(translate(trim(o.subscriber_name),'أإآٱىـًٌٍَُِّْ','ااااي'),'[[:space:]]+',' ','g')=nm
 and translate(trim(o.meter_reference),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789')=meter
 for update of g;
 exception when no_data_found or too_many_rows then
 insert into alnoor_private.citizen_link_events(actor_hash,event_type) values(encode(sha256(convert_to(actor::text,'UTF8')),'hex'),'denied');return false;
 end;
 insert into public.citizen_subscription_links(subscription_id,user_id) values(target,actor) on conflict(subscription_id) do nothing;
 select user_id into owner_id from public.citizen_subscription_links where subscription_id=target;
 if owner_id is distinct from actor then
 insert into alnoor_private.citizen_link_events(actor_hash,event_type) values(encode(sha256(convert_to(actor::text,'UTF8')),'hex'),'conflict');return false;end if;
 update alnoor_private.citizen_link_authorizations set consumed_at=now() where user_id=actor and subscription_id=target;
 insert into alnoor_private.citizen_link_events(actor_hash,event_type) values(encode(sha256(convert_to(actor::text,'UTF8')),'hex'),'linked');
 return true;
end $$;
revoke all on function alnoor_private.consume_citizen_link_authorization(text,text,text) from public,anon,authenticated;
grant execute on function alnoor_private.consume_citizen_link_authorization(text,text,text) to authenticated;
create function public.alnoor_citizen_authorized_link(p_name text,p_account text,p_meter text) returns boolean
language sql security invoker set search_path='' as $$select alnoor_private.consume_citizen_link_authorization(p_name,p_account,p_meter)$$;
revoke all on function public.alnoor_citizen_authorized_link(text,text,text) from public,anon,authenticated;
grant execute on function public.alnoor_citizen_authorized_link(text,text,text) to authenticated;
