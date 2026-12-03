-- Imported meter references and readings are preserved exactly, without inventing
-- a founding reading or treating duplicate historical meter numbers as registrations.
-- Browser clients cannot supply migration provenance or mark records as demo.
revoke insert on public.electricity_subscriptions from authenticated;
grant insert (subscription_number,subscriber_name,area,mahala,alley,house_number,created_by)
  on public.electricity_subscriptions to authenticated;

-- Keep the existing deferred mandatory-meter constraint for ordinary registrations.
-- Only a trusted import with a matching, privately stored original record qualifies.
create or replace function alnoor_private.require_meter_for_new_subscription()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.is_demo or exists(select 1 from public.electricity_meters m where m.subscription_id=new.id) then
    return new;
  end if;
  if new.legacy_account_id is not null and new.created_by is null and exists (
    select 1 from alnoor_private.legacy_record_details d
    where d.source_kind='subscriber' and d.legacy_id=new.legacy_account_id
      and d.payload->>'id'=new.legacy_account_id
      and d.payload->>'account'=new.subscription_number
      and d.payload->>'name'=new.subscriber_name
  ) then
    return new;
  end if;
  raise exception 'a meter must be registered with every new subscription' using errcode='23514';
end;
$$;
revoke execute on function alnoor_private.require_meter_for_new_subscription() from public,anon,authenticated;
