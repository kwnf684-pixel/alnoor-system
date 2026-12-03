-- Read-only indexed projection of the imported accounts. All source rows remain intact.
create table public.alnoor_account_overview (
  subscription_id bigint primary key references public.electricity_subscriptions(id) on delete cascade,
  subscription_number text not null, subscriber_name text not null,
  area text, mahala text, meter_reference text, subscription_reference text, category text,
  alley text, house_number text, data_status text not null,
  invoice_count bigint not null, latest_invoice_date date, earliest_invoice_date date,
  latest_reading_date date, latest_reading numeric(18,3),
  billed_amount numeric(18,2), paid_amount numeric(18,2), debt_amount numeric(18,2), credit_amount numeric(18,2)
);
alter table public.alnoor_account_overview enable row level security;
revoke all on public.alnoor_account_overview from public,anon,authenticated;
create policy alnoor_overview_explicit_scope on public.alnoor_account_overview for select to authenticated using (
  (select auth.uid()) is not null and (
    ((select auth.jwt()->>'aal')='aal2' and (
      (select alnoor_private.staff_has_role(array['general_manager']))
      or ((select alnoor_private.staff_has_role(array['auditor','district_manager','collector'])) and
        (area,mahala) in (select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=(select auth.uid())))
    ))
    or subscription_id in (select l.subscription_id from public.citizen_subscription_links l where l.user_id=(select auth.uid()))
  )
);
grant select on public.alnoor_account_overview to authenticated;
create index alnoor_overview_account_idx on public.alnoor_account_overview(subscription_number);
create index alnoor_overview_scope_idx on public.alnoor_account_overview(area,mahala,subscription_id);
create index alnoor_overview_credit_idx on public.alnoor_account_overview(credit_amount desc,subscription_id) where credit_amount>0;
create index alnoor_overview_debt_idx on public.alnoor_account_overview(debt_amount desc,subscription_id) where debt_amount>0;

insert into public.alnoor_account_overview
with b as (select subscription_id,count(*) as invoice_count,sum(billed_amount) as amount,max(issue_date) as latest,min(issue_date) as earliest from public.alnoor_invoices group by subscription_id),
 p as (select subscription_id,sum(amount) as amount from public.alnoor_payments group by subscription_id),
 r as (select distinct on(subscription_id) subscription_id,reading_date,reading_value from public.alnoor_readings order by subscription_id,reading_date desc,legacy_id desc)
select s.id,s.subscription_number,s.subscriber_name,s.area,s.mahala,s.meter_reference,s.subscription_reference,s.legacy_category,s.alley,s.house_number,s.data_status,
 coalesce(b.invoice_count,0),b.latest,b.earliest,r.reading_date,r.reading_value,
 case when s.data_status='no_data' and b.amount is null and p.amount is null then null else coalesce(b.amount,0) end,
 case when s.data_status='no_data' and b.amount is null and p.amount is null then null else coalesce(p.amount,0) end,
 case when s.data_status='no_data' and b.amount is null and p.amount is null then null else greatest(coalesce(b.amount,0)-coalesce(p.amount,0),0) end,
 case when s.data_status='no_data' and b.amount is null and p.amount is null then null else greatest(coalesce(p.amount,0)-coalesce(b.amount,0),0) end
from public.electricity_subscriptions s left join b on b.subscription_id=s.id left join p on p.subscription_id=s.id left join r on r.subscription_id=s.id
where s.legacy_account_id is not null;
analyze public.alnoor_account_overview;

create view public.alnoor_account_summary with(security_invoker=true) as
select count(*) as account_count,coalesce(sum(invoice_count),0) as invoice_count,
 coalesce(sum(billed_amount),0) as billed_total,coalesce(sum(paid_amount),0) as paid_total,
 coalesce(sum(debt_amount),0) as debt_total,coalesce(sum(credit_amount),0) as credit_total,
 count(*) filter(where credit_amount>0) as credit_count,count(*) filter(where debt_amount>0) as debt_count
from public.alnoor_account_overview;
revoke all on public.alnoor_account_summary from public,anon,authenticated;
grant select on public.alnoor_account_summary to authenticated;
