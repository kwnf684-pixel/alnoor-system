-- Exact V53 director tabs, with server-side scope and oldest-first payment allocation.
create function alnoor_private.director_report(p_mode text,p_query text,p_page int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); q text:=lower(trim(coalesce(p_query,''))); result jsonb; limit_rows int;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['district_manager'])) then raise exception 'Not authorized'; end if;
 if p_mode is null or p_mode not in ('overview','subscribers','unpaid','paid') then raise exception 'Invalid mode'; end if;
 limit_rows:=case when p_mode='subscribers' then 500 else 100 end;
 with scope as materialized(select o.subscription_id,o.subscription_number,o.subscriber_name,o.area,o.mahala,o.alley,o.house_number,o.subscription_reference,o.meter_reference,o.latest_reading,o.debt_amount,o.invoice_count,o.billed_amount,o.paid_amount from public.alnoor_account_overview o where (o.area,o.mahala) in(select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=actor)),
 filtered as materialized(select * from scope where q='' or position(q in lower(subscriber_name))>0 or position(q in lower(subscription_number))>0 or position(q in lower(coalesce(subscription_reference,'')))>0),
 pos as materialized(select i.legacy_id,coalesce(nullif(i.invoice_number,''),i.legacy_id) invoice_number,i.issue_date,i.subscription_id,f.subscriber_name,f.subscription_number,i.billed_amount due,coalesce(f.paid_amount,0) paid_pool,
 coalesce(sum(i.billed_amount) over(partition by i.subscription_id order by i.issue_date,i.legacy_id rows between unbounded preceding and 1 preceding),0) previous_amount from public.alnoor_invoices i join filtered f using(subscription_id) where p_mode in ('unpaid','paid') and i.billed_amount>0),
 split as materialized(select *,greatest(0,due-greatest(0,paid_pool-previous_amount)) remaining from pos),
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
revoke execute on function alnoor_private.director_report(text,text,int) from public,anon,authenticated;
grant execute on function alnoor_private.director_report(text,text,int) to authenticated;
create function public.alnoor_director_report(p_mode text default 'subscribers',p_query text default '',p_page int default 1) returns jsonb language sql stable security invoker set search_path='' as $$select alnoor_private.director_report(p_mode,p_query,p_page);$$;
revoke execute on function public.alnoor_director_report(text,text,int) from public,anon;
grant execute on function public.alnoor_director_report(text,text,int) to authenticated;
