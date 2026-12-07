-- Existing historical Excel accounts can lack a verified meter/founding reading.
-- Require private, transactionally written import provenance instead of
-- fabricating a meter or weakening the mandatory-meter rule for manual entry.
create or replace function alnoor_private.require_meter_for_new_subscription()
returns trigger language plpgsql security definer set search_path='' as $$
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
  if new.created_by is not null and new.legacy_account_id=new.subscription_number and exists (
    select 1 from alnoor_private.auditor_excel_registered r
    join alnoor_private.auditor_excel_snapshot_rows d
      on d.actor_id=r.actor_id and d.import_id=r.import_id and d.account=new.subscription_number
    where r.subscription_id=new.id and r.actor_id=new.created_by
      and d.area=new.area and d.mahala=new.mahala
      and d.payload->>'account'=new.subscription_number
      and coalesce(nullif(trim(d.payload->>'name'),''),'لا توجد بيانات')=new.subscriber_name
      and coalesce(nullif(d.payload->>'meter',''),'')=coalesce(new.meter_reference,'')
  ) then
    return new;
  end if;
  raise exception 'a meter must be registered with every new subscription' using errcode='23514';
end;
$$;
revoke execute on function alnoor_private.require_meter_for_new_subscription() from public,anon,authenticated;

-- A bounded timeout only for the scoped intake RPC; other system requests unchanged.
alter function public.alnoor_auditor_excel_persist(uuid,jsonb,boolean) set statement_timeout='25s';
