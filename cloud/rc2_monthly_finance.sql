-- RC3 candidate, based on RC2 (neither migration has been applied to production).
-- Do not apply to production before tariff/activation approval.
-- The existing invoice/payment/aged-entry ledger remains the only monetary ledger.
create table alnoor_private.rc2_finance_settings(id boolean primary key default true check(id),enabled boolean not null default false);
insert into alnoor_private.rc2_finance_settings values(true,false);
create table alnoor_private.rc2_finance_periods(month_start date primary key check(extract(day from month_start)=1),state text not null check(state in ('open','closed')),opened_by uuid not null references auth.users(id),opened_at timestamptz not null default now(),closed_by uuid references auth.users(id),closed_at timestamptz);
create table alnoor_private.rc2_monthly_statements(
 subscription_id bigint not null references public.electricity_subscriptions(id),month_start date not null references alnoor_private.rc2_finance_periods(month_start),
 invoice_id text not null unique references public.alnoor_invoices(legacy_id),account_snapshot text not null,meter_snapshot text not null,category_snapshot text not null,
 previous_reading numeric(18,3) not null,previous_date date not null,later_reading numeric(18,3) not null,later_date date not null,
 reading_difference numeric(18,3) generated always as (later_reading-previous_reading) stored,
 meter_multiplier numeric(12,3) not null check(meter_multiplier between 0.001 and 1000000),multiplier_basis text not null check(multiplier_basis in ('unit','source_invoice','prior_statement')),
 units numeric(18,3) not null check(units>=0),energy_charge numeric(18,2) not null check(energy_charge>=0),other_fees numeric(18,2) not null check(other_fees>=0),
 prior_debt numeric(18,2) not null check(prior_debt>=0),current_charge numeric(18,2) not null check(current_charge=energy_charge+other_fees),
 total_due_at_issue numeric(18,2) not null check(total_due_at_issue=prior_debt+current_charge),credit_applied numeric(18,2) not null check(credit_applied>=0 and credit_applied<=current_charge),
 tariff_version text not null,tariff_snapshot jsonb not null,reader_id uuid not null references auth.users(id),approved_by uuid not null references auth.users(id),approved_at timestamptz not null default now(),
 primary key(subscription_id,month_start),check(later_reading>=previous_reading and units=(later_reading-previous_reading)*meter_multiplier),check(previous_date<month_start and later_date>=month_start and later_date<month_start+interval '1 month')
);
create table alnoor_private.rc2_payment_requests(request_id uuid primary key,invoice_id text not null references alnoor_private.rc2_monthly_statements(invoice_id),receipt_id text not null unique references public.alnoor_payments(legacy_id),amount numeric(18,2) not null check(amount>0),actor_id uuid not null references auth.users(id),recorded_at timestamptz not null default now());
alter table alnoor_private.rc2_finance_settings enable row level security;
alter table alnoor_private.rc2_finance_periods enable row level security;
alter table alnoor_private.rc2_monthly_statements enable row level security;
alter table alnoor_private.rc2_payment_requests enable row level security;
revoke all on alnoor_private.rc2_finance_settings,alnoor_private.rc2_finance_periods,alnoor_private.rc2_monthly_statements,alnoor_private.rc2_payment_requests from public,anon,authenticated;

-- Preserve unique legacy single-cash allocations; only new RC2 invoices support multiple receipts.
drop index public.alnoor_current_invoice_one_cash;
create unique index alnoor_current_invoice_one_cash on public.alnoor_payments(allocated_invoice_id) where allocated_invoice_id is not null and allocated_invoice_id not like 'rc2-monthly:%';

create function alnoor_private.rc2_tariff(p_units numeric,p_category text) returns jsonb
language plpgsql immutable security invoker set search_path='' as $$
declare fee numeric; u1 numeric;u2 numeric;u3 numeric;u4 numeric;energy numeric;
begin
 if p_units is null or p_units<0 or p_units>999999999999999 or round(p_units,3)<>p_units then return null;end if;
 fee:=case trim(p_category) when 'منزل' then 3000 when 'شقة' then 3000 when 'منزلي' then 3000 when 'سكني' then 3000 when 'المنزلي' then 3000 when 'تجاري' then 10000 when 'التجاري' then 10000 when 'معامل' then 25000 when 'المعامل' then 25000 when 'حكومي' then 25000 when 'الحكومي' then 25000 when 'صناعي' then 25000 when 'الصناعي' then 25000 else null end;
 if fee is null then return null;end if;
 u1:=least(p_units,1500);u2:=least(greatest(p_units-1500,0),1500);u3:=least(greatest(p_units-3000,0),1000);u4:=greatest(p_units-4000,0);
 energy:=round(u1*10+u2*35+u3*80+u4*120,2);
 if energy+fee>1000000000000 then return null;end if;
 return jsonb_build_object('version','rc3-company-proposed','units',p_units,'energy',energy,'fees',fee,'current',energy+fee,'bands',jsonb_build_array(jsonb_build_object('units',u1,'rate',10,'amount',u1*10),jsonb_build_object('units',u2,'rate',35,'amount',u2*35),jsonb_build_object('units',u3,'rate',80,'amount',u3*80),jsonb_build_object('units',u4,'rate',120,'amount',u4*120)));
end $$;
revoke all on function alnoor_private.rc2_tariff(numeric,text) from public,anon,authenticated;

-- Internal quote uses the existing approved readings and signed ledger balance.
-- A missing earlier month, non-unit multiplier or inconsistent ledger does not invent values.
create function alnoor_private.rc2_quote_internal(p_subscription bigint,p_month date) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare o public.alnoor_account_overview%rowtype;u alnoor_private.monthly_reading_uploads%rowtype;prev public.alnoor_readings%rowtype;tariff jsonb; current_charge numeric;prior numeric;credit numeric;basis text;difference numeric;actual_units numeric;today date:=(now() at time zone 'Asia/Baghdad')::date;
begin
 if p_month is null or p_month<>date_trunc('month',p_month)::date or p_month>date_trunc('month',today)::date then return jsonb_build_object('status','invalid_month');end if;
 select * into o from public.alnoor_account_overview where subscription_id=p_subscription;
 if not found or o.data_status<>'complete' or nullif(trim(o.meter_reference),'') is null then return jsonb_build_object('status','missing_account');end if;
 if exists(select 1 from alnoor_private.rc2_monthly_statements where subscription_id=p_subscription and month_start=p_month) or exists(select 1 from public.alnoor_invoices where subscription_id=p_subscription and issue_date>=p_month and issue_date<p_month+interval '1 month') or exists(select 1 from public.alnoor_readings where subscription_id=p_subscription and not opening and reading_date>=p_month and reading_date<p_month+interval '1 month') then return jsonb_build_object('status','already_issued');end if;
 select * into u from alnoor_private.monthly_reading_uploads where subscription_id=p_subscription and reading_month=p_month;
 if not found or u.reading_date<p_month or u.reading_date>=p_month+interval '1 month' or u.reading_date>today then return jsonb_build_object('status','missing_current_reading');end if;
 select * into prev from public.alnoor_readings where subscription_id=p_subscription and not opening and reading_date>=p_month-interval '1 month' and reading_date<p_month order by reading_date desc,legacy_id desc limit 1;
 if not found then return jsonb_build_object('status','missing_previous_month');end if;
 if exists(select 1 from public.alnoor_readings r where r.subscription_id=p_subscription and not r.opening and r.reading_date=prev.reading_date and r.reading_value is distinct from prev.reading_value) then return jsonb_build_object('status','ambiguous_previous');end if;
 if exists(select 1 from alnoor_private.rc2_monthly_statements s where s.subscription_id=p_subscription and s.month_start=(p_month-interval '1 month')::date and (s.meter_snapshot is distinct from o.meter_reference or s.meter_multiplier is distinct from o.meter_multiplier)) then return jsonb_build_object('status','multiplier_review');end if;
 if u.reading_value is null or prev.reading_value is null or u.reading_value<0 or prev.reading_value<0 or u.reading_value<prev.reading_value then return jsonb_build_object('status','lower_reading');end if;
 if o.meter_multiplier is null or o.meter_multiplier not between 0.001 and 1000000 or round(o.meter_multiplier,3)<>o.meter_multiplier then return jsonb_build_object('status','multiplier_review');end if;
 -- Non-unit factors need evidence that the source readings are unscaled. A
 -- prior RC3 statement is valid only for the same meter, factor and raw reading.
 if o.meter_multiplier=1 then basis:='unit';
 elsif exists(select 1 from alnoor_private.rc2_monthly_statements s where s.subscription_id=p_subscription and s.month_start=(p_month-interval '1 month')::date and s.meter_snapshot=o.meter_reference and s.meter_multiplier=o.meter_multiplier and s.later_reading=prev.reading_value and s.later_date=prev.reading_date) then basis:='prior_statement';
 elsif exists(select 1 from public.alnoor_import_details d where d.subscription_id=p_subscription and d.source_multiplier=o.meter_multiplier and d.source_later_reading=prev.reading_value and d.source_later_date=prev.reading_date and d.source_previous_reading>=0 and d.source_later_reading>d.source_previous_reading and exists(select 1 from public.alnoor_invoices i where i.subscription_id=p_subscription and i.previous_reading=d.source_previous_reading and i.later_reading=d.source_later_reading and i.units=(d.source_later_reading-d.source_previous_reading)*o.meter_multiplier) and not exists(select 1 from public.alnoor_invoices i where i.subscription_id=p_subscription and i.previous_reading=d.source_previous_reading and i.later_reading=d.source_later_reading and i.units is distinct from (d.source_later_reading-d.source_previous_reading)*o.meter_multiplier)) then basis:='source_invoice';
 else return jsonb_build_object('status','multiplier_review');end if;
 if o.latest_reading is distinct from prev.reading_value or o.latest_reading_date is distinct from prev.reading_date then return jsonb_build_object('status','baseline_review');end if;
 if o.billed_amount is null or o.paid_amount is null or o.debt_amount is null or o.credit_amount is null or o.debt_amount<0 or o.credit_amount<0 or (o.debt_amount>0 and o.credit_amount>0) or o.billed_amount-o.paid_amount<>o.debt_amount-o.credit_amount then return jsonb_build_object('status','balance_review');end if;
 difference:=u.reading_value-prev.reading_value;actual_units:=difference*o.meter_multiplier;
 tariff:=alnoor_private.rc2_tariff(actual_units,o.category);if tariff is null then return jsonb_build_object('status','category_review');end if;
 current_charge:=(tariff->>'current')::numeric;prior:=o.debt_amount;credit:=least(current_charge,o.credit_amount);
 return tariff||jsonb_build_object('status','ready','subscription_id',p_subscription,'month',p_month,'account',o.subscription_number,'name',o.subscriber_name,'meter',o.meter_reference,'category',o.category,'area',o.area,'mahala',o.mahala,'previous',prev.reading_value,'previous_date',prev.reading_date,'later',u.reading_value,'later_date',u.reading_date,'reading_difference',difference,'meter_multiplier',o.meter_multiplier,'multiplier_basis',basis,'reader_id',u.auditor_id,'prior_debt',prior,'total',prior+current_charge,'credit_applied',credit,'current_remaining',current_charge-credit,'remaining_at_issue',prior+current_charge-credit);
end $$;
revoke all on function alnoor_private.rc2_quote_internal(bigint,date) from public,anon,authenticated;

create function alnoor_private.rc2_preview(p_month date,p_area text,p_category text,p_page int) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not coalesce(alnoor_private.staff_has_role(array['general_manager']),false) then raise exception 'Not authorized';end if;
 if p_month is null or p_month<>date_trunc('month',p_month)::date or p_month>date_trunc('month',now() at time zone 'Asia/Baghdad')::date then raise exception 'Invalid period';end if;
 with filtered as materialized(select o.subscription_id,o.subscription_number,o.subscriber_name,o.meter_reference,o.area,o.mahala,o.category from alnoor_private.monthly_reading_uploads u join public.alnoor_account_overview o using(subscription_id) where u.reading_month=p_month and (coalesce(p_area,'')='' or o.area=p_area) and (coalesce(p_category,'')='' or o.category=p_category)),
 quotes as materialized(select f.*,alnoor_private.rc2_quote_internal(subscription_id,p_month) quote from filtered f),
 rows_page as(select * from quotes order by subscription_number limit 50 offset (greatest(1,coalesce(p_page,1))-1)*50)
 select jsonb_build_object('month',p_month,'enabled',coalesce((select enabled from alnoor_private.rc2_finance_settings where id),false),'period',coalesce((select state from alnoor_private.rc2_finance_periods where month_start=p_month),'unopened'),'count',(select count(*) from quotes),'ready',(select count(*) from quotes where quote->>'status'='ready'),'totals',(select jsonb_build_object('units',coalesce(sum((quote->>'units')::numeric),0),'energy',coalesce(sum((quote->>'energy')::numeric),0),'fees',coalesce(sum((quote->>'fees')::numeric),0),'prior',coalesce(sum((quote->>'prior_debt')::numeric),0),'current',coalesce(sum((quote->>'current')::numeric),0),'total',coalesce(sum((quote->>'total')::numeric),0),'remaining',coalesce(sum((quote->>'remaining_at_issue')::numeric),0)) from quotes where quote->>'status'='ready'),'rows',coalesce((select jsonb_agg(to_jsonb(rows_page) order by subscription_number) from rows_page),'[]'::jsonb)) into result;
 return result;
end $$;

create function alnoor_private.rc2_period(p_month date,p_close boolean) returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['general_manager']),false) then raise exception 'Not authorized';end if;
 if not coalesce((select enabled from alnoor_private.rc2_finance_settings where id),false) or p_month is distinct from date_trunc('month',now() at time zone 'Asia/Baghdad')::date or p_close is null then raise exception 'Period unavailable';end if;
 if not p_close and coalesce((select current_month_collection_enabled from public.alnoor_operational_settings where id=true),true) then raise exception 'Legacy engine must be disabled first';end if;
 if p_close then update alnoor_private.rc2_finance_periods set state='closed',closed_by=actor,closed_at=now() where month_start=p_month and state='open';return found;end if;
 insert into alnoor_private.rc2_finance_periods(month_start,state,opened_by) values(p_month,'open',actor) on conflict(month_start) do nothing;return found;
end $$;

create function alnoor_private.rc2_issue(p_subscription bigint,p_month date,p_expected_reading numeric) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();q jsonb;o public.alnoor_account_overview%rowtype;invoice text;today date:=(now() at time zone 'Asia/Baghdad')::date;charge numeric;energy numeric;fees numeric;credit numeric;prior numeric;due numeric;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['general_manager']),false) then raise exception 'Not authorized';end if;
 if not coalesce((select enabled from alnoor_private.rc2_finance_settings where id),false) or p_month is distinct from date_trunc('month',today)::date then raise exception 'RC2 billing disabled or period invalid';end if;
 if coalesce((select current_month_collection_enabled from public.alnoor_operational_settings where id=true),true) then raise exception 'Legacy engine must be disabled first';end if;
 perform 1 from alnoor_private.rc2_finance_periods where month_start=p_month and state='open' for update;if not found then raise exception 'Period not open';end if;
 select * into o from public.alnoor_account_overview where subscription_id=p_subscription for update;if not found then raise exception 'Account unavailable';end if;
 if exists(select 1 from alnoor_private.rc2_monthly_statements where subscription_id=p_subscription and month_start=p_month) then return jsonb_build_object('ok',true,'already',true);end if;
 q:=alnoor_private.rc2_quote_internal(p_subscription,p_month);if q->>'status'<>'ready' or p_expected_reading is distinct from (q->>'later')::numeric then raise exception 'Reading requires review';end if;
 charge:=(q->>'current')::numeric;energy:=(q->>'energy')::numeric;fees:=(q->>'fees')::numeric;credit:=(q->>'credit_applied')::numeric;prior:=(q->>'prior_debt')::numeric;due:=charge-credit;
 invoice:='rc2-monthly:'||to_char(p_month,'YYYYMM')||':'||p_subscription;
 insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values(invoice,p_subscription,(q->>'later_date')::date,(q->>'later')::numeric,false);
 -- Existing ledger semantics: billed_amount records only the NEW current charge,
 -- never the carried balance. Current_amount remains energy and fees stay separate.
 insert into public.alnoor_invoices(legacy_id,subscription_id,invoice_number,issue_date,billed_amount,current_amount,fees_amount,prior_debt,source_paid,source_remaining,previous_reading,later_reading,units) values(invoice,p_subscription,'N-'||to_char(p_month,'YYYYMM')||'-'||p_subscription,today,charge,energy,fees,prior,credit,due,(q->>'previous')::numeric,(q->>'later')::numeric,(q->>'units')::numeric);
 insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,area,mahala) values(p_subscription,'i:'||invoice,1,today,today,charge,o.area,o.mahala);
 update public.alnoor_account_overview set invoice_count=invoice_count+1,latest_invoice_date=today,earliest_invoice_date=coalesce(earliest_invoice_date,today),latest_reading=(q->>'later')::numeric,latest_reading_date=(q->>'later_date')::date,billed_amount=billed_amount+charge,debt_amount=greatest(billed_amount+charge-paid_amount,0),credit_amount=greatest(paid_amount-billed_amount-charge,0) where subscription_id=p_subscription;
 insert into alnoor_private.rc2_monthly_statements(subscription_id,month_start,invoice_id,account_snapshot,meter_snapshot,category_snapshot,previous_reading,previous_date,later_reading,later_date,meter_multiplier,multiplier_basis,units,energy_charge,other_fees,prior_debt,current_charge,total_due_at_issue,credit_applied,tariff_version,tariff_snapshot,reader_id,approved_by) values(p_subscription,p_month,invoice,o.subscription_number,o.meter_reference,o.category,(q->>'previous')::numeric,(q->>'previous_date')::date,(q->>'later')::numeric,(q->>'later_date')::date,(q->>'meter_multiplier')::numeric,q->>'multiplier_basis',(q->>'units')::numeric,energy,fees,prior,charge,prior+charge,credit,q->>'version',q->'bands',(q->>'reader_id')::uuid,actor);
 return jsonb_build_object('ok',true,'invoice',invoice,'current',charge,'prior',prior,'total',prior+charge,'remaining',prior+due);
end $$;

create function alnoor_private.rc2_collect(p_invoice text,p_request uuid,p_amount numeric) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();s alnoor_private.rc2_monthly_statements%rowtype;o public.alnoor_account_overview%rowtype;i public.alnoor_invoices%rowtype;existing alnoor_private.rc2_payment_requests%rowtype;login text;receipt text;today date:=(now() at time zone 'Asia/Baghdad')::date;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['collector']),false) then raise exception 'Not authorized';end if;
 if not coalesce((select enabled from alnoor_private.rc2_finance_settings where id),false) or p_request is null or p_amount is null or p_amount<=0 or round(p_amount,2)<>p_amount or p_amount>1000000000000 then raise exception 'Payment unavailable';end if;
 select * into s from alnoor_private.rc2_monthly_statements where invoice_id=p_invoice;if not found then raise exception 'Payment unavailable';end if;
 select * into o from public.alnoor_account_overview where subscription_id=s.subscription_id for update;
 if not coalesce(alnoor_private.staff_in_scope(array['collector'],o.area,o.mahala),false) then raise exception 'Not authorized';end if;
 select * into existing from alnoor_private.rc2_payment_requests where request_id=p_request;
 if found then if existing.actor_id=actor and existing.invoice_id=p_invoice and existing.amount=p_amount then return jsonb_build_object('ok',true,'already',true,'receipt',existing.receipt_id);end if;raise exception 'Payment reference unavailable';end if;
 select * into i from public.alnoor_invoices where legacy_id=s.invoice_id for update;
 if i.source_remaining is null or i.source_paid is null or i.source_remaining+i.source_paid<>s.current_charge or i.source_remaining<p_amount or o.debt_amount<p_amount or o.billed_amount-o.paid_amount<>o.debt_amount-o.credit_amount then raise exception 'Amount requires review';end if;
 select staff_login into login from public.staff_members where user_id=actor and active and staff_role='collector';if login is null then raise exception 'Not authorized';end if;
 receipt:='rc2-cash:'||p_request;
 insert into public.alnoor_payments(legacy_id,subscription_id,payment_date,amount,payment_method,receipt_number,collector_login,allocated_invoice_id) values(receipt,s.subscription_id,today,p_amount,'cash',receipt,login,s.invoice_id);
 insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,area,mahala,allocated_to) values(s.subscription_id,'p:'||receipt,0,today,today,-p_amount,o.area,o.mahala,'i:'||s.invoice_id);
 update public.alnoor_invoices set source_paid=source_paid+p_amount,source_remaining=source_remaining-p_amount where legacy_id=s.invoice_id;
 update public.alnoor_account_overview set paid_amount=paid_amount+p_amount,debt_amount=greatest(billed_amount-paid_amount-p_amount,0),credit_amount=greatest(paid_amount+p_amount-billed_amount,0) where subscription_id=s.subscription_id;
 insert into alnoor_private.rc2_payment_requests values(p_request,s.invoice_id,receipt,p_amount,actor,now());
 return jsonb_build_object('ok',true,'receipt',receipt,'remaining',i.source_remaining-p_amount);
end $$;

-- Read-only monthly statement projection. Historical balances remain unchanged.
create function alnoor_private.rc2_statements(p_month date,p_subscription bigint,p_page int) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;actor uuid:=auth.uid();
begin
 if actor is null then raise exception 'Not authorized';end if;
 if p_month is not null and p_month<>date_trunc('month',p_month)::date then raise exception 'Invalid period';end if;
 with filtered as materialized(select s.subscription_id,s.month_start,s.invoice_id,s.account_snapshot as account,s.meter_snapshot as meter,s.category_snapshot as category,o.subscriber_name as name,o.area,o.mahala,s.previous_reading,s.previous_date,s.later_reading,s.later_date,s.reading_difference,s.meter_multiplier,s.multiplier_basis,s.units,s.energy_charge,s.other_fees,s.prior_debt,s.current_charge,s.total_due_at_issue,s.credit_applied,s.tariff_version,s.tariff_snapshot,
 i.source_remaining as current_remaining,coalesce(i.source_paid,0)-s.credit_applied as cash_paid,o.debt_amount as account_debt_now,case when i.source_remaining=0 then 'paid' when i.source_paid>s.credit_applied then 'partial' else 'issued' end as status
 from alnoor_private.rc2_monthly_statements s join public.alnoor_invoices i on i.legacy_id=s.invoice_id join public.alnoor_account_overview o on o.subscription_id=s.subscription_id
 where (p_month is null or s.month_start=p_month) and (p_subscription is null or s.subscription_id=p_subscription) and alnoor_private.can_read_ledger(s.subscription_id)),
 page_rows as(select * from filtered order by month_start desc,account limit 50 offset (greatest(1,coalesce(p_page,1))-1)*50),
 unique_accounts as(select distinct subscription_id,account_debt_now from filtered)
 select jsonb_build_object('enabled',coalesce((select enabled from alnoor_private.rc2_finance_settings where id),false),'count',(select count(*) from filtered),'rows',coalesce((select jsonb_agg(to_jsonb(page_rows) order by month_start desc,account) from page_rows),'[]'::jsonb),'totals',(select jsonb_build_object('units',coalesce(sum(units),0),'energy',coalesce(sum(energy_charge),0),'fees',coalesce(sum(other_fees),0),'prior_at_issue',case when p_month is not null then coalesce(sum(prior_debt),0) end,'total_at_issue',case when p_month is not null then coalesce(sum(total_due_at_issue),0) end,'current',coalesce(sum(current_charge),0),'cash_paid',coalesce(sum(cash_paid),0),'credit_applied',coalesce(sum(credit_applied),0),'current_remaining',coalesce(sum(current_remaining),0),'account_balance_once',(select coalesce(sum(account_debt_now),0) from unique_accounts)) from filtered)) into result;
 return result;
end $$;

-- Only the existing authorized roles may call the explicit scoped server routes.
revoke all on function alnoor_private.rc2_preview(date,text,text,int),alnoor_private.rc2_period(date,boolean),alnoor_private.rc2_issue(bigint,date,numeric),alnoor_private.rc2_collect(text,uuid,numeric) from public,anon,authenticated;
grant execute on function alnoor_private.rc2_preview(date,text,text,int),alnoor_private.rc2_period(date,boolean),alnoor_private.rc2_issue(bigint,date,numeric),alnoor_private.rc2_collect(text,uuid,numeric) to authenticated;
create function public.alnoor_rc2_preview(p_month date,p_area text default '',p_category text default '',p_page int default 1) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.rc2_preview(p_month,p_area,p_category,p_page)$$;
create function public.alnoor_rc2_period(p_month date,p_close boolean) returns boolean language sql security invoker set search_path='' as $$select alnoor_private.rc2_period(p_month,p_close)$$;
create function public.alnoor_rc2_issue(p_subscription bigint,p_month date,p_expected_reading numeric) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.rc2_issue(p_subscription,p_month,p_expected_reading)$$;
create function public.alnoor_rc2_collect(p_invoice text,p_request uuid,p_amount numeric) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.rc2_collect(p_invoice,p_request,p_amount)$$;
revoke all on function public.alnoor_rc2_preview(date,text,text,int),public.alnoor_rc2_period(date,boolean),public.alnoor_rc2_issue(bigint,date,numeric),public.alnoor_rc2_collect(text,uuid,numeric) from public,anon;
grant execute on function public.alnoor_rc2_preview(date,text,text,int),public.alnoor_rc2_period(date,boolean),public.alnoor_rc2_issue(bigint,date,numeric),public.alnoor_rc2_collect(text,uuid,numeric) to authenticated;
revoke all on function alnoor_private.rc2_statements(date,bigint,int) from public,anon,authenticated;
grant execute on function alnoor_private.rc2_statements(date,bigint,int) to authenticated;
create function public.alnoor_rc2_statements(p_month date default null,p_subscription bigint default null,p_page int default 1) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.rc2_statements(p_month,p_subscription,p_page)$$;
revoke all on function public.alnoor_rc2_statements(date,bigint,int) from public,anon;
grant execute on function public.alnoor_rc2_statements(date,bigint,int) to authenticated;
