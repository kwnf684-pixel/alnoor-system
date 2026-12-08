create table alnoor_private.citizen_approved_excel_imports (
 actor_id uuid not null,
 import_id uuid not null,
 approved_at timestamptz not null,
 primary key(actor_id,import_id)
);
alter table alnoor_private.citizen_approved_excel_imports enable row level security;
revoke all on alnoor_private.citizen_approved_excel_imports from public,anon,authenticated;

create function alnoor_private.approve_citizen_excel_import(p_import_id uuid,p_expected integer)
returns boolean language plpgsql security definer set search_path='' as $$
declare actor uuid := auth.uid();
begin
 if actor is null or not alnoor_private.staff_has_role(array['auditor']) then
  raise exception using errcode='42501',message='Auditor authorization required';
 end if;
 if p_import_id is null or p_expected is null or p_expected<1 then return false; end if;
 perform pg_advisory_xact_lock(72053001);
 if (select count(*) from alnoor_private.auditor_excel_snapshot_rows where actor_id=actor and import_id=p_import_id)<>p_expected then return false; end if;
 if not exists(select 1 from alnoor_private.auditor_excel_snapshot_rows
               where actor_id=actor and import_id=p_import_id and payload->>'gross' is not null) then return true; end if;
 insert into alnoor_private.citizen_approved_excel_imports
 values(actor,p_import_id,clock_timestamp()) on conflict do nothing;
 return true;
end $$;

create function alnoor_private.guard_approved_citizen_excel_import()
returns trigger language plpgsql set search_path='' as $$
begin
 if exists(select 1 from alnoor_private.citizen_approved_excel_imports a where a.actor_id=new.actor_id and a.import_id=new.import_id)
 and not exists(select 1 from alnoor_private.auditor_excel_snapshot_rows s where s.actor_id=new.actor_id and s.import_id=new.import_id and s.account=new.account) then
  raise exception using errcode='23514',message='Approved import is closed to new rows';
 end if;
 return new;
end $$;
create trigger guard_approved_citizen_excel_import before insert on alnoor_private.auditor_excel_snapshot_rows
for each row execute function alnoor_private.guard_approved_citizen_excel_import();

create function public.alnoor_approve_citizen_excel_import(p_import_id uuid,p_expected integer)
returns boolean language sql security invoker set search_path='' as $$
 select alnoor_private.approve_citizen_excel_import(p_import_id,p_expected)
$$;

create function alnoor_private.citizen_current_excel_bills()
returns table(subscription_id bigint,account text,subscriber_name text,issue_date text,
 previous_reading numeric,previous_date text,later_reading numeric,later_date text,
 prior_debt numeric,current_amount numeric,billed_amount numeric,paid_amount numeric,payment_date text,remaining_amount numeric)
language sql stable security definer set search_path='' as $$
 with candidate as materialized (
  select a.actor_id,a.import_id
  from alnoor_private.citizen_approved_excel_imports a
  order by a.approved_at desc,a.actor_id,a.import_id limit 1
 )
 select p.id,p.subscription_number,p.subscriber_name,case when s.payload ? 'issueOriginal' then s.payload->>'issueOriginal' else s.payload->>'issue' end,
  (s.payload->>'previous')::numeric,s.payload->>'previousDate',(s.payload->>'later')::numeric,s.payload->>'laterDate',
  (s.payload->>'prior')::numeric,(s.payload->>'current')::numeric,(s.payload->>'gross')::numeric,
  (s.payload->>'paid')::numeric,s.payload->>'paymentDate',(s.payload->>'remaining')::numeric
 from public.citizen_subscription_links l
 join public.electricity_subscriptions p on p.id=l.subscription_id
 cross join candidate c
 join alnoor_private.auditor_excel_snapshot_rows s on s.actor_id=c.actor_id and s.import_id=c.import_id
    and s.account=p.subscription_number and s.area=p.area and s.mahala=p.mahala
 where l.user_id=auth.uid() and s.payload->>'gross' is not null
 and (s.before_snapshot->>'subscription_id'=p.id::text
      or exists(select 1 from alnoor_private.auditor_excel_registered r
                where r.subscription_id=p.id and r.actor_id=s.actor_id and r.import_id=s.import_id))
 order by p.subscription_number
$$;

create function public.alnoor_citizen_current_excel_bills()
returns table(subscription_id bigint,account text,subscriber_name text,issue_date text,
 previous_reading numeric,previous_date text,later_reading numeric,later_date text,
 prior_debt numeric,current_amount numeric,billed_amount numeric,paid_amount numeric,payment_date text,remaining_amount numeric)
language sql stable security invoker set search_path='' as $$
 select * from alnoor_private.citizen_current_excel_bills()
$$;

revoke all on function alnoor_private.guard_approved_citizen_excel_import() from public,anon,authenticated;
revoke all on function alnoor_private.approve_citizen_excel_import(uuid,integer),public.alnoor_approve_citizen_excel_import(uuid,integer),
 alnoor_private.citizen_current_excel_bills(),public.alnoor_citizen_current_excel_bills() from public,anon,authenticated;
grant execute on function alnoor_private.approve_citizen_excel_import(uuid,integer),public.alnoor_approve_citizen_excel_import(uuid,integer),
 alnoor_private.citizen_current_excel_bills(),public.alnoor_citizen_current_excel_bills() to authenticated;

