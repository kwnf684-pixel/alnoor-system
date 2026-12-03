-- Read-only first-source-invoice projection for the original V53 manager's import review page.
create table public.alnoor_import_details (
 subscription_id bigint primary key references public.electricity_subscriptions(id),
 current_amount numeric(18,2),prior_debt numeric(18,2),source_total numeric(18,2),source_settlement text,
 all_invoice_total numeric(18,2),negative_invoice_total numeric(18,2)
);
alter table public.alnoor_import_details enable row level security;
revoke all on public.alnoor_import_details from public,anon,authenticated;
grant select on public.alnoor_import_details to authenticated;
create policy alnoor_import_manager_read on public.alnoor_import_details for select to authenticated using ((select auth.uid()) is not null and (select alnoor_private.staff_has_role(array['general_manager'])));
insert into public.alnoor_import_details
with first_invoice as (
 select distinct on(i.subscription_id) i.subscription_id,i.current_amount,i.prior_debt,i.billed_amount,nullif(d.payload->>'sourceSettlement','') source_settlement
 from public.alnoor_invoices i left join alnoor_private.legacy_record_details d on d.source_kind='invoice' and d.legacy_id=i.legacy_id
 order by i.subscription_id,i.issue_date,i.legacy_id
), totals as (select subscription_id,sum(billed_amount) billed_total,sum(least(0,billed_amount)) negative_total from public.alnoor_invoices group by subscription_id)
select o.subscription_id,f.current_amount,f.prior_debt,f.billed_amount,f.source_settlement,t.billed_total,t.negative_total
from public.alnoor_account_overview o left join first_invoice f using(subscription_id) left join totals t using(subscription_id);
create function public.alnoor_imported_records(p_query text default '') returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb; q text:=lower(trim(coalesce(p_query,'')));
begin
 if not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized'; end if;
 with source as materialized(select o.subscription_id,o.subscriber_name,o.subscription_number,o.meter_reference,o.area,o.mahala,o.category,o.latest_reading,o.latest_reading_date,o.paid_amount,o.debt_amount,o.data_status,d.current_amount,d.prior_debt,d.source_total,d.source_settlement,d.all_invoice_total,d.negative_invoice_total from public.alnoor_account_overview o join public.alnoor_import_details d using(subscription_id)),
 stats as (select count(*) n,coalesce(sum(all_invoice_total),0) billed,coalesce(sum(debt_amount),0) debt,coalesce(sum(negative_invoice_total),0) credits from source),
 matches as materialized(select * from source where q<>'' and (position(q in lower(subscriber_name))>0 or position(q in lower(subscription_number))>0 or position(q in lower(coalesce(meter_reference,'')))>0)),
 page_rows as (select subscriber_name,subscription_number,meter_reference,area,mahala,category,latest_reading,latest_reading_date,current_amount,prior_debt,source_total,paid_amount,debt_amount,source_settlement,data_status,subscription_id from matches order by subscription_id limit 100)
 select jsonb_build_object('accountCount',n,'billed',billed,'debt',debt,'signedCredits',credits,'count',(select count(*) from matches),'rows',coalesce((select jsonb_agg(to_jsonb(r) order by r.subscription_id) from page_rows r),'[]'::jsonb)) into result from stats;
 return result;
end $$;
revoke execute on function public.alnoor_imported_records(text) from public,anon;
grant execute on function public.alnoor_imported_records(text) to authenticated;
