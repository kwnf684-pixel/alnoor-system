-- V53 finance history: current day, selected day and selected-month totals.
create function public.alnoor_finance_report(p_date date default null)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare today date:=(now() at time zone 'Asia/Baghdad')::date; chosen date:=coalesce(p_date,today); first_day date:=date_trunc('month',chosen)::date; next_month date:=(first_day+interval '1 month')::date; result jsonb;
begin
 if chosen>today then raise exception 'Invalid report date'; end if;
 if not (select alnoor_private.staff_has_role(array['general_manager','district_manager'])) then raise exception 'Not authorized'; end if;
 with p as materialized(select payment_date,amount,payment_method from public.alnoor_payments),
 payments as (select count(*) filter(where payment_method<>'imported' and payment_date=today) today_count,
 coalesce(sum(amount) filter(where payment_method<>'imported' and payment_date=today),0) today_amount,
 count(*) filter(where payment_method<>'imported' and payment_date=chosen) chosen_count,
 coalesce(sum(amount) filter(where payment_method<>'imported' and payment_date=chosen),0) chosen_amount,
 coalesce(sum(amount) filter(where payment_date>=first_day and payment_date<next_month),0) month_paid,
 coalesce(sum(amount) filter(where payment_method='imported'),0) imported_paid from p),
 invoices as(select coalesce(sum(amount),0) month_due from public.alnoor_aged_entries where source_id like 'i:%' and source_date>=first_day and source_date<next_month),
 debt as(select coalesce(sum(debt_amount),0) debt_total from public.alnoor_account_overview)
 select jsonb_build_object('today',today,'chosen',chosen,'todayCount',today_count,'todayAmount',today_amount,'chosenCount',chosen_count,'chosenAmount',chosen_amount,'monthDue',month_due,'monthPaid',month_paid,'importedPaid',imported_paid,'debt',debt_total) into result from payments,invoices,debt;
 return result;
end $$;
revoke execute on function public.alnoor_finance_report(date) from public,anon;
grant execute on function public.alnoor_finance_report(date) to authenticated;
