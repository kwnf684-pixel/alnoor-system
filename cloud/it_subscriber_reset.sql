-- Global subscriber reset is reserved for the active IT administrator after
-- password reauthentication in the server function. Financial data is a hard stop.
grant usage on schema alnoor_private to service_role;
create table alnoor_private.subscriber_reset_archive (
 backup_id uuid not null, source_table text not null, payload jsonb not null,
 archived_at timestamptz not null default now()
);
create index subscriber_reset_archive_backup_idx on alnoor_private.subscriber_reset_archive(backup_id);
create table alnoor_private.subscriber_reset_audit (
 id uuid primary key, actor_id uuid not null, actor_name text not null,
 actor_number text, executed_at timestamptz not null default now(),
 subscriber_count bigint not null, staging_count bigint not null,
 backup_rows bigint not null, status text not null check(status='completed')
);
alter table alnoor_private.subscriber_reset_archive enable row level security;
alter table alnoor_private.subscriber_reset_audit enable row level security;
revoke all on alnoor_private.subscriber_reset_archive,alnoor_private.subscriber_reset_audit from public,anon,authenticated,service_role;

create function alnoor_private.subscriber_reset_preview(p_actor uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if p_actor is null or not exists(select 1 from public.staff_members where user_id=p_actor and active and staff_role='it_admin') then raise exception 'Not authorized';end if;
 return jsonb_build_object(
 'subscribers',(select count(*) from public.electricity_subscriptions),
 'staging',(select count(*) from public.alnoor_auditor_import_review_rows)+(select count(*) from alnoor_private.auditor_excel_snapshot_rows),
 'invoices',(select count(*) from public.alnoor_invoices),
 'payments',(select count(*) from public.alnoor_payments),
 'financial',(select count(*) from public.alnoor_invoices)+(select count(*) from public.alnoor_payments)+(select count(*) from public.alnoor_aged_entries)+(select count(*) from alnoor_private.current_month_billing)
 +(select count(*) from public.alnoor_account_overview where coalesce(billed_amount,0)<>0 or coalesce(paid_amount,0)<>0 or coalesce(debt_amount,0)<>0 or coalesce(credit_amount,0)<>0)
 +(select count(*) from public.alnoor_import_details where coalesce(source_total,0)<>0 or coalesce(current_amount,0)<>0 or coalesce(prior_debt,0)<>0 or source_settlement is not null or coalesce(all_invoice_total,0)<>0 or coalesce(negative_invoice_total,0)<>0)
 +(select count(*) from alnoor_private.legacy_record_details where source_kind in ('invoice','payment','import')),
 'outages',(select count(*) from alnoor_private.outage_review_tasks)+(select count(*) from alnoor_private.outage_review_events),
 'fingerprint',(select md5(coalesce(string_agg(id::text,',' order by id),'')||':'||coalesce((select max(created_at)::text from public.alnoor_auditor_import_review_rows),'')||':'||coalesce((select max(created_at)::text from alnoor_private.auditor_excel_snapshot_rows),'')) from public.electricity_subscriptions)
 );
end $$;
revoke all on function alnoor_private.subscriber_reset_preview(uuid) from public,anon,authenticated,service_role;
grant execute on function alnoor_private.subscriber_reset_preview(uuid) to service_role;
create function public.alnoor_it_subscriber_reset_preview(p_actor uuid) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.subscriber_reset_preview(p_actor)$$;
revoke all on function public.alnoor_it_subscriber_reset_preview(uuid) from public,anon,authenticated;
grant execute on function public.alnoor_it_subscriber_reset_preview(uuid) to service_role;

create function alnoor_private.subscriber_reset_confirm(p_actor uuid,p_expected jsonb,p_phrase text) returns jsonb language plpgsql security definer set search_path='' as $$
declare current_counts jsonb; backup uuid:=gen_random_uuid(); actor_name text; actor_number text; backed bigint; removed bigint;
begin
 if p_phrase is distinct from 'حذف جميع المشتركين' or p_actor is null then raise exception 'Invalid confirmation';end if;
 select full_name,coalesce(employee_number,staff_login) into actor_name,actor_number from public.staff_members where user_id=p_actor and active and staff_role='it_admin' for update;
 if not found then raise exception 'Not authorized';end if;
 perform pg_advisory_xact_lock(72053001);
 -- Block concurrent imports, financial writes, citizen links and dependent registrations.
 lock table public.electricity_subscriptions,public.alnoor_account_overview,public.alnoor_import_details,public.alnoor_invoices,public.alnoor_payments,public.alnoor_aged_entries,public.alnoor_readings,public.electricity_meters,public.citizen_subscription_links,public.alnoor_citizen_link_requests,public.alnoor_citizen_tickets,public.alnoor_auditor_import_review_rows,alnoor_private.current_month_billing,alnoor_private.auditor_excel_snapshot_rows,alnoor_private.auditor_excel_registered,alnoor_private.monthly_reading_uploads,alnoor_private.registration_events,alnoor_private.outage_review_events,alnoor_private.outage_review_tasks,alnoor_private.legacy_record_details in share row exclusive mode;
 current_counts:=alnoor_private.subscriber_reset_preview(p_actor);
 if current_counts is distinct from p_expected then raise exception 'Preview changed';end if;
 if (current_counts->>'financial')::bigint>0 then raise exception 'Financial data protected';end if;
 if (current_counts->>'outages')::bigint>0 then raise exception 'Existing outage operations protected';end if;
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
 union all select backup,'legacy_record_details',to_jsonb(t) from alnoor_private.legacy_record_details t where source_kind in ('subscriber','reading');
 get diagnostics backed=row_count;
 if (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table='electricity_subscriptions')<>(current_counts->>'subscribers')::bigint
 or (select count(*) from alnoor_private.subscriber_reset_archive where backup_id=backup and source_table in ('alnoor_auditor_import_review_rows','auditor_excel_snapshot_rows'))<>(current_counts->>'staging')::bigint then raise exception 'Backup verification failed';end if;
 -- Preserve complaints and citizen accounts; only detach old account links.
 update public.alnoor_citizen_tickets set subscription_id=null where subscription_id is not null;
 delete from public.citizen_subscription_links;
 delete from public.alnoor_citizen_link_requests;
 delete from alnoor_private.monthly_reading_uploads;
 delete from alnoor_private.registration_events;
 delete from alnoor_private.auditor_excel_registered;
 delete from alnoor_private.auditor_excel_snapshot_rows;
 delete from public.alnoor_auditor_import_review_rows;
 delete from public.alnoor_import_details;
 delete from public.alnoor_readings;
 delete from public.electricity_meters;
 delete from alnoor_private.legacy_record_details where source_kind in ('subscriber','reading');
 delete from public.electricity_subscriptions;
 get diagnostics removed=row_count;
 if removed<>(current_counts->>'subscribers')::bigint or exists(select 1 from public.electricity_subscriptions) or exists(select 1 from public.alnoor_account_overview) or exists(select 1 from public.citizen_subscription_links) then raise exception 'Reset verification failed';end if;
 insert into alnoor_private.subscriber_reset_audit(id,actor_id,actor_name,actor_number,subscriber_count,staging_count,backup_rows,status)
 values(backup,p_actor,actor_name,actor_number,removed,(current_counts->>'staging')::bigint,backed,'completed');
 return jsonb_build_object('ok',true,'deleted',removed,'remaining',0,'staging_deleted',(current_counts->>'staging')::bigint,'backup_id',backup,'backup_rows',backed,'executed_at',now());
end $$;
revoke all on function alnoor_private.subscriber_reset_confirm(uuid,jsonb,text) from public,anon,authenticated,service_role;
grant execute on function alnoor_private.subscriber_reset_confirm(uuid,jsonb,text) to service_role;
create function public.alnoor_it_subscriber_reset_confirm(p_actor uuid,p_expected jsonb,p_phrase text) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.subscriber_reset_confirm(p_actor,p_expected,p_phrase)$$;
revoke all on function public.alnoor_it_subscriber_reset_confirm(uuid,jsonb,text) from public,anon,authenticated;
grant execute on function public.alnoor_it_subscriber_reset_confirm(uuid,jsonb,text) to service_role;

create function alnoor_private.subscriber_reset_history(p_actor uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if p_actor is null or not exists(select 1 from public.staff_members where user_id=p_actor and active and staff_role='it_admin') then raise exception 'Not authorized';end if;
 return coalesce((select jsonb_agg(to_jsonb(t) order by t.executed_at desc) from (select id,actor_name,actor_number,executed_at,subscriber_count,staging_count,backup_rows,status from alnoor_private.subscriber_reset_audit order by executed_at desc limit 50) t),'[]');
end $$;
revoke all on function alnoor_private.subscriber_reset_history(uuid) from public,anon,authenticated,service_role;
grant execute on function alnoor_private.subscriber_reset_history(uuid) to service_role;
create function public.alnoor_it_subscriber_reset_history(p_actor uuid) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.subscriber_reset_history(p_actor)$$;
revoke all on function public.alnoor_it_subscriber_reset_history(uuid) from public,anon,authenticated;
grant execute on function public.alnoor_it_subscriber_reset_history(uuid) to service_role;
