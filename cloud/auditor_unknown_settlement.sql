-- Unknown settlements are retained as source details and excluded from the financial ledger.
CREATE OR REPLACE FUNCTION alnoor_private.auditor_excel_persist(p_import_id uuid, p_rows jsonb, p_commit boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=auth.uid(); preview jsonb; rec jsonb; item jsonb; result jsonb:='[]'; sid bigint; acc text; a text; m text; nm text; blank boolean; pending_payment boolean; gross numeric; paid numeric; rem numeric; issue date; invoice text; prior numeric; current_amt numeric; prev_value numeric; later_value numeric; prev_date date; later_date date; duration_days integer; mult numeric; paid_date date; input_serial text; source_note text; units_used numeric;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized'; end if;
 if p_commit then perform pg_advisory_xact_lock(72053001); end if;
 preview:=alnoor_private.auditor_excel_snapshot_import(p_import_id,p_rows,p_commit);
 for rec in select value from jsonb_array_elements(preview->'rows') loop
  if p_commit and rec->>'status'='saved' then
   item:=p_rows->((rec->>'row_index')::int-1); acc:=item->>'account'; a:=rec->>'area'; m:=rec->>'mahala';
   if not coalesce(alnoor_private.staff_in_scope(array['auditor'],a,m),false) then raise exception 'Not authorized'; end if;
   select id into sid from public.electricity_subscriptions where subscription_number=acc;
   blank:=coalesce((item->>'noData')::boolean,false);
   pending_payment:=coalesce(item->>'pendingPayment'='true',false);nm:=coalesce(nullif(trim(item->>'name'),''),'لا توجد بيانات');gross:=(item->>'gross')::numeric;paid:=(item->>'paid')::numeric;rem:=(item->>'remaining')::numeric;issue:=(item->>'issue')::date;
   prior:=(item->>'prior')::numeric;current_amt:=(item->>'current')::numeric;prev_value:=nullif(item->>'previous','')::numeric;later_value:=nullif(item->>'later','')::numeric;prev_date:=nullif(item->>'previousDate','')::date;later_date:=nullif(item->>'laterDate','')::date;mult:=nullif(item->>'multiplier','')::numeric;paid_date:=nullif(item->>'paymentDate','')::date;duration_days:=coalesce(nullif(item->>'duration','')::int,later_date-prev_date);input_serial:=nullif(trim(item->>'serial'),'');source_note:=nullif(trim(item->>'notes'),'');units_used:=case when prev_value is not null and later_value is not null and mult is not null then round((later_value-prev_value)*mult,3) end;
   if sid is null then
    insert into public.electricity_subscriptions(subscription_number,subscriber_name,area,mahala,legacy_account_id,subscription_reference,meter_reference,legacy_category,alley,house_number,data_status,created_by)
    values(acc,nm,a,m,acc,nullif(item->>'subscription',''),nullif(item->>'meter',''),nullif(item->>'category',''),nullif(item->>'alley',''),nullif(item->>'house',''),case when blank or pending_payment then 'no_data' else 'complete' end,actor) returning id into sid;
    insert into public.alnoor_account_overview(subscription_id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,category,alley,house_number,data_status,invoice_count,latest_invoice_date,earliest_invoice_date,latest_reading_date,latest_reading,billed_amount,paid_amount,debt_amount,credit_amount,meter_multiplier)
    select id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,legacy_category,alley,house_number,data_status,case when blank or pending_payment then 0 else 1 end,issue,issue,case when later_date is not null and later_value is not null then later_date when prev_date is not null and prev_value is not null then prev_date end,case when later_date is not null and later_value is not null then later_value when prev_date is not null and prev_value is not null then prev_value end,case when pending_payment then null else gross end,paid,case when blank or pending_payment then null else greatest(rem,0) end,case when blank or pending_payment then null else greatest(-rem,0) end,mult from public.electricity_subscriptions where id=sid;
    insert into public.alnoor_import_details(subscription_id,current_amount,prior_debt,source_total,source_settlement,all_invoice_total,negative_invoice_total,source_serial,source_previous_reading,source_previous_date,source_later_reading,source_later_date,source_duration,source_multiplier,source_payment_date,source_notes)
    values(sid,current_amt,prior,gross,case when paid is null then null else paid::text end,gross,case when gross is null then null else least(gross,0) end,input_serial,prev_value,prev_date,later_value,later_date,duration_days,mult,paid_date,source_note);
    if not blank and not pending_payment then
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
end $function$;

CREATE OR REPLACE FUNCTION alnoor_private.auditor_excel_snapshot_import(p_import_id uuid, p_rows jsonb, p_commit boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=(select auth.uid()); today date:=(now() at time zone 'Asia/Baghdad')::date; item record; acc text; nm text; a text; m text; existing_id bigint; old_snapshot jsonb; status text; new_row boolean; empty_row boolean; pending_payment boolean; issue date; gross numeric; paid numeric; remaining numeric; results jsonb:='[]'::jsonb; duplicate_count int; accepted int:=0;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['auditor'])) then raise exception 'Not authorized'; end if;
 if p_import_id is null or p_commit is null or p_rows is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows) not between 1 and 250 then raise exception 'Invalid batch'; end if;
 for item in select value x,ordinality idx from jsonb_array_elements(p_rows) with ordinality loop
  status:='ok';acc:=trim(coalesce(item.x->>'account',''));nm:=trim(coalesce(item.x->>'name',''));a:=null;m:=null;existing_id:=null;old_snapshot:=null;issue:=null;gross:=null;paid:=null;remaining:=null;new_row:=false;empty_row:=false;
  begin
   if acc!~'^[0-9]{11}$' or char_length(nm)>180 or octet_length(item.x::text)>4000 then status:='invalid_account';else
    select count(*) into duplicate_count from jsonb_array_elements(p_rows) j where trim(coalesce(j->>'account',''))=acc;
    if duplicate_count>1 then status:='duplicate_file';else
     select o.subscription_id,o.area,o.mahala,to_jsonb(o) into existing_id,a,m,old_snapshot from public.alnoor_account_overview o where o.subscription_number=acc;
     if not found then m:=substring(acc from 2 for 3);a:=case when m in ('710','712','714','716','718') then 'زيونة' when m in ('704','706') then 'الغدير' when m in ('105','506','508','510','720','722','724') then 'شارع فلسطين' end;new_row:=true;end if;
     if a is null or not exists(select 1 from public.staff_mahala_assignments s where s.staff_user_id=actor and s.area=a and s.mahala=m) then status:='not_in_scope';else
      empty_row:=coalesce((item.x->>'noData')::boolean,false);
      pending_payment:=coalesce(item.x->>'pendingPayment'='true',false);
      if empty_row then if item.x->>'gross' is not null or item.x->>'paid' is not null or item.x->>'remaining' is not null or item.x->>'issue' is not null then status:='invalid_amount';elsif nm<>'لا توجد بيانات' then status:='invalid_amount';end if;
      else
       issue:=(item.x->>'issue')::date;gross:=(item.x->>'gross')::numeric;paid:=(item.x->>'paid')::numeric;remaining:=(item.x->>'remaining')::numeric;
       if issue is null or issue>today or gross is null or abs(gross)>1000000000000 or round(gross,2)<>gross then
        status:='invalid_amount';
       elsif pending_payment then
        if paid is not null or remaining is not null or item.x->>'paymentDate' is not null then status:='invalid_amount';end if;
       elsif paid is null or remaining is null or paid<0 or abs(paid)>1000000000000 or abs(remaining)>2000000000000 or round(paid,2)<>paid or round(remaining,2)<>remaining or gross-paid<>remaining then
        status:='invalid_amount';
       end if;
      end if;
      if status='ok' and not alnoor_private.auditor_statement_fields_valid(item.x) then status:='invalid_statement';end if;
      if status='ok' and p_commit then insert into alnoor_private.auditor_excel_snapshot_rows(actor_id,import_id,account,area,mahala,payload,before_snapshot) values(actor,p_import_id,acc,a,m,item.x,old_snapshot) on conflict(actor_id,import_id,account) do nothing;status:='saved';end if;
     end if;
    end if;
   end if;
  exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow or invalid_datetime_format then status:='invalid_amount';end;
  if status in ('ok','saved') then accepted:=accepted+1;end if;
  results:=results||jsonb_build_array(jsonb_build_object('row_index',item.idx,'status',status,'area',case when status in ('ok','saved') then a end,'mahala',case when status in ('ok','saved') then m end,'new',case when status in ('ok','saved') then new_row end));
 end loop;
 return jsonb_build_object('rows',results,'accepted',accepted);
end $function$;
