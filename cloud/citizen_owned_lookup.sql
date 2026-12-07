-- Read-only verification of an already-authorized citizen subscription.
-- This migration never creates or changes citizen_subscription_links.
create table alnoor_private.citizen_lookup_settings (
 singleton boolean primary key default true check(singleton),enabled boolean not null default true
);
insert into alnoor_private.citizen_lookup_settings values(true,true);
create table alnoor_private.citizen_lookup_attempts (
 actor_hash text not null, attempted_at timestamptz not null default now()
);
create index citizen_lookup_attempt_actor_time on alnoor_private.citizen_lookup_attempts(actor_hash,attempted_at);
alter table alnoor_private.citizen_lookup_settings enable row level security;
alter table alnoor_private.citizen_lookup_attempts enable row level security;
revoke all on alnoor_private.citizen_lookup_settings,alnoor_private.citizen_lookup_attempts from public,anon,authenticated;

-- Privileged function only manages the caller's rate limit, never subscriptions.
create function alnoor_private.citizen_lookup_guard() returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); k text;
begin
 if actor is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' or coalesce(auth.jwt()->'app_metadata'->>'registration_mode','') not in ('manual_verified','self_service') then return false;end if;
 if not coalesce((select enabled from alnoor_private.citizen_lookup_settings where singleton),false) then return false;end if;
 k:=encode(sha256(convert_to(actor::text,'UTF8')),'hex');
 perform pg_advisory_xact_lock(hashtextextended(k,0));
 delete from alnoor_private.citizen_lookup_attempts where actor_hash=k and attempted_at<now()-interval '1 hour';
 if (select count(*) from alnoor_private.citizen_lookup_attempts where actor_hash=k)>=10 then return false;end if;
 insert into alnoor_private.citizen_lookup_attempts(actor_hash) values(k);
 return true;
end $$;
revoke all on function alnoor_private.citizen_lookup_guard() from public,anon,authenticated;
grant execute on function alnoor_private.citizen_lookup_guard() to authenticated;

create function public.alnoor_citizen_owned_lookup(p_name text,p_account text,p_meter text) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare result jsonb; actor uuid:=auth.uid(); nm text; acc text; meter text;
begin
 if not alnoor_private.citizen_lookup_guard() then return null;end if;
 if p_name is null or p_account is null or p_meter is null or length(p_name)>180 or length(p_account)>32 or length(p_meter)>80 then return null;end if;
 nm:=regexp_replace(translate(trim(p_name),'أإآٱىـًٌٍَُِّْ','ااااي'),'[[:space:]]+',' ','g');
 acc:=translate(trim(p_account),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789');
 meter:=translate(trim(p_meter),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789');
 if length(nm)<2 or acc!~'^[0-9]{1,32}$' or meter='' then return null;end if;
 select jsonb_build_object('subscription_id',o.subscription_id,'subscriber_name',o.subscriber_name,'subscription_number',o.subscription_number,'area',o.area,'mahala',o.mahala,'meter_reference',o.meter_reference,'debt_amount',o.debt_amount,'credit_amount',o.credit_amount)
 into result from public.citizen_subscription_links l join public.alnoor_account_overview o on o.subscription_id=l.subscription_id
 where l.user_id=actor and o.subscription_number=acc
 and regexp_replace(translate(trim(o.subscriber_name),'أإآٱىـًٌٍَُِّْ','ااااي'),'[[:space:]]+',' ','g')=nm
 and translate(trim(o.meter_reference),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789')=meter;
 return result;
end $$;
revoke all on function public.alnoor_citizen_owned_lookup(text,text,text) from public,anon,authenticated;
grant execute on function public.alnoor_citizen_owned_lookup(text,text,text) to authenticated;
