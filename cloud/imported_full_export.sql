create function public.alnoor_imported_records_export(p_query text default '',p_page int default 1) returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb; q text:=lower(trim(coalesce(p_query,'')));
begin
 if not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized'; end if;
 with source as materialized(select o.subscription_id,o.subscriber_name,o.subscription_number,o.meter_reference,o.area,o.mahala,o.category,o.latest_reading,o.latest_reading_date,o.paid_amount,o.debt_amount,o.data_status,d.current_amount,d.prior_debt,d.source_total,d.source_settlement from public.alnoor_account_overview o left join public.alnoor_import_details d using(subscription_id)),
 matches as materialized(select * from source where q='' or position(q in lower(subscriber_name))>0 or position(q in lower(subscription_number))>0 or position(q in lower(coalesce(meter_reference,'')))>0),
 stats as (select count(*) n from matches),
 pages as(select n,greatest(1,((n+299)/300)::int) pages,least(greatest(1,coalesce(p_page,1)),greatest(1,((n+299)/300)::int)) page from stats),
 page_rows as(select * from matches order by subscription_id limit 300 offset (select (page-1)*300 from pages))
 select jsonb_build_object('count',n,'page',page,'pages',pages,'rows',coalesce((select jsonb_agg(to_jsonb(r) order by r.subscription_id) from page_rows r),'[]'::jsonb)) into result from pages;
 return result;
end $$;
revoke execute on function public.alnoor_imported_records_export(text,int) from public,anon;
grant execute on function public.alnoor_imported_records_export(text,int) to authenticated;
