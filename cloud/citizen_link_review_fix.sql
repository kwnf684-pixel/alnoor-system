-- Preserve the public invoker, MFA gate, grants and ownership policies.
create or replace function alnoor_private.review_citizen_link(p_request uuid,p_approve boolean)
returns boolean language plpgsql security definer set search_path='' as $$
declare
 req public.alnoor_citizen_link_requests%rowtype;
 target public.electricity_subscriptions%rowtype;
 actor uuid := auth.uid();
 existing_owner uuid;
 account text;
 spaces constant text := U&'[\00A0\1680\2000-\200A\202F\205F\3000[:space:]]+';
 digits constant text := '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹';
 ascii_digits constant text := '01234567890123456789';
begin
 if actor is null or not alnoor_private.staff_has_role(array['general_manager']) then
  raise exception using errcode='42501',message='Citizen link review requires an active general manager with MFA';
 end if;
 if p_approve is null then raise exception using errcode='22023',message='Invalid decision'; end if;

 select * into req from public.alnoor_citizen_link_requests where id=p_request and status='pending' for update;
 if not found then raise exception using errcode='P1001',message='Request unavailable'; end if;

 if p_approve then
  account := regexp_replace(translate(req.account_number,digits,ascii_digits),spaces,'','g');
  begin
   select s.* into strict target
   from public.electricity_subscriptions s
   where regexp_replace(translate(s.subscription_number,digits,ascii_digits),spaces,'','g')=account
   for share;
  exception
   when no_data_found then raise exception using errcode='P1002',message='Account not found';
   when too_many_rows then raise exception using errcode='P1003',message='Ambiguous account';
  end;
  if target.data_status is distinct from 'complete' then
   raise exception using errcode='P1004',message='Subscriber record incomplete';
  end if;
  if btrim(regexp_replace(normalize(target.subscriber_name),spaces,' ','g'))
     is distinct from btrim(regexp_replace(normalize(req.subscriber_name),spaces,' ','g')) then
   raise exception using errcode='P1005',message='Subscriber name does not match';
  end if;

  insert into public.citizen_subscription_links(subscription_id,user_id)
  values(target.id,req.user_id) on conflict(subscription_id) do nothing;
  select l.user_id into existing_owner
  from public.citizen_subscription_links l where l.subscription_id=target.id for update;
  if existing_owner is distinct from req.user_id then
   raise exception using errcode='P1006',message='Account already linked';
  end if;
 end if;

 update public.alnoor_citizen_link_requests
 set status=case when p_approve then 'approved' else 'rejected' end,reviewed_at=now(),reviewed_by=actor
 where id=p_request;
 return true;
end $$;

