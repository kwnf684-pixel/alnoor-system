-- Canonical 20-column auditor statements. Add source metadata without changing existing amounts.
alter table public.alnoor_import_details
 add column source_serial text,
 add column source_previous_reading numeric(18,3),
 add column source_previous_date date,
 add column source_later_reading numeric(18,3),
 add column source_later_date date,
 add column source_duration integer,
 add column source_multiplier numeric(12,3),
 add column source_payment_date date,
 add column source_notes text;
create function alnoor_private.auditor_statement_fields_valid(p jsonb) returns boolean language plpgsql stable set search_path='' as $$
declare k text; v text; pv numeric; lv numeric; m numeric; d int; pd date; ld date; today date:=(now() at time zone 'Asia/Baghdad')::date;
begin
 foreach k in array array['previous','later','multiplier','duration'] loop
  v:=nullif(trim(p->>k),'');if v is null then continue;end if;
  if v!~'^[0-9]{1,15}(\\.[0-9]{1,3})?$' then return false;end if;
  if k='previous' then pv:=v::numeric;elsif k='later' then lv:=v::numeric;elsif k='multiplier' then m:=v::numeric;else if v!~'^[0-9]{1,7}$' then return false;end if;d:=v::int;end if;
 end loop;
 foreach k in array array['previousDate','laterDate','paymentDate'] loop
  v:=nullif(trim(p->>k),'');if v is null then continue;end if;
  if v!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or not pg_input_is_valid(v,'date') then return false;end if;
  if v::date>today or v::date<'1900-01-01'::date then return false;end if;
  if k='previousDate' then pd:=v::date;elsif k='laterDate' then ld:=v::date;end if;
 end loop;
 foreach k in array array['current','prior'] loop
  v:=nullif(trim(p->>k),'');if v is not null and (v!~'^[+-]?[0-9]{1,13}(\\.[0-9]{1,2})?$' or abs(v::numeric)>1000000000000) then return false;end if;
 end loop;
 if m is not null and (m<=0 or m>1000000) then return false;end if;
 if d is not null and (d<0 or d>1000000) then return false;end if;
 if pv is not null and lv is not null and (lv<pv or (m is not null and (lv-pv)*m>999999999999999)) then return false;end if;
 if pd is not null and ld is not null and (ld<pd or (d is not null and d<>ld-pd)) then return false;end if;
 return char_length(coalesce(p->>'serial',''))<=80 and char_length(coalesce(p->>'notes',''))<=500;
exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then return false;
end $$;

create or replace function alnoor_private.import_readings_by_month(p_rows jsonb,p_commit boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();today date:=(now() at time zone 'Asia/Baghdad')::date;result jsonb;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 if p_rows is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows) not between 1 and 500 or p_commit is null then raise exception 'Invalid batch';end if;
 if p_commit then perform pg_advisory_xact_lock(72053001);end if;
 with raw as materialized (
  select ordinality row_index,trim(coalesce(value->>'account','')) account,trim(coalesce(value->>'reading','')) reading,trim(coalesce(value->>'date','')) date_text
  from jsonb_array_elements(p_rows) with ordinality x(value,ordinality)
 ),parsed as materialized (
  select *,case when reading~'^[0-9]{1,15}$' then reading::bigint end reading_value,
   case when date_text~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and pg_input_is_valid(date_text,'date') then date_text::date end reading_date
  from raw
 ),periods as materialized (
  select *,date_trunc('month',reading_date)::date reading_month,count(*) over(partition by account,date_trunc('month',reading_date)::date) duplicate_count from parsed
 ),scoped as materialized (
  select p.*,o.subscription_id,o.subscriber_name,o.category,o.meter_reference,o.alley,o.house_number from periods p left join public.alnoor_account_overview o on o.subscription_number=p.account
   and (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=actor)
 ),checked as materialized (
  select s.*,case
   when account!~'^[0-9]{11,30}$' then 'invalid_account'
   when reading_value is null then 'invalid_reading'
   when reading_date is null or reading_date>today or reading_date<'1900-01-01'::date then 'invalid_date'
   when duplicate_count>1 then 'duplicate_file'
   when subscription_id is null then 'not_in_scope'
   when exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and not r.opening and r.reading_date>=s.reading_month and r.reading_date<s.reading_month+interval '1 month') then 'already_approved'
   when exists(select 1 from alnoor_private.monthly_reading_uploads m where m.subscription_id=s.subscription_id and m.reading_month=s.reading_month) then 'already_registered'
   when exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and r.reading_date<=s.reading_date and r.reading_value>s.reading_value)
     or exists(select 1 from alnoor_private.monthly_reading_uploads m where m.subscription_id=s.subscription_id and m.reading_date<s.reading_date and m.reading_value>s.reading_value)
     or exists(select 1 from scoped n where n.subscription_id=s.subscription_id and n.row_index<>s.row_index and n.duplicate_count=1 and n.reading_date>=date '1900-01-01' and n.reading_date<=today and n.reading_date<s.reading_date and n.reading_value>s.reading_value) then 'below_previous'
   when exists(select 1 from public.alnoor_readings r where r.subscription_id=s.subscription_id and r.reading_date>s.reading_date and r.reading_value<s.reading_value)
     or exists(select 1 from alnoor_private.monthly_reading_uploads m where m.subscription_id=s.subscription_id and m.reading_date>s.reading_date and m.reading_value<s.reading_value)
     or exists(select 1 from scoped n where n.subscription_id=s.subscription_id and n.row_index<>s.row_index and n.duplicate_count=1 and n.reading_date>=date '1900-01-01' and n.reading_date<=today and n.reading_date>s.reading_date and n.reading_value<s.reading_value) then 'above_next'
   else 'ok' end reason
  from scoped s
 ),inserted as (
  insert into alnoor_private.monthly_reading_uploads(subscription_id,reading_month,reading_date,reading_value,auditor_id)
  select subscription_id,reading_month,reading_date,reading_value,actor from checked where p_commit and reason='ok'
  on conflict(subscription_id,reading_month) do nothing returning subscription_id,reading_month
 ),outcomes as (
  select c.row_index,c.account,c.reading_value,c.reading_date,c.reading_month,c.subscriber_name as name,c.category,c.meter_reference as meter,c.alley,c.house_number as house,
   case when p_commit and c.reason='ok' then case when i.subscription_id is not null then 'saved' else 'already_registered' end else c.reason end status
  from checked c left join inserted i on i.subscription_id=c.subscription_id and i.reading_month=c.reading_month
 )
 select jsonb_build_object('today',today,'rows',coalesce(jsonb_agg(to_jsonb(o) order by row_index),'[]'::jsonb),
   'accepted',count(*) filter(where status in ('ok','saved')),'rejected',count(*) filter(where status not in ('ok','saved'))) into result from outcomes o;
 return result;
end $$;
revoke all on function alnoor_private.auditor_statement_fields_valid(jsonb) from public,anon,authenticated;
create or replace function alnoor_private.auditor_excel_snapshot_import(p_import_id uuid,p_rows jsonb,p_commit boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); today date:=(now() at time zone 'Asia/Baghdad')::date; item record; acc text; nm text; a text; m text; existing_id bigint; old_snapshot jsonb; status text; new_row boolean; empty_row boolean; issue date; gross numeric; paid numeric; remaining numeric; results jsonb:='[]'::jsonb; duplicate_count int; accepted int:=0;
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
      if empty_row then if item.x->>'gross' is not null or item.x->>'paid' is not null or item.x->>'remaining' is not null or item.x->>'issue' is not null then status:='invalid_amount';elsif nm<>'لا توجد بيانات' then status:='invalid_amount';end if;
      else
       issue:=(item.x->>'issue')::date;gross:=(item.x->>'gross')::numeric;paid:=(item.x->>'paid')::numeric;remaining:=(item.x->>'remaining')::numeric;
       if issue is null or issue>today or gross is null or paid is null or remaining is null or paid<0 or abs(gross)>1000000000000 or abs(paid)>1000000000000 or abs(remaining)>2000000000000 or round(gross,2)<>gross or round(paid,2)<>paid or round(remaining,2)<>remaining or gross-paid<>remaining then status:='invalid_amount';end if;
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
end $$;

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
    insert into public.alnoor_account_overview(subscription_id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,category,alley,house_number,data_status,invoice_count,latest_invoice_date,earliest_invoice_date,latest_reading_date,latest_reading,billed_amount,paid_amount,debt_amount,credit_amount)
    select id,subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,legacy_category,alley,house_number,data_status,case when blank then 0 else 1 end,issue,issue,case when later_date is not null and later_value is not null then later_date when prev_date is not null and prev_value is not null then prev_date end,case when later_date is not null and later_value is not null then later_value when prev_date is not null and prev_value is not null then prev_value end,gross,paid,case when blank then null else greatest(rem,0) end,case when blank then null else greatest(-rem,0) end from public.electricity_subscriptions where id=sid;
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
     if found and not exists(select 1 from public.alnoor_readings r where r.subscription_id=sid) and not exists(select 1 from alnoor_private.monthly_reading_uploads u where u.subscription_id=sid) then
      -- Complete a missing historical baseline from the identical source statement.
      if prev_date is not null and prev_value is not null then insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values('excel-prev:'||sid,sid,prev_date,prev_value,true);end if;
      if later_date is not null and later_value is not null then insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values('excel-later:'||sid,sid,later_date,later_value,false);end if;
      update public.alnoor_account_overview o set latest_reading_date=case when later_date is not null and later_value is not null then later_date when prev_date is not null and prev_value is not null then prev_date end,latest_reading=case when later_date is not null and later_value is not null then later_value when prev_date is not null and prev_value is not null then prev_value end
       where o.subscription_id=sid and o.latest_reading is null and ((later_date is not null and later_value is not null) or (prev_date is not null and prev_value is not null));
      update public.alnoor_invoices i set previous_reading=prev_value,later_reading=later_value,units=units_used where i.legacy_id='excel:'||sid and i.previous_reading is null and i.later_reading is null;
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

-- Return the same canonical record to the auditor's register without granting
-- direct access to the manager-only import detail table.
create or replace function alnoor_private.auditor_register_list_month(p_month date,p_missing_only boolean default false) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;first_day date:=date_trunc('month',p_month)::date;today date:=(now() at time zone 'Asia/Baghdad')::date;
begin
 if auth.uid() is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 if p_month is null or p_month<>first_day or p_month>date_trunc('month',today)::date or p_month<'1900-01-01'::date then raise exception 'Invalid month';end if;
 with scope as materialized(
  select o.* from public.alnoor_account_overview o where (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=auth.uid())
 ),approved as materialized(
  select distinct on(r.subscription_id) r.subscription_id,r.reading_value,r.reading_date from public.alnoor_readings r join scope s using(subscription_id)
   where not r.opening and r.reading_date>=first_day and r.reading_date<first_day+interval '1 month' order by r.subscription_id,r.reading_date desc,r.legacy_id desc
 ),joined as materialized(
  select s.*,coalesce(a.reading_value,u.reading_value) monthly_reading,coalesce(a.reading_date,u.reading_date) monthly_reading_date,
   case when a.subscription_id is not null then 'approved' when u.subscription_id is not null then 'registered' else 'missing' end monthly_status
  from scope s left join approved a using(subscription_id) left join alnoor_private.monthly_reading_uploads u on u.subscription_id=s.subscription_id and u.reading_month=first_day
 ),filtered as materialized(select * from joined where not coalesce(p_missing_only,false) or monthly_status='missing'),
 limited as(select * from filtered order by subscription_id limit 500),
 details as (
  select l.*,d.source_serial,d.source_notes,d.source_multiplier,d.source_duration,d.source_previous_reading,d.source_previous_date,d.source_later_reading,d.source_later_date,d.source_payment_date,
   i.legacy_id invoice_id,i.issue_date,i.current_amount,i.prior_debt,i.billed_amount statement_total,i.source_paid statement_paid,i.previous_reading invoice_previous,i.later_reading invoice_later,
   p.payment_date actual_payment_date,pr.reading_value previous_actual,pr.reading_date previous_actual_date,
   (i.legacy_id='excel:'||l.subscription_id or i.legacy_id is null) source_matches
  from limited l left join public.alnoor_import_details d using(subscription_id)
  left join lateral(select z.* from public.alnoor_invoices z where z.subscription_id=l.subscription_id order by (z.issue_date>=first_day and z.issue_date<first_day+interval '1 month') desc,z.issue_date desc,z.legacy_id desc limit 1) i on true
  left join lateral(select z.payment_date from public.alnoor_payments z where z.subscription_id=l.subscription_id and z.allocated_invoice_id=i.legacy_id order by z.payment_date desc,z.legacy_id desc limit 1) p on true
  left join lateral(select z.reading_value,z.reading_date from (
     select r.reading_value,r.reading_date from public.alnoor_readings r where r.subscription_id=l.subscription_id
     union all select u.reading_value,u.reading_date from alnoor_private.monthly_reading_uploads u where u.subscription_id=l.subscription_id
   ) z where z.reading_date<coalesce(l.monthly_reading_date,d.source_later_date,l.latest_reading_date) order by z.reading_date desc limit 1) pr on true
 ),values_for_row as (
  select x.*,
   case when monthly_reading_date is not null and monthly_reading_date is distinct from source_later_date then previous_actual else coalesce(case when source_matches then source_previous_reading end,invoice_previous,previous_actual) end shown_previous,
   case when monthly_reading_date is not null and monthly_reading_date is distinct from source_later_date then previous_actual_date else coalesce(case when source_matches then source_previous_date end,previous_actual_date) end shown_previous_date,
   coalesce(monthly_reading,case when source_matches then source_later_reading end,invoice_later,latest_reading) shown_later,
   coalesce(monthly_reading_date,case when source_matches then source_later_date end,case when invoice_later is null or invoice_later=latest_reading then latest_reading_date end) shown_later_date
  from details x
 )
 select jsonb_build_object('month',first_day,'count',(select count(*) from filtered),'registeredCount',(select count(*) from joined where monthly_status='registered'),'approvedCount',(select count(*) from joined where monthly_status='approved'),
 'rows',coalesce((select jsonb_agg(jsonb_build_object(
  'serial',source_serial,'account',subscription_number,'name',subscriber_name,'category',category,'meter',meter_reference,'alley',alley,'house',house_number,
  'previous',shown_previous,'previousDate',shown_previous_date,'later',shown_later,'laterDate',shown_later_date,
  'duration',case when shown_previous_date is not null and shown_later_date is not null then shown_later_date-shown_previous_date when source_matches then source_duration end,
  'multiplier',source_multiplier,'issue',issue_date,'current',current_amount,'prior',prior_debt,'gross',statement_total,'paid',statement_paid,
  'paymentDate',case when source_matches then source_payment_date else actual_payment_date end,'notes',source_notes,'monthly_status',monthly_status
 ) order by subscription_id) from values_for_row),'[]'::jsonb)) into result;
 return result;
end $$;

