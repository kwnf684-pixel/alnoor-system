-- Apply the recorded meter multiplier to future reading calculations; historical amounts remain unchanged.
alter table public.alnoor_account_overview add column meter_multiplier numeric(12,3) check(meter_multiplier is null or meter_multiplier between 0.001 and 1000000);
update public.alnoor_account_overview o set meter_multiplier=d.source_multiplier from public.alnoor_import_details d where d.subscription_id=o.subscription_id and d.source_multiplier is not null and o.meter_multiplier is null;
create or replace function alnoor_private.auditor_excel_persist(p_import_id uuid,p_rows jsonb,p_commit boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); preview jsonb; rec jsonb; item jsonb; result jsonb:='[]'; sid bigint; acc text; a text; m text; nm text; blank boolean; gross numeric; paid numeric; rem numeric; issue date; invoice text; prior numeric; current_amt numeric; prev_value numeric; later_value numeric; prev_date date; later_date date; duration_days integer; mult numeric; paid_date date; input_serial text; source_note text; units_used numeric;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized'; end if;
 if p_commit then perform pg_advisory_xact_lock(72053001); end if;
 preview:=alnoor_private.auditor_excel_snapshot_import(p_import_id,p_rows,p_commit);
 for rec in select value from jsonb_array_elements(preview->'rows') loop
  if p_commit and rec->>'status'='saved' then
   item:=p_rows->((rec->>'row_index')::int-1); acc:=item->>'account'; a:=rec->>'area'; m:=rec->>'mahala';
   if not coalesce(alnoor_private.staff_in_scope(array['auditor'],a,m),false) then raise exception 'Not authorized'; end if;
   select id into sid from public.electricity_subscriptions where subscription_number=acc;
   blank:=coalesce((item->>'noData')::boolean,false);nm:=coalesce(nullif(trim(item->>'name'),''),'لا توجد بيانات');gross:=(item->>'gross')::numeric;paid:=(item->>'paid')::numeric;rem:=(item->>'remaining')::numeric;issue:=(item->>'issue')::date;
   prior:=(item->>'prior')::numeric;current_amt:=(item->>'current')::numeric;prev_value:=nullif(item->>'previous','')::numeric;later_value:=nullif(item->>'later','')::numeric;prev_date:=nullif(item->>'previousDate','')::date;later_date:=nullif(item->>'laterDate','')::date;mult:=nullif(item->>'multiplier','')::numeric;paid_date:=nullif(item->>'paymentDate','')::date;duration_days:=coalesce(nullif(item->>'duration','')::int,later_date-prev_date);input_serial:=nullif(trim(item->>'serial'),'');source_note:=nullif(trim(item->>'notes'),'');units_used:=case when prev_value is not null and later_value is not null and mult is not null then round((later_value-prev_value)*mult,3) end;
   if sid is null then
    insert into public.electricity_subscriptions(subscription_number,subscriber_name,area,mahala,legacy_account_id,subscription_reference,meter_reference,legacy_category,alley,house_number,data_status,created_by)
    values(acc,nm,a,m,acc,nullif(item->>'subscription',''),nullif(item->>'meter',''),nullif(item->>'category',''),nullif(item->>'alley',''),nullif(item->>'house',''),case when blank then 'no_data' else 'complete' end,actor) returning id into sid;
    insert into public.alnoor_account_overview(subscription_id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,category,alley,house_number,data_status,invoice_count,latest_invoice_date,earliest_invoice_date,latest_reading_date,latest_reading,billed_amount,paid_amount,debt_amount,credit_amount,meter_multiplier)
    select id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,legacy_category,alley,house_number,data_status,case when blank then 0 else 1 end,issue,issue,case when later_date is not null and later_value is not null then later_date when prev_date is not null and prev_value is not null then prev_date end,case when later_date is not null and later_value is not null then later_value when prev_date is not null and prev_value is not null then prev_value end,gross,paid,case when blank then null else greatest(rem,0) end,case when blank then null else greatest(-rem,0) end,mult from public.electricity_subscriptions where id=sid;
    insert into public.alnoor_import_details(subscription_id,current_amount,prior_debt,source_total,source_settlement,all_invoice_total,negative_invoice_total,source_serial,source_previous_reading,source_previous_date,source_later_reading,source_later_date,source_duration,source_multiplier,source_payment_date,source_notes)
    values(sid,current_amt,prior,gross,case when paid is null then null else paid::text end,gross,case when gross is null then null else least(gross,0) end,input_serial,prev_value,prev_date,later_value,later_date,duration_days,mult,paid_date,source_note);
    if not blank then
     invoice:='excel:'||sid;
     insert into public.alnoor_invoices(legacy_id,subscription_id,issue_date,billed_amount,current_amount,prior_debt,source_paid,source_remaining,previous_reading,later_reading,units) values(invoice,sid,issue,gross,current_amt,prior,paid,rem,prev_value,later_value,units_used);
     if prev_date is not null and prev_value is not null then insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values('excel-prev:'||sid,sid,prev_date,prev_value,true);end if;
     if later_date is not null and later_value is not null then insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values('excel-later:'||sid,sid,later_date,later_value,false);end if;
     if gross<>0 then insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,origin_unknown,area,mahala) values(sid,'i:'||invoice,1,issue,issue,gross,true,a,m);end if;
     if paid>0 then
      insert into public.alnoor_payments(legacy_id,subscription_id,payment_date,amount,payment_method) values('excel-source:'||sid,sid,coalesce(paid_date,issue),paid,'imported');
      insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,area,mahala) values(sid,'p:excel-source:'||sid,0,coalesce(paid_date,issue),coalesce(paid_date,issue),-paid,a,m);
     end if;
    end if;
    insert into alnoor_private.auditor_excel_registered(subscription_id,actor_id,import_id) values(sid,actor,p_import_id);
    rec:=jsonb_set(rec,'{status}','"registered"');
   elsif exists(select 1 from alnoor_private.auditor_excel_registered where subscription_id=sid and actor_id=actor and import_id=p_import_id) then
    rec:=jsonb_set(rec,'{status}','"registered"');
   else
    -- Enrich only previously absent source fields when the original imported statement matches exactly.
    if exists(select 1 from public.alnoor_invoices i where i.subscription_id=sid and i.legacy_id='excel:'||sid and i.issue_date=issue and i.billed_amount=gross and i.source_paid is not distinct from paid and i.source_remaining is not distinct from rem) then
     update public.alnoor_import_details d set source_serial=coalesce(d.source_serial,input_serial),source_previous_reading=coalesce(d.source_previous_reading,prev_value),source_previous_date=coalesce(d.source_previous_date,prev_date),source_later_reading=coalesce(d.source_later_reading,later_value),source_later_date=coalesce(d.source_later_date,later_date),source_duration=coalesce(d.source_duration,duration_days),source_multiplier=coalesce(d.source_multiplier,mult),source_payment_date=coalesce(d.source_payment_date,paid_date),source_notes=coalesce(d.source_notes,source_note)
     where d.subscription_id=sid and (d.source_previous_reading is null or prev_value is null or d.source_previous_reading=prev_value) and (d.source_previous_date is null or prev_date is null or d.source_previous_date=prev_date) and (d.source_later_reading is null or later_value is null or d.source_later_reading=later_value) and (d.source_later_date is null or later_date is null or d.source_later_date=later_date) and (d.source_duration is null or duration_days is null or d.source_duration=duration_days) and (d.source_multiplier is null or mult is null or d.source_multiplier=mult);
     if found then
      update public.alnoor_account_overview o set meter_multiplier=coalesce(o.meter_multiplier,mult) where o.subscription_id=sid and o.meter_multiplier is null and mult is not null;
      if not exists(select 1 from public.alnoor_readings r where r.subscription_id=sid) and not exists(select 1 from alnoor_private.monthly_reading_uploads u where u.subscription_id=sid) then
      -- Complete a missing historical baseline from the identical source statement.
      if prev_date is not null and prev_value is not null then insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values('excel-prev:'||sid,sid,prev_date,prev_value,true);end if;
      if later_date is not null and later_value is not null then insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values('excel-later:'||sid,sid,later_date,later_value,false);end if;
      update public.alnoor_account_overview o set latest_reading_date=case when later_date is not null and later_value is not null then later_date when prev_date is not null and prev_value is not null then prev_date end,latest_reading=case when later_date is not null and later_value is not null then later_value when prev_date is not null and prev_value is not null then prev_value end
       where o.subscription_id=sid and o.latest_reading is null and ((later_date is not null and later_value is not null) or (prev_date is not null and prev_value is not null));
      update public.alnoor_invoices i set previous_reading=prev_value,later_reading=later_value,units=units_used where i.legacy_id='excel:'||sid and i.previous_reading is null and i.later_reading is null;
      end if;
     end if;
    elsif blank and exists(select 1 from public.alnoor_account_overview o where o.subscription_id=sid and o.data_status='no_data') then
     update public.alnoor_import_details d set source_serial=coalesce(d.source_serial,input_serial),source_notes=coalesce(d.source_notes,source_note) where d.subscription_id=sid;
    end if;
    rec:=jsonb_set(rec,'{status}','"staged_existing"');
   end if;
  end if;
  result:=result||jsonb_build_array(rec);
 end loop;
 return jsonb_build_object('rows',result,'accepted',preview->'accepted');
end $$;


create or replace function alnoor_private.current_billing_preview(p_page int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare today date:=(now() at time zone 'Asia/Baghdad')::date; month_start date:=date_trunc('month',today)::date; result jsonb;
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized';end if;
 with staged as materialized(select u.subscription_id,o.subscription_number account,o.subscriber_name name,o.area,o.mahala,o.category,u.reading_date,u.reading_value,o.latest_reading previous,round(alnoor_private.current_tariff((u.reading_value-o.latest_reading)*coalesce(o.meter_multiplier,1),o.category)+3000,2) charge,o.credit_amount credit,
 case when b.invoice_id is not null then 'issued' when o.latest_reading is null or u.reading_value<o.latest_reading or (o.latest_reading_date is not null and u.reading_date<o.latest_reading_date) or o.data_status='no_data' or alnoor_private.current_tariff((u.reading_value-o.latest_reading)*coalesce(o.meter_multiplier,1),o.category) is null or exists(select 1 from public.alnoor_invoices i where i.subscription_id=u.subscription_id and i.issue_date>=month_start and i.issue_date<month_start+interval '1 month') or exists(select 1 from public.alnoor_readings r where r.subscription_id=u.subscription_id and not r.opening and r.reading_date>=month_start and r.reading_date<month_start+interval '1 month') then 'review' else 'ready' end status from alnoor_private.monthly_reading_uploads u join public.alnoor_account_overview o using(subscription_id) left join alnoor_private.current_month_billing b on b.subscription_id=u.subscription_id and b.reading_month=u.reading_month where u.reading_month=month_start),
 pending as(select * from staged where status<>'issued'),p as(select * from pending order by account limit 100 offset (greatest(1,coalesce(p_page,1))-1)*100)
 select jsonb_build_object('month',month_start,'pending',(select count(*) from pending),'ready',(select count(*) from pending where status='ready'),'review',(select count(*) from pending where status='review'),'issued',(select count(*) from alnoor_private.current_month_billing where reading_month=month_start),'rows',coalesce((select jsonb_agg(to_jsonb(p) order by account) from p),'[]'::jsonb)) into result;
 return result;
end $$;

create or replace function alnoor_private.approve_current_bill(p_subscription bigint,p_reading numeric,p_charge numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); today date:=(now() at time zone 'Asia/Baghdad')::date; month_start date:=date_trunc('month',today)::date; o public.alnoor_account_overview%rowtype; u alnoor_private.monthly_reading_uploads%rowtype; fee numeric:=3000; energy numeric; charge numeric; credit_used numeric; due numeric; invoice_id text; reading_id text;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized';end if;
 if not coalesce((select current_month_collection_enabled from public.alnoor_operational_settings where id=true),false) then raise exception 'Current billing disabled';end if;
 select * into o from public.alnoor_account_overview where subscription_id=p_subscription for update;if not found then raise exception 'Missing account';end if;
 select * into u from alnoor_private.monthly_reading_uploads where subscription_id=p_subscription and reading_month=month_start;
 if not found or u.reading_date>today or o.data_status='no_data' or o.latest_reading is null or u.reading_value<o.latest_reading or u.reading_date<o.latest_reading_date then raise exception 'Reading requires review';end if;
 if exists(select 1 from public.alnoor_invoices where subscription_id=p_subscription and issue_date>=month_start and issue_date<month_start+interval '1 month') or exists(select 1 from public.alnoor_readings where subscription_id=p_subscription and not opening and reading_date>=month_start and reading_date<month_start+interval '1 month') then raise exception 'Already issued';end if;
 energy:=round(alnoor_private.current_tariff((u.reading_value-o.latest_reading)*coalesce(o.meter_multiplier,1),o.category),2);charge:=energy+fee;
 if charge is null or charge<=0 or charge>1000000000000 or p_reading is distinct from u.reading_value::numeric or p_charge is distinct from charge then raise exception 'Quote changed or invalid tariff';end if;
 credit_used:=least(charge,greatest(coalesce(o.credit_amount,0),0));due:=charge-credit_used;
 invoice_id:='monthly:'||to_char(month_start,'YYYYMM')||':'||p_subscription;reading_id:='monthly:'||to_char(month_start,'YYYYMM')||':'||p_subscription;
 insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values(reading_id,p_subscription,u.reading_date,u.reading_value,false);
 insert into public.alnoor_invoices(legacy_id,subscription_id,invoice_number,issue_date,billed_amount,current_amount,fees_amount,prior_debt,source_paid,source_remaining,previous_reading,later_reading,units)
 values(invoice_id,p_subscription,'N-'||to_char(month_start,'YYYYMM')||'-'||p_subscription,today,charge,energy,fee,coalesce(o.debt_amount,0),credit_used,due,o.latest_reading,u.reading_value,(u.reading_value-o.latest_reading)*coalesce(o.meter_multiplier,1));
 insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,area,mahala) values(p_subscription,'i:'||invoice_id,1,today,today,charge,o.area,o.mahala);
 update public.alnoor_account_overview set invoice_count=invoice_count+1,latest_invoice_date=today,earliest_invoice_date=coalesce(earliest_invoice_date,today),latest_reading=u.reading_value,latest_reading_date=u.reading_date,billed_amount=coalesce(billed_amount,0)+charge,debt_amount=greatest(coalesce(billed_amount,0)+charge-coalesce(paid_amount,0),0),credit_amount=greatest(coalesce(paid_amount,0)-coalesce(billed_amount,0)-charge,0) where subscription_id=p_subscription;
 insert into alnoor_private.current_month_billing(subscription_id,reading_month,invoice_id,approved_by,collectible) values(p_subscription,month_start,invoice_id,actor,due);
 return jsonb_build_object('ok',true,'invoice',invoice_id,'amount',due);
end $$;

