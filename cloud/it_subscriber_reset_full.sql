-- Full reset requires additional explicit consent, authenticated IT role, and backup.
alter table alnoor_private.subscriber_reset_audit add column financial_reset boolean not null default false, add column invoice_count bigint not null default 0, add column payment_count bigint not null default 0, add column outage_count bigint not null default 0;
create function alnoor_private.subscriber_reset_confirm_full(p_actor uuid,p_expected jsonb,p_phrase text,p_financial_phrase text) returns jsonb language plpgsql security definer set search_path='' as $$
declare current_counts jsonb; backup uuid:=gen_random_uuid(); actor_name text; actor_number text; backed bigint; removed bigint;
begin
 if p_phrase is distinct from 'حذف جميع المشتركين' or p_financial_phrase is distinct from 'حذف السجلات المالية' or p_actor is null then raise exception 'Invalid confirmation';end if;
 select full_name,coalesce(employee_number,staff_login) into actor_name,actor_number from public.staff_members where user_id=p_actor and active and staff_role='it_admin' for update;
 if not found then raise exception 'Not authorized';end if;
 perform pg_advisory_xact_lock(72053001);
 -- Block concurrent imports, financial writes, citizen links and dependent registrations.
 lock table public.electricity_subscriptions,public.alnoor_account_overview,public.alnoor_import_details,public.alnoor_invoices,public.alnoor_payments,public.alnoor_aged_entries,public.alnoor_readings,public.electricity_meters,public.citizen_subscription_links,public.alnoor_citizen_link_requests,public.alnoor_citizen_tickets,public.alnoor_auditor_import_review_rows,alnoor_private.current_month_billing,alnoor_private.auditor_excel_snapshot_rows,alnoor_private.auditor_excel_registered,alnoor_private.monthly_reading_uploads,alnoor_private.registration_events,alnoor_private.outage_review_events,alnoor_private.outage_review_tasks,alnoor_private.legacy_record_details,alnoor_private.report_export_rows,alnoor_private.report_export_jobs in share row exclusive mode;
 current_counts:=alnoor_private.subscriber_reset_preview(p_actor);
 if current_counts is distinct from p_expected then raise exception 'Preview changed';end if;
 insert into alnoor_private.subscriber_reset_archive(backup_id,source_table,payload)
 select backup,'electricity_subscriptions',to_jsonb(t) from public.electricity_subscriptions t
 union all select backup,'alnoor_account_overview',to_jsonb(t) from public.alnoor_account_overview t
 union all select backup,'alnoor_import_details',to_jsonb(t) from public.alnoor_import_details t
 union all select backup,'alnoor_readings',to_jsonb(t) from public.alnoor_readings t
 union all select backup,'electricity_meters',to_jsonb(t) from public.electricity_meters t
 union all select backup,'citizen_subscription_links',to_jsonb(t) from public.citizen_subscription_links t
 union all select backup,'alnoor_citizen_link_requests',to_jsonb(t) from public.alnoor_citizen_link_requests t
 union all select backup,'alnoor_citizen_tickets',to_jsonb(t) from public.alnoor_citizen_tickets t where subscription_id is not null
 union all select backup,'alnoor_auditor_import_review_rows',to_jsonb(t) from public.alnoor_auditor_import_review_rows t
 union all select backup,'auditor_excel_snapshot_rows',to_jsonb(t) from alnoor_private.auditor_excel_snapshot_rows t
 union all select backup,'auditor_excel_registered',to_jsonb(t) from alnoor_private.auditor_excel_registered t
 union all select backup,'monthly_reading_uploads',to_jsonb(t) from alnoor_private.monthly_reading_uploads t
 union all select backup,'registration_events',to_jsonb(t) from alnoor_private.registration_events t
 union all select backup,'legacy_record_details',to_jsonb(t) from alnoor_private.legacy_record_details t where source_kind in ('subscriber','reading','invoice','payment','import','outage')
 union all select backup,'alnoor_invoices',to_jsonb(t) from public.alnoor_invoices t
 union all select backup,'alnoor_payments',to_jsonb(t) from public.alnoor_payments t
 union all select backup,'alnoor_aged_entries',to_jsonb(t) from public.alnoor_aged_entries t
 union all select backup,'current_month_billing',to_jsonb(t) from alnoor_private.current_month_billing t
 union all select backup,'outage_review_events',to_jsonb(t) from alnoor_private.outage_review_events t
 union all select backup,'outage_review_tasks',to_jsonb(t) from alnoor_private.outage_review_tasks t
 union all select backup,'report_export_rows',to_jsonb(t) from alnoor_private.report_export_rows t
 union all select backup,'report_export_jobs',to_jsonb(t) from alnoor_private.report_export_jobs t;
 get diagnostics backed=row_count;
 if (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table='electricity_subscriptions')<>(current_counts->>'subscribers')::bigint
 or (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table in ('alnoor_auditor_import_review_rows','auditor_excel_snapshot_rows'))<>(current_counts->>'staging')::bigint then raise exception 'Backup verification failed';end if;
 if (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table='alnoor_invoices')<>(select count(*) from public.alnoor_invoices)
 or (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table='alnoor_payments')<>(select count(*) from public.alnoor_payments)
 or (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table='alnoor_aged_entries')<>(select count(*) from public.alnoor_aged_entries)
 or (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table='current_month_billing')<>(select count(*) from alnoor_private.current_month_billing) then raise exception 'Financial backup verification failed';end if;
 -- Preserve complaints and citizen accounts; only detach old account links.
 update public.alnoor_citizen_tickets set subscription_id=null where subscription_id is not null;
 delete from public.citizen_subscription_links;
 delete from public.alnoor_citizen_link_requests;
 delete from alnoor_private.monthly_reading_uploads;
 delete from alnoor_private.registration_events;
 delete from alnoor_private.auditor_excel_registered;
 delete from alnoor_private.auditor_excel_snapshot_rows;
 delete from public.alnoor_auditor_import_review_rows;
 delete from alnoor_private.report_export_rows;
 delete from alnoor_private.report_export_jobs;
 delete from alnoor_private.current_month_billing;
 delete from alnoor_private.outage_review_events;
 delete from alnoor_private.outage_review_tasks;
 delete from public.alnoor_aged_entries;
 delete from public.alnoor_payments;
 delete from public.alnoor_invoices;
 delete from public.alnoor_import_details;
 delete from public.alnoor_readings;
 delete from public.electricity_meters;
 delete from alnoor_private.legacy_record_details where source_kind in ('subscriber','reading','invoice','payment','import','outage');
 delete from public.electricity_subscriptions;
 get diagnostics removed=row_count;
 if removed<>(current_counts->>'subscribers')::bigint or exists(select 1 from public.electricity_subscriptions) or exists(select 1 from public.alnoor_account_overview) or exists(select 1 from public.citizen_subscription_links) or exists(select 1 from public.alnoor_invoices) or exists(select 1 from public.alnoor_payments) or exists(select 1 from public.alnoor_aged_entries) then raise exception 'Reset verification failed';end if;
 insert into alnoor_private.subscriber_reset_audit(id,actor_id,actor_name,actor_number,subscriber_count,staging_count,backup_rows,status,financial_reset,invoice_count,payment_count,outage_count)
 values(backup,p_actor,actor_name,actor_number,removed,(current_counts->>'staging')::bigint,backed,'completed',true,(current_counts->>'invoices')::bigint,(current_counts->>'payments')::bigint,(current_counts->>'outages')::bigint);
 return jsonb_build_object('ok',true,'deleted',removed,'remaining',0,'staging_deleted',(current_counts->>'staging')::bigint,'backup_id',backup,'backup_rows',backed,'invoices_deleted',(current_counts->>'invoices')::bigint,'payments_deleted',(current_counts->>'payments')::bigint,'executed_at',now());
end $$;

revoke all on function alnoor_private.subscriber_reset_confirm_full(uuid,jsonb,text,text) from public,anon,authenticated,service_role;
grant execute on function alnoor_private.subscriber_reset_confirm_full(uuid,jsonb,text,text) to service_role;
create function public.alnoor_it_subscriber_reset_full(p_actor uuid,p_expected jsonb,p_phrase text,p_financial_phrase text) returns jsonb language sql security invoker set search_path='' set statement_timeout='55s' as $$select alnoor_private.subscriber_reset_confirm_full(p_actor,p_expected,p_phrase,p_financial_phrase)$$;
revoke all on function public.alnoor_it_subscriber_reset_full(uuid,jsonb,text,text) from public,anon,authenticated;
grant execute on function public.alnoor_it_subscriber_reset_full(uuid,jsonb,text,text) to service_role;
create or replace function alnoor_private.subscriber_reset_history(p_actor uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if p_actor is null or not exists(select 1 from public.staff_members where user_id=p_actor and active and staff_role='it_admin') then raise exception 'Not authorized';end if;
 return coalesce((select jsonb_agg(to_jsonb(t) order by t.executed_at desc) from (select id,actor_name,actor_number,executed_at,subscriber_count,staging_count,backup_rows,status,financial_reset,invoice_count,payment_count,outage_count from alnoor_private.subscriber_reset_audit order by executed_at desc limit 50) t),'[]');
end $$;

