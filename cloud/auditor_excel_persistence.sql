-- Excel intake creates a real account only for validated, in-scope new records.
-- Historical cash collections are never manufactured by the import.
create table alnoor_private.auditor_excel_registered (
 subscription_id bigint primary key references public.electricity_subscriptions(id),
 actor_id uuid not null references auth.users(id), import_id uuid not null,
 created_at timestamptz not null default now()
);
alter table alnoor_private.auditor_excel_registered enable row level security;
revoke all on alnoor_private.auditor_excel_registered from public,anon,authenticated;

create function alnoor_private.auditor_excel_persist(p_import_id uuid,p_rows jsonb,p_commit boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); preview jsonb; rec jsonb; item jsonb; result jsonb:='[]'; sid bigint; acc text; a text; m text; nm text; blank boolean; gross numeric; paid numeric; rem numeric; issue date; invoice text; prior numeric; current_amt numeric;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized'; end if;
 if p_commit then perform pg_advisory_xact_lock(72053001); end if;
 preview:=alnoor_private.auditor_excel_snapshot_import(p_import_id,p_rows,p_commit);
 for rec in select value from jsonb_array_elements(preview->'rows') loop
  if p_commit and rec->>'status'='saved' then
   item:=p_rows->((rec->>'row_index')::int-1); acc:=item->>'account'; a:=rec->>'area'; m:=rec->>'mahala';
   if not coalesce(alnoor_private.staff_in_scope(array['auditor'],a,m),false) then raise exception 'Not authorized'; end if;
   select id into sid from public.electricity_subscriptions where subscription_number=acc;
   if sid is null then
    blank:=coalesce((item->>'noData')::boolean,false); nm:=coalesce(nullif(trim(item->>'name'),''),'لا توجد بيانات');
    gross:=(item->>'gross')::numeric; paid:=(item->>'paid')::numeric; rem:=(item->>'remaining')::numeric;issue:=(item->>'issue')::date;
    prior:=(item->>'prior')::numeric;current_amt:=(item->>'current')::numeric;
    insert into public.electricity_subscriptions(subscription_number,subscriber_name,area,mahala,legacy_account_id,subscription_reference,meter_reference,legacy_category,alley,house_number,data_status,created_by)
    values(acc,nm,a,m,acc,nullif(item->>'subscription',''),nullif(item->>'meter',''),nullif(item->>'category',''),nullif(item->>'alley',''),nullif(item->>'house',''),case when blank then 'no_data' else 'complete' end,actor) returning id into sid;
    insert into public.alnoor_account_overview(subscription_id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,category,alley,house_number,data_status,invoice_count,latest_invoice_date,earliest_invoice_date,billed_amount,paid_amount,debt_amount,credit_amount)
    select id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,legacy_category,alley,house_number,data_status,case when blank then 0 else 1 end,issue,issue,gross,paid,case when blank then null else greatest(rem,0) end,case when blank then null else greatest(-rem,0) end from public.electricity_subscriptions where id=sid;
    insert into public.alnoor_import_details(subscription_id,current_amount,prior_debt,source_total,source_settlement,all_invoice_total,negative_invoice_total)
    values(sid,current_amt,prior,gross,case when paid is null then null else paid::text end,gross,case when gross is null then null else least(gross,0) end);
    if not blank then
     invoice:='excel:'||sid;
     insert into public.alnoor_invoices(legacy_id,subscription_id,issue_date,billed_amount,current_amount,prior_debt,source_paid,source_remaining) values(invoice,sid,issue,gross,current_amt,prior,paid,rem);
     if gross<>0 then insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,origin_unknown,area,mahala) values(sid,'i:'||invoice,1,issue,issue,gross,true,a,m);end if;
     if paid>0 then
      insert into public.alnoor_payments(legacy_id,subscription_id,payment_date,amount,payment_method) values('excel-source:'||sid,sid,issue,paid,'imported');
      insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,area,mahala) values(sid,'p:excel-source:'||sid,0,issue,issue,-paid,a,m);
     end if;
    end if;
    insert into alnoor_private.auditor_excel_registered(subscription_id,actor_id,import_id) values(sid,actor,p_import_id);
    rec:=jsonb_set(rec,'{status}','"registered"');
   elsif exists(select 1 from alnoor_private.auditor_excel_registered where subscription_id=sid and actor_id=actor and import_id=p_import_id) then
    rec:=jsonb_set(rec,'{status}','"registered"');
   else
    rec:=jsonb_set(rec,'{status}','"staged_existing"');
   end if;
  end if;
  result:=result||jsonb_build_array(rec);
 end loop;
 return jsonb_build_object('rows',result,'accepted',preview->'accepted');
end $$;
revoke all on function alnoor_private.auditor_excel_persist(uuid,jsonb,boolean) from public,anon,authenticated;
grant execute on function alnoor_private.auditor_excel_persist(uuid,jsonb,boolean) to authenticated;
create function public.alnoor_auditor_excel_persist(p_import_id uuid,p_rows jsonb,p_commit boolean default false) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.auditor_excel_persist(p_import_id,p_rows,p_commit)$$;
revoke all on function public.alnoor_auditor_excel_persist(uuid,jsonb,boolean) from public,anon;
grant execute on function public.alnoor_auditor_excel_persist(uuid,jsonb,boolean) to authenticated;

-- Recoverable removal only for the current auditor's own intake, never another
-- auditor's records or accounts already used for collections/citizen services.
create table alnoor_private.auditor_reset_archive (
 id uuid primary key default gen_random_uuid(),actor_id uuid not null,
 source_table text not null,payload jsonb not null,created_at timestamptz not null default now()
);
alter table alnoor_private.auditor_reset_archive enable row level security;
revoke all on alnoor_private.auditor_reset_archive from public,anon,authenticated,service_role;
create or replace function alnoor_private.auditor_reset_imports(p_confirm text) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); ids bigint[]; deleted int; snapshots int; reviews int;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) or p_confirm is distinct from 'DELETE_MY_IMPORTS' then raise exception 'Not authorized';end if;
 perform pg_advisory_xact_lock(72053001);
 select coalesce(array_agg(s.id),array[]::bigint[]) into ids from public.electricity_subscriptions s left join alnoor_private.auditor_excel_registered r on r.subscription_id=s.id
 where (r.actor_id=actor or exists(select 1 from alnoor_private.registration_events e where e.subscription_id=s.id and e.auditor_id=actor)) and s.created_by=actor and alnoor_private.staff_in_scope(array['auditor'],s.area,s.mahala)
 and not exists(select 1 from public.alnoor_payments p where p.subscription_id=s.id and p.payment_method<>'imported')
 and not exists(select 1 from public.alnoor_readings z where z.subscription_id=s.id and (not z.opening or z.legacy_id<>'registered:'||s.id))
 and not exists(select 1 from public.electricity_meters z where z.subscription_id=s.id and z.created_by is distinct from actor)
 and not exists(select 1 from alnoor_private.monthly_reading_uploads z where z.subscription_id=s.id)
 and not exists(select 1 from alnoor_private.current_month_billing z where z.subscription_id=s.id)
 and not exists(select 1 from alnoor_private.outage_review_tasks z where z.subscription_id=s.id)
 and not exists(select 1 from alnoor_private.outage_review_events z where z.subscription_id=s.id)
 and not exists(select 1 from public.alnoor_citizen_tickets z where z.subscription_id=s.id)
 and not exists(select 1 from public.citizen_subscription_links z where z.subscription_id=s.id)
 and not exists(select 1 from public.alnoor_invoices z where z.subscription_id=s.id and z.legacy_id<>'excel:'||s.id);
 -- Locks stop concurrent FK-dependent writes while this transaction removes rows.
 perform 1 from public.electricity_subscriptions where id=any(ids) for update;
 insert into alnoor_private.auditor_reset_archive(actor_id,source_table,payload)
 select actor,'electricity_subscriptions',to_jsonb(t) from public.electricity_subscriptions t where id=any(ids)
 union all select actor,'alnoor_account_overview',to_jsonb(t) from public.alnoor_account_overview t where subscription_id=any(ids)
 union all select actor,'alnoor_import_details',to_jsonb(t) from public.alnoor_import_details t where subscription_id=any(ids)
 union all select actor,'alnoor_invoices',to_jsonb(t) from public.alnoor_invoices t where subscription_id=any(ids)
 union all select actor,'alnoor_payments',to_jsonb(t) from public.alnoor_payments t where subscription_id=any(ids)
 union all select actor,'alnoor_aged_entries',to_jsonb(t) from public.alnoor_aged_entries t where subscription_id=any(ids)
 union all select actor,'alnoor_readings',to_jsonb(t) from public.alnoor_readings t where subscription_id=any(ids)
 union all select actor,'electricity_meters',to_jsonb(t) from public.electricity_meters t where subscription_id=any(ids)
 union all select actor,'registration_events',to_jsonb(t) from alnoor_private.registration_events t where subscription_id=any(ids)
 union all select actor,'auditor_excel_registered',to_jsonb(t) from alnoor_private.auditor_excel_registered t where subscription_id=any(ids)
 union all select actor,'auditor_excel_snapshot_rows',to_jsonb(t) from alnoor_private.auditor_excel_snapshot_rows t where actor_id=actor
 union all select actor,'alnoor_auditor_import_review_rows',to_jsonb(t) from public.alnoor_auditor_import_review_rows t where actor_id=actor;
 delete from public.alnoor_aged_entries where subscription_id=any(ids);
 delete from public.alnoor_payments where subscription_id=any(ids) and payment_method='imported';
 delete from public.alnoor_invoices where subscription_id=any(ids) and legacy_id='excel:'||subscription_id;
 delete from public.alnoor_import_details where subscription_id=any(ids);
 delete from public.alnoor_readings where subscription_id=any(ids) and opening and legacy_id='registered:'||subscription_id;
 delete from public.electricity_meters where subscription_id=any(ids) and created_by=actor;
 delete from alnoor_private.registration_events where subscription_id=any(ids) and auditor_id=actor;
 delete from alnoor_private.auditor_excel_registered where subscription_id=any(ids);
 delete from public.electricity_subscriptions where id=any(ids);get diagnostics deleted=row_count;
 delete from alnoor_private.auditor_excel_snapshot_rows where actor_id=actor;get diagnostics snapshots=row_count;
 delete from public.alnoor_auditor_import_review_rows where actor_id=actor;get diagnostics reviews=row_count;
 return jsonb_build_object('deleted',deleted,'snapshots',snapshots,'reviews',reviews);
end $$;
revoke all on function alnoor_private.auditor_reset_imports(text) from public,anon,authenticated;
grant execute on function alnoor_private.auditor_reset_imports(text) to authenticated;
create function public.alnoor_auditor_reset_imports(p_confirm text) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.auditor_reset_imports(p_confirm)$$;
revoke all on function public.alnoor_auditor_reset_imports(text) from public,anon;
grant execute on function public.alnoor_auditor_reset_imports(text) to authenticated;
