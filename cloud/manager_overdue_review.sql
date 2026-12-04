-- Report only: overdue debt documented more than two calendar months before the last invoice-data update.
-- Administrative referral continues through the existing audited outage workflow; this does not execute a cut.
create function alnoor_private.manager_overdue_review_list(p_area text,p_mahala text,p_query text,p_page int)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare ref date; cutoff date; result jsonb;
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized'; end if;
 select (max(i.created_at) at time zone 'Asia/Baghdad')::date into ref from public.alnoor_invoices i;
 cutoff:=(ref-interval '2 months')::date;
 with entries as materialized(select * from public.alnoor_aged_entries where source_date<=ref),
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
revoke execute on function alnoor_private.manager_overdue_review_list(text,text,text,int) from public,anon,authenticated;
grant execute on function alnoor_private.manager_overdue_review_list(text,text,text,int) to authenticated;
create function public.alnoor_manager_overdue_review_list(p_area text default '',p_mahala text default '',p_query text default '',p_page int default 1) returns jsonb language sql stable security invoker set search_path='' as $$ select alnoor_private.manager_overdue_review_list(p_area,p_mahala,p_query,p_page); $$;
revoke execute on function public.alnoor_manager_overdue_review_list(text,text,text,int) from public,anon;
grant execute on function public.alnoor_manager_overdue_review_list(text,text,text,int) to authenticated;
