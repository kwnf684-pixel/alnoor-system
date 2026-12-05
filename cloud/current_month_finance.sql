-- Separately authorize current-month bills; the historical-import and outage hold is preserved.
alter table public.alnoor_operational_settings add column current_month_collection_enabled boolean not null default true;
alter table public.alnoor_payments add column allocated_invoice_id text references public.alnoor_invoices(legacy_id);
create unique index alnoor_current_invoice_one_cash on public.alnoor_payments(allocated_invoice_id) where allocated_invoice_id is not null;
alter table public.alnoor_aged_entries add column allocated_to text;
create index alnoor_aged_allocation_idx on public.alnoor_aged_entries(allocated_to,source_date) where allocated_to is not null;
create table alnoor_private.current_month_billing (
 subscription_id bigint not null references public.electricity_subscriptions(id),reading_month date not null,
 invoice_id text not null unique references public.alnoor_invoices(legacy_id),approved_by uuid not null references auth.users(id),approved_at timestamptz not null default now(),
 collectible numeric(18,2) not null check(collectible>=0),receipt_id text unique references public.alnoor_payments(legacy_id),primary key(subscription_id,reading_month)
);
alter table alnoor_private.current_month_billing enable row level security;
revoke all on alnoor_private.current_month_billing from public,anon,authenticated;
create function alnoor_private.current_tariff(p_units numeric,p_category text) returns numeric language sql immutable security invoker set search_path='' as $$
 select case when p_units is null or p_units<0 then null
 when p_category='تجاري' then least(p_units,1000)*60+least(greatest(p_units-1000,0),1000)*80+greatest(p_units-2000,0)*120
 when p_category in ('منزل','شقة','منزلي','سكني') then least(p_units,1500)*10+least(greatest(p_units-1500,0),1500)*35+least(greatest(p_units-3000,0),1000)*80+greatest(p_units-4000,0)*120 else null end;
$$;
revoke all on function alnoor_private.current_tariff(numeric,text) from public,anon,authenticated;
create function alnoor_private.current_billing_preview(p_page int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare today date:=(now() at time zone 'Asia/Baghdad')::date; month_start date:=date_trunc('month',today)::date; result jsonb;
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized';end if;
 with staged as materialized(select u.subscription_id,o.subscription_number account,o.subscriber_name name,o.area,o.mahala,o.category,u.reading_date,u.reading_value,o.latest_reading previous,round(alnoor_private.current_tariff(u.reading_value-o.latest_reading,o.category)+3000,2) charge,o.credit_amount credit,
 case when b.invoice_id is not null then 'issued' when o.latest_reading is null or u.reading_value<o.latest_reading or (o.latest_reading_date is not null and u.reading_date<o.latest_reading_date) or o.data_status='no_data' or alnoor_private.current_tariff(u.reading_value-o.latest_reading,o.category) is null or exists(select 1 from public.alnoor_invoices i where i.subscription_id=u.subscription_id and i.issue_date>=month_start and i.issue_date<month_start+interval '1 month') or exists(select 1 from public.alnoor_readings r where r.subscription_id=u.subscription_id and not r.opening and r.reading_date>=month_start and r.reading_date<month_start+interval '1 month') then 'review' else 'ready' end status from alnoor_private.monthly_reading_uploads u join public.alnoor_account_overview o using(subscription_id) left join alnoor_private.current_month_billing b on b.subscription_id=u.subscription_id and b.reading_month=u.reading_month where u.reading_month=month_start),
 pending as(select * from staged where status<>'issued'),p as(select * from pending order by account limit 100 offset (greatest(1,coalesce(p_page,1))-1)*100)
 select jsonb_build_object('month',month_start,'pending',(select count(*) from pending),'ready',(select count(*) from pending where status='ready'),'review',(select count(*) from pending where status='review'),'issued',(select count(*) from alnoor_private.current_month_billing where reading_month=month_start),'rows',coalesce((select jsonb_agg(to_jsonb(p) order by account) from p),'[]'::jsonb)) into result;
 return result;
end $$;
create function alnoor_private.approve_current_bill(p_subscription bigint,p_reading numeric,p_charge numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); today date:=(now() at time zone 'Asia/Baghdad')::date; month_start date:=date_trunc('month',today)::date; o public.alnoor_account_overview%rowtype; u alnoor_private.monthly_reading_uploads%rowtype; fee numeric:=3000; energy numeric; charge numeric; credit_used numeric; due numeric; invoice_id text; reading_id text;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized';end if;
 if not coalesce((select current_month_collection_enabled from public.alnoor_operational_settings where id=true),false) then raise exception 'Current billing disabled';end if;
 select * into o from public.alnoor_account_overview where subscription_id=p_subscription for update;if not found then raise exception 'Missing account';end if;
 select * into u from alnoor_private.monthly_reading_uploads where subscription_id=p_subscription and reading_month=month_start;
 if not found or u.reading_date>today or o.data_status='no_data' or o.latest_reading is null or u.reading_value<o.latest_reading or u.reading_date<o.latest_reading_date then raise exception 'Reading requires review';end if;
 if exists(select 1 from public.alnoor_invoices where subscription_id=p_subscription and issue_date>=month_start and issue_date<month_start+interval '1 month') or exists(select 1 from public.alnoor_readings where subscription_id=p_subscription and not opening and reading_date>=month_start and reading_date<month_start+interval '1 month') then raise exception 'Already issued';end if;
 energy:=round(alnoor_private.current_tariff(u.reading_value-o.latest_reading,o.category),2);charge:=energy+fee;
 if charge is null or charge<=0 or charge>1000000000000 or p_reading is distinct from u.reading_value::numeric or p_charge is distinct from charge then raise exception 'Quote changed or invalid tariff';end if;
 credit_used:=least(charge,greatest(coalesce(o.credit_amount,0),0));due:=charge-credit_used;
 invoice_id:='monthly:'||to_char(month_start,'YYYYMM')||':'||p_subscription;reading_id:='monthly:'||to_char(month_start,'YYYYMM')||':'||p_subscription;
 insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value,opening) values(reading_id,p_subscription,u.reading_date,u.reading_value,false);
 insert into public.alnoor_invoices(legacy_id,subscription_id,invoice_number,issue_date,billed_amount,current_amount,fees_amount,prior_debt,source_paid,source_remaining,previous_reading,later_reading,units)
 values(invoice_id,p_subscription,'N-'||to_char(month_start,'YYYYMM')||'-'||p_subscription,today,charge,energy,fee,coalesce(o.debt_amount,0),credit_used,due,o.latest_reading,u.reading_value,u.reading_value-o.latest_reading);
 insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,area,mahala) values(p_subscription,'i:'||invoice_id,1,today,today,charge,o.area,o.mahala);
 update public.alnoor_account_overview set invoice_count=invoice_count+1,latest_invoice_date=today,earliest_invoice_date=coalesce(earliest_invoice_date,today),latest_reading=u.reading_value,latest_reading_date=u.reading_date,billed_amount=coalesce(billed_amount,0)+charge,debt_amount=greatest(coalesce(billed_amount,0)+charge-coalesce(paid_amount,0),0),credit_amount=greatest(coalesce(paid_amount,0)-coalesce(billed_amount,0)-charge,0) where subscription_id=p_subscription;
 insert into alnoor_private.current_month_billing(subscription_id,reading_month,invoice_id,approved_by,collectible) values(p_subscription,month_start,invoice_id,actor,due);
 return jsonb_build_object('ok',true,'invoice',invoice_id,'amount',due);
end $$;
create function alnoor_private.current_bill_status(p_accounts text[]) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb; month_start date:=date_trunc('month',now() at time zone 'Asia/Baghdad')::date;
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['collector'])) then raise exception 'Not authorized';end if;
 if p_accounts is null or cardinality(p_accounts)>50 then raise exception 'Invalid accounts';end if;
 select coalesce(jsonb_agg(jsonb_build_object('account',o.subscription_number,'invoice_id',b.invoice_id,'invoice_number',i.invoice_number,'date',i.issue_date,'remaining',i.source_remaining,'paid',b.receipt_id is not null or b.collectible=0,'enabled',coalesce((select current_month_collection_enabled from public.alnoor_operational_settings where id=true),false))), '[]'::jsonb) into result
 from public.alnoor_account_overview o join alnoor_private.current_month_billing b using(subscription_id) join public.alnoor_invoices i on i.legacy_id=b.invoice_id where o.subscription_number=any(p_accounts) and b.reading_month=month_start;
 return result;
end $$;
create function alnoor_private.collect_current_bill(p_invoice text,p_amount numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); today date:=(now() at time zone 'Asia/Baghdad')::date; month_start date:=date_trunc('month',today)::date; b alnoor_private.current_month_billing%rowtype; o public.alnoor_account_overview%rowtype; i public.alnoor_invoices%rowtype; login text; receipt text;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['collector'])) then raise exception 'Not authorized';end if;
 if not coalesce((select current_month_collection_enabled from public.alnoor_operational_settings where id=true),false) then raise exception 'Current billing disabled';end if;
 select * into b from alnoor_private.current_month_billing where invoice_id=p_invoice and reading_month=month_start for update;if not found then raise exception 'No current bill';end if;
 if b.receipt_id is not null then return jsonb_build_object('ok',true,'already',true,'receipt',b.receipt_id);end if;
 select * into o from public.alnoor_account_overview where subscription_id=b.subscription_id for update;
 select * into i from public.alnoor_invoices where legacy_id=b.invoice_id for update;
 if b.collectible<=0 or p_amount is distinct from b.collectible or i.source_remaining is distinct from b.collectible or coalesce(o.debt_amount,0)<b.collectible then raise exception 'Amount changed';end if;
 select staff_login into login from public.staff_members where user_id=actor and active and staff_role='collector';if login is null then raise exception 'Invalid collector';end if;
 receipt:='cash:'||b.invoice_id;
 insert into public.alnoor_payments(legacy_id,subscription_id,payment_date,amount,payment_method,receipt_number,collector_login,allocated_invoice_id) values(receipt,b.subscription_id,today,b.collectible,'cash',receipt,login,b.invoice_id);
 insert into public.alnoor_aged_entries(subscription_id,source_id,segment,source_date,debt_date,amount,area,mahala,allocated_to) values(b.subscription_id,'p:'||receipt,0,today,today,-b.collectible,o.area,o.mahala,'i:'||b.invoice_id);
 update public.alnoor_invoices set source_paid=coalesce(source_paid,0)+b.collectible,source_remaining=0 where legacy_id=b.invoice_id;
 update public.alnoor_account_overview set paid_amount=coalesce(paid_amount,0)+b.collectible,debt_amount=greatest(coalesce(billed_amount,0)-coalesce(paid_amount,0)-b.collectible,0),credit_amount=greatest(coalesce(paid_amount,0)+b.collectible-coalesce(billed_amount,0),0) where subscription_id=b.subscription_id;
 update alnoor_private.current_month_billing set receipt_id=receipt where invoice_id=b.invoice_id;
 return jsonb_build_object('ok',true,'receipt',receipt,'amount',b.collectible,'day',today);
end $$;
revoke all on function alnoor_private.current_billing_preview(int),alnoor_private.approve_current_bill(bigint,numeric,numeric),alnoor_private.current_bill_status(text[]),alnoor_private.collect_current_bill(text,numeric) from public,anon,authenticated;
grant execute on function alnoor_private.current_billing_preview(int),alnoor_private.approve_current_bill(bigint,numeric,numeric),alnoor_private.current_bill_status(text[]),alnoor_private.collect_current_bill(text,numeric) to authenticated;
create function public.alnoor_current_billing_preview(p_page int default 1) returns jsonb language sql stable security invoker set search_path='' as $$select alnoor_private.current_billing_preview(p_page);$$;
create function public.alnoor_approve_current_bill(p_subscription bigint,p_reading numeric,p_charge numeric) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.approve_current_bill(p_subscription,p_reading,p_charge);$$;
create function public.alnoor_current_bill_status(p_accounts text[]) returns jsonb language sql stable security invoker set search_path='' as $$select alnoor_private.current_bill_status(p_accounts);$$;
create function public.alnoor_collect_current_bill(p_invoice text,p_amount numeric) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.collect_current_bill(p_invoice,p_amount);$$;
revoke all on function public.alnoor_current_billing_preview(int),public.alnoor_approve_current_bill(bigint,numeric,numeric),public.alnoor_current_bill_status(text[]),public.alnoor_collect_current_bill(text,numeric) from public,anon,authenticated;
grant execute on function public.alnoor_current_billing_preview(int),public.alnoor_approve_current_bill(bigint,numeric,numeric),public.alnoor_current_bill_status(text[]),public.alnoor_collect_current_bill(text,numeric) to authenticated;
