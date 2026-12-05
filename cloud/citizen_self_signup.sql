-- Limit public account creation without treating a declared phone as verified identity.
create function public.alnoor_self_signup_guard(p_phone_hash text,p_network_hash text) returns boolean language plpgsql security invoker set search_path='' as $$
declare global_key text:=repeat('0',64);
begin
 if p_phone_hash!~'^[0-9a-f]{64}$' or p_network_hash!~'^[0-9a-f]{64}$' then return false;end if;
 perform pg_advisory_xact_lock(72053004);
 if (select count(*) from public.identity_attempts where action='citizen_signup' and key_hash=p_phone_hash and attempted_at>now()-interval '1 hour')>=5
 or (select count(*) from public.identity_attempts where action='citizen_signup' and key_hash=p_network_hash and attempted_at>now()-interval '1 hour')>=30
 or (select count(*) from public.identity_attempts where action='citizen_signup' and key_hash=global_key and attempted_at>now()-interval '1 day')>=300 then return false;end if;
 insert into public.identity_attempts(key_hash,action) values(p_phone_hash,'citizen_signup'),(p_network_hash,'citizen_signup'),(global_key,'citizen_signup');
 return true;
end $$;
revoke all on function public.alnoor_self_signup_guard(text,text) from public,anon,authenticated;
grant execute on function public.alnoor_self_signup_guard(text,text) to service_role;
alter policy alnoor_ticket_owner_create on public.alnoor_citizen_tickets with check (
 created_by=(select auth.uid()) and not archived and status='جديد' and assignee is null and type='شكوى'
 and ((select auth.jwt()->'app_metadata'->>'registration_mode') in ('manual_verified','self_service'))
 and (subscription_id is null or subscription_id in (select l.subscription_id from public.citizen_subscription_links l where l.user_id=(select auth.uid())))
);
