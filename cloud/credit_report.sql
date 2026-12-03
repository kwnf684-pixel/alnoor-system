-- Exact V53 creditor-balance panel; existing per-account RLS remains authoritative.
create function public.alnoor_credit_report(p_area text default '',p_mahala text default '',p_query text default '',p_page int default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb;
begin
 if not (select alnoor_private.staff_has_role(array['general_manager','district_manager'])) then raise exception 'Not authorized'; end if;
 with scope as materialized (select subscription_number,subscriber_name,area,mahala,meter_reference,subscription_reference,credit_amount from public.alnoor_account_overview),
 credited as materialized(select * from scope where credit_amount>0),
 filtered as materialized(select * from credited where (coalesce(p_area,'')='' or area=p_area) and (coalesce(p_mahala,'')='' or mahala=p_mahala)
 and (coalesce(trim(p_query),'')='' or position(lower(trim(p_query)) in lower(coalesce(subscriber_name,'')))>0 or position(lower(trim(p_query)) in lower(coalesce(subscription_number,'')))>0 or position(lower(trim(p_query)) in lower(coalesce(meter_reference,'')))>0 or position(lower(trim(p_query)) in lower(coalesce(subscription_reference,'')))>0)),
 stats as(select count(*) n,coalesce(sum(credit_amount),0) total from filtered),
 pages as(select *,greatest(1,((n+99)/100)::int) pages,least(greatest(1,coalesce(p_page,1)),greatest(1,((n+99)/100)::int)) page from stats),
 page_rows as(select subscriber_name,subscription_number,area,mahala,credit_amount from filtered order by credit_amount desc,subscription_number limit 100 offset (select (page-1)*100 from pages))
 select jsonb_build_object('scopeCount',(select count(*) from credited),'scopeTotal',(select coalesce(sum(credit_amount),0) from credited),'count',n,'total',total,'page',page,'pages',pages,
 'areas',coalesce((select jsonb_agg(jsonb_build_array(area,mahala) order by area,mahala) from (select distinct area,mahala from scope) a),'[]'::jsonb),
 'rows',coalesce((select jsonb_agg(to_jsonb(r) order by r.credit_amount desc,r.subscription_number) from page_rows r),'[]'::jsonb)) into result from pages;
 return result;
end $$;
revoke execute on function public.alnoor_credit_report(text,text,text,int) from public,anon;
grant execute on function public.alnoor_credit_report(text,text,text,int) to authenticated;
