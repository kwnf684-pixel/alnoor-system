-- V53 ageing: split carried debt, consume credits/payments oldest-first, report prior months.
-- Imported snapshot is read-only while financial operations remain blocked.
create table public.alnoor_aged_entries (
  subscription_id bigint not null references public.electricity_subscriptions(id),
  source_id text not null, segment smallint not null, source_date date not null,
  debt_date date not null, amount numeric(18,2) not null,
  origin_unknown boolean not null default false, force_prior boolean not null default false,
  area text, mahala text, primary key(source_id,segment)
);
alter table public.alnoor_aged_entries enable row level security;
revoke all on public.alnoor_aged_entries from public,anon,authenticated;
grant select on public.alnoor_aged_entries to authenticated;
create policy alnoor_aged_scoped on public.alnoor_aged_entries for select to authenticated using (
 (select auth.uid()) is not null and (select auth.jwt()->>'aal')='aal2' and
 ((select alnoor_private.staff_has_role(array['general_manager'])) or
 ((select alnoor_private.staff_has_role(array['district_manager'])) and
 (area,mahala) in (select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=(select auth.uid())))));
insert into public.alnoor_aged_entries
with source as (
 select i.*,a.area,a.mahala,
 greatest(0,least(i.billed_amount,coalesce((d.payload->>'sourcePriorAmount')::numeric,0))) as carried,
 coalesce(nullif(d.payload->>'sourceDebtDate','')::date,i.issue_date) as carried_date,
 coalesce((d.payload ? 'sourceTotal') and coalesce(i.prior_debt,0)>0,false) as unknown_origin
 from public.alnoor_invoices i join public.alnoor_account_overview a using(subscription_id)
 left join alnoor_private.legacy_record_details d on d.source_kind='invoice' and d.legacy_id=i.legacy_id
)
select subscription_id,'i:'||legacy_id,0,issue_date,carried_date,carried,true,true,area,mahala from source where carried>0
union all
select subscription_id,'i:'||legacy_id,1,issue_date,issue_date,billed_amount-carried,(carried=0 and unknown_origin),false,area,mahala from source where billed_amount<>carried
union all
select p.subscription_id,'p:'||p.legacy_id,0,p.payment_date,p.payment_date,-p.amount,false,false,a.area,a.mahala
from public.alnoor_payments p join public.alnoor_account_overview a using(subscription_id);
create index alnoor_aged_scope_idx on public.alnoor_aged_entries(area,mahala,subscription_id);
create index alnoor_aged_date_idx on public.alnoor_aged_entries(source_date,subscription_id);
analyze public.alnoor_aged_entries;

create function public.alnoor_aged_report(p_as_of date default null,p_from date default null,p_min_days int default 0,p_area text default '',p_mahala text default '',p_query text default '',p_page int default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare today date := (now() at time zone 'Asia/Baghdad')::date; day date := coalesce(p_as_of,today); result jsonb;
begin
 if day>today or p_from>day then raise exception 'Invalid report dates'; end if;
 if not coalesce((select auth.jwt()->>'aal')='aal2',false) then raise exception 'Not authorized'; end if;
 if not (select alnoor_private.staff_has_role(array['general_manager','district_manager'])) then raise exception 'Not authorized'; end if;
 with entries as materialized (
   select * from public.alnoor_aged_entries where source_date<=day
 ), pool as (select subscription_id,sum(-amount) as credit from entries where amount<0 group by subscription_id),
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
revoke execute on function public.alnoor_aged_report(date,date,int,text,text,text,int) from public,anon;
grant execute on function public.alnoor_aged_report(date,date,int,text,text,text,int) to authenticated;
