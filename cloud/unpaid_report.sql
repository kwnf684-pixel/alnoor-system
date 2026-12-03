-- V53 unpaid lists: filtered total and 300 rows per page; manager only.
create function public.alnoor_unpaid_report(p_area text default '',p_mahala text default '',p_page int default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb;
begin
 if not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized'; end if;
 with scope as materialized(select subscription_id,subscription_number,subscriber_name,area,mahala,debt_amount from public.alnoor_account_overview),
 filtered as materialized(select * from scope where debt_amount>0 and (coalesce(p_area,'')='' or area=p_area) and (coalesce(p_mahala,'')='' or mahala=p_mahala)),
 stats as(select count(*) n,coalesce(sum(debt_amount),0) total from filtered),
 pages as(select *,greatest(1,((n+299)/300)::int) pages,least(greatest(1,coalesce(p_page,1)),greatest(1,((n+299)/300)::int)) page from stats),
 page_rows as(select * from filtered order by subscription_id limit 300 offset (select (page-1)*300 from pages))
 select jsonb_build_object('count',n,'total',total,'page',page,'pages',pages,'areas',coalesce((select jsonb_agg(jsonb_build_array(area,mahala) order by area,mahala) from(select distinct area,mahala from scope) a),'[]'::jsonb),'rows',coalesce((select jsonb_agg(to_jsonb(r) order by r.subscription_id) from page_rows r),'[]'::jsonb)) into result from pages;
 return result;
end $$;
revoke execute on function public.alnoor_unpaid_report(text,text,int) from public,anon;
grant execute on function public.alnoor_unpaid_report(text,text,int) to authenticated;
