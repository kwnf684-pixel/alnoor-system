-- Keep the existing oldest-first rule for legacy/general payments, but allocate new monthly collections to the specific invoice.
create or replace function public.alnoor_aged_report(p_as_of date default null,p_from date default null,p_min_days int default 0,p_area text default '',p_mahala text default '',p_query text default '',p_page int default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare today date := (now() at time zone 'Asia/Baghdad')::date; day date := coalesce(p_as_of,today); result jsonb;
begin
 if day>today or p_from>day then raise exception 'Invalid report dates'; end if;
 if not coalesce((select auth.jwt()->>'aal')='aal2',false) then raise exception 'Not authorized'; end if;
 if not (select alnoor_private.staff_has_role(array['general_manager','district_manager'])) then raise exception 'Not authorized'; end if;
 with raw_entries as materialized (select * from public.alnoor_aged_entries where source_date<=day), allocations as (select allocated_to,sum(amount) as applied from raw_entries where allocated_to is not null group by allocated_to), entries as materialized (select e.subscription_id,e.source_id,e.segment,e.source_date,e.debt_date,e.amount+coalesce(a.applied,0) amount,e.origin_unknown,e.force_prior,e.area,e.mahala from raw_entries e left join allocations a on a.allocated_to=e.source_id and e.segment=1 where e.allocated_to is null), pool as (select subscription_id,sum(-amount) as credit from entries where amount<0 group by subscription_id),
 positives as (
   select e.*,coalesce(sum(amount) over(partition by subscription_id order by debt_date,force_prior desc,source_id,segment rows between unbounded preceding and 1 preceding),0) as previous_amount
   from entries e where amount>0
 ), remaining as (
   select e.*,greatest(0,e.amount-greatest(0,coalesce(p.credit,0)-e.previous_amount)) as remaining
   from positives e left join pool p using(subscription_id)
 ), balances as (
   select subscription_id,min(debt_date) filter(where remaining>0 and (debt_date<date_trunc('month',day)::date or force_prior)) oldest,
   sum(remaining) filter(where remaining>0 and (debt_date<date_trunc('month',day)::date or force_prior)) previous_due,
   sum(remaining) balance,bool_or(origin_unknown) filter(where remaining>0 and (debt_date<date_trunc('month',day)::date or force_prior)) origin_unknown
   from remaining group by subscription_id
 ), eligible as materialized (
   select b.*,a.subscriber_name as name,a.subscription_number as account,a.meter_reference as meter,a.area,a.mahala,day-b.oldest as days
   from balances b join public.alnoor_account_overview a using(subscription_id)
   where b.previous_due>0 and b.oldest is not null and (p_from is null or b.oldest>=p_from) and day-b.oldest>=greatest(0,coalesce(p_min_days,0))
 ), filtered as materialized (
   select *,((extract(year from day)-extract(year from oldest))*12+extract(month from day)-extract(month from oldest))::int as rawmonths
   from eligible where (coalesce(p_area,'')='' or area=p_area) and (coalesce(p_mahala,'')='' or mahala=p_mahala)
   and (coalesce(trim(p_query),'')='' or position(lower(trim(p_query)) in lower(coalesce(name,'')))>0 or position(trim(p_query) in account)>0 or position(trim(p_query) in coalesce(meter,''))>0)
 ), stats as (select count(*) n,coalesce(sum(previous_due),0) total,min(oldest) oldest,count(*) filter(where origin_unknown) unknown from filtered),
 pagination as (select *,greatest(1,((n+99)/100)::int) pages,least(greatest(1,coalesce(p_page,1)),greatest(1,((n+99)/100)::int)) page from stats),
 page_rows as (select f.*,rawmonths-case when (oldest+make_interval(months=>rawmonths))::date>day then 1 else 0 end as months from filtered f order by oldest,area,mahala,account limit 100 offset (select (page-1)*100 from pagination))
 select jsonb_build_object('day',day,'currentDay',today,'count',n,'total',total,'oldest',oldest,'unknown',unknown,'page',page,'pages',pages,
 'areas',coalesce((select jsonb_agg(jsonb_build_array(area,mahala) order by area,mahala) from (select distinct area,mahala from eligible) a),'[]'::jsonb),
 'rows',coalesce((select jsonb_agg(jsonb_build_object('name',r.name,'account',r.account,'area',r.area,'mahala',r.mahala,'oldest',r.oldest,'today',day,'days',r.days,'months',r.months,'remainderDays',day-(r.oldest+make_interval(months=>r.months))::date,'previousDue',r.previous_due,'balance',r.balance,'originUnknown',r.origin_unknown) order by r.oldest,r.area,r.mahala,r.account) from page_rows r),'[]'::jsonb)) into result from pagination;
 return result;
end $$;

create or replace function alnoor_private.manager_overdue_review_list(p_area text,p_mahala text,p_query text,p_page int)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare ref date; cutoff date; result jsonb;
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized'; end if;
 select (max(i.created_at) at time zone 'Asia/Baghdad')::date into ref from public.alnoor_invoices i;
 cutoff:=(ref-interval '2 months')::date;
 with raw_entries as materialized(select * from public.alnoor_aged_entries where source_date<=ref), allocations as(select allocated_to,sum(amount) applied from raw_entries where allocated_to is not null group by allocated_to), entries as materialized(select e.subscription_id,e.source_id,e.segment,e.source_date,e.debt_date,e.amount+coalesce(a.applied,0) amount,e.force_prior,e.origin_unknown,e.area,e.mahala from raw_entries e left join allocations a on a.allocated_to=e.source_id and e.segment=1 where e.allocated_to is null),
 pool as(select subscription_id,sum(-amount) credit from entries where amount<0 group by subscription_id),
 positives as(select e.*,coalesce(sum(amount) over(partition by subscription_id order by debt_date,force_prior desc,source_id,segment rows between unbounded preceding and 1 preceding),0) earlier from entries e where amount>0),
 remaining as(select e.subscription_id,e.debt_date,greatest(0,e.amount-greatest(0,coalesce(p.credit,0)-e.earlier)) due from positives e left join pool p using(subscription_id)),
 old as(select subscription_id,min(debt_date) oldest,sum(due) old_due from remaining where due>0 and debt_date<cutoff group by subscription_id),
 eligible as materialized(select o.subscription_id id,o.subscriber_name name,o.subscription_number account,o.meter_reference meter,o.area,o.mahala,o.debt_amount balance,old.oldest,least(old.old_due,o.debt_amount) due from old join public.alnoor_account_overview o using(subscription_id) left join alnoor_private.outage_review_tasks t using(subscription_id) where o.debt_amount>0 and (t.status is null or t.status='returned')),
 filtered as materialized(select * from eligible where (coalesce(p_area,'')='' or area=p_area) and (coalesce(p_mahala,'')='' or mahala=p_mahala) and (coalesce(trim(p_query),'')='' or position(lower(trim(p_query)) in lower(coalesce(name,'')))>0 or position(trim(p_query) in account)>0 or position(trim(p_query) in coalesce(meter,''))>0)),
 stats as(select count(*) n,coalesce(sum(due),0) total from filtered),
 pages as(select *,greatest(1,((n+49)/50)::int) pages,least(greatest(1,coalesce(p_page,1)),greatest(1,((n+49)/50)::int)) page from stats),
 page_rows as(select * from filtered order by oldest,area,mahala,account limit 50 offset (select (page-1)*50 from pages))
 select jsonb_build_object('referenceDate',ref,'cutoff',cutoff,'count',n,'total',total,'page',page,'pages',pages,'rows',coalesce((select jsonb_agg(to_jsonb(r) order by r.oldest,r.area,r.mahala,r.account) from page_rows r),'[]'::jsonb),'areas',coalesce((select jsonb_agg(jsonb_build_array(area,mahala) order by area,mahala) from(select distinct area,mahala from eligible) x),'[]'::jsonb),'officers',coalesce((select jsonb_agg(jsonb_build_object('id',user_id,'name',full_name,'login',staff_login) order by full_name) from public.staff_members where active and staff_role='outages'),'[]'::jsonb)) into result from pages;
 return result;
end $$;

create or replace function alnoor_private.director_report(p_mode text,p_query text,p_page int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); q text:=lower(trim(coalesce(p_query,''))); result jsonb; limit_rows int;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['district_manager'])) then raise exception 'Not authorized'; end if;
 if p_mode is null or p_mode not in ('overview','subscribers','unpaid','paid') then raise exception 'Invalid mode'; end if;
 limit_rows:=case when p_mode='subscribers' then 500 else 100 end;
 with scope as materialized(select o.subscription_id,o.subscription_number,o.subscriber_name,o.area,o.mahala,o.alley,o.house_number,o.subscription_reference,o.meter_reference,o.latest_reading,o.debt_amount,o.invoice_count,o.billed_amount,o.paid_amount from public.alnoor_account_overview o where (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=actor)),
 filtered as materialized(select * from scope where q='' or position(q in lower(subscriber_name))>0 or position(q in lower(subscription_number))>0 or position(q in lower(coalesce(subscription_reference,'')))>0),
 targeted as materialized(select allocated_invoice_id,sum(amount) amount from public.alnoor_payments where allocated_invoice_id is not null group by allocated_invoice_id), targeted_accounts as materialized(select subscription_id,sum(amount) amount from public.alnoor_payments where allocated_invoice_id is not null group by subscription_id),
 pos as materialized(select i.legacy_id,coalesce(nullif(i.invoice_number,''),i.legacy_id) invoice_number,i.issue_date,i.subscription_id,f.subscriber_name,f.subscription_number,i.billed_amount due,coalesce(f.paid_amount,0)-coalesce(ta.amount,0) paid_pool,coalesce(t.amount,0) targeted_paid,
 coalesce(sum(greatest(0,i.billed_amount-coalesce(t.amount,0))) over(partition by i.subscription_id order by i.issue_date,i.legacy_id rows between unbounded preceding and 1 preceding),0) previous_amount from public.alnoor_invoices i join filtered f using(subscription_id) left join targeted t on t.allocated_invoice_id=i.legacy_id left join targeted_accounts ta on ta.subscription_id=i.subscription_id where p_mode in ('unpaid','paid') and i.billed_amount>0),
 split as materialized(select *,greatest(0,due-targeted_paid-greatest(0,paid_pool-previous_amount)) remaining from pos),
 invoices as materialized(select * from split where (p_mode='paid' and remaining<0.001) or (p_mode='unpaid' and remaining>=0.001)),
 totals as(select (select count(*) from scope) scope_count,(select coalesce(sum(invoice_count),0) from scope) scope_invoices,(select coalesce(sum(billed_amount),0) from scope) scope_billed,(select coalesce(sum(debt_amount),0) from scope) scope_debt,
 case when p_mode in ('unpaid','paid') then (select count(*) from invoices) else (select count(*) from filtered) end n,
 case when p_mode='unpaid' then (select coalesce(sum(remaining),0) from invoices) when p_mode='paid' then (select coalesce(sum(due),0) from invoices) else (select coalesce(sum(debt_amount),0) from filtered) end total),
 pages as(select *,greatest(1,((n+limit_rows-1)/limit_rows)::int) pages,least(greatest(1,coalesce(p_page,1)),greatest(1,((n+limit_rows-1)/limit_rows)::int)) page from totals),
 subscriber_rows as(select subscriber_name,subscription_number,area,mahala,alley,house_number,subscription_reference,meter_reference,latest_reading,debt_amount,subscription_id from filtered where p_mode='subscribers' order by subscription_id limit limit_rows offset(select (page-1)*limit_rows from pages)),
 invoice_rows as(select invoice_number,subscriber_name,subscription_number,due,remaining,issue_date,legacy_id from invoices order by issue_date,legacy_id limit limit_rows offset(select (page-1)*limit_rows from pages))
 select jsonb_build_object('scopeCount',scope_count,'scopeInvoices',scope_invoices,'scopeBilled',scope_billed,'scopeDebt',scope_debt,'count',n,'total',total,'page',page,'pages',pages,
 'scopes',coalesce((select jsonb_agg(jsonb_build_array(a.area,a.mahala) order by a.area,a.mahala) from public.staff_mahala_assignments a where a.staff_user_id=actor),'[]'::jsonb),
 'rows',case when p_mode='subscribers' then coalesce((select jsonb_agg(to_jsonb(s) order by s.subscription_id) from subscriber_rows s),'[]'::jsonb) when p_mode in ('unpaid','paid') then coalesce((select jsonb_agg(to_jsonb(i) order by i.issue_date,i.legacy_id) from invoice_rows i),'[]'::jsonb) else '[]'::jsonb end) into result from pages;
 return result;
end $$;

create or replace function alnoor_private.outage_review_balances() returns table(subscription_id bigint,previous_due numeric,month_due numeric)
language sql stable security invoker set search_path='' as $$
 with dates as(select (now() at time zone 'Asia/Baghdad')::date today,date_trunc('month',now() at time zone 'Asia/Baghdad')::date first_day),
 allocations as(select allocated_to,sum(amount) applied from public.alnoor_aged_entries where allocated_to is not null group by allocated_to), targeted_accounts as(select subscription_id,sum(amount) amount from public.alnoor_payments where allocated_invoice_id is not null group by subscription_id), sums as(select e.subscription_id,sum(e.amount+coalesce(a.applied,0)) filter(where e.source_date<dates.first_day or (e.source_date<=dates.today and e.force_prior)) prior,
 sum(e.amount+coalesce(a.applied,0)) filter(where e.source_date>=dates.first_day-interval '1 month' and e.source_date<dates.first_day) billed_month from public.alnoor_aged_entries e left join allocations a on a.allocated_to=e.source_id and e.segment=1 cross join dates where e.source_id like 'i:%' group by e.subscription_id),
 p as(select o.subscription_id,least(coalesce(o.debt_amount,0),greatest(0,coalesce(s.prior,0)-(coalesce(o.paid_amount,0)-coalesce(ta.amount,0)))) previous_due,coalesce(s.prior,0) prior,coalesce(s.billed_month,0) billed_month,coalesce(o.paid_amount,0) paid from public.alnoor_account_overview o left join sums s using(subscription_id) left join targeted_accounts ta using(subscription_id))
 select p.subscription_id,p.previous_due,least(p.previous_due,greatest(0,p.billed_month-greatest(0,p.paid-(p.prior-p.billed_month)))) from p;
$$;
