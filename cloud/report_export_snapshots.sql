-- A short-lived, per-user export snapshot avoids repeating the expensive report query for every page.
create table alnoor_private.report_export_jobs(
 id uuid primary key default gen_random_uuid(),owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 kind text not null,role_key text not null,scope_key text not null,total integer not null check(total>=0),
 created_at timestamptz not null default now(),expires_at timestamptz not null default now()+interval '30 minutes'
);
create index alnoor_report_jobs_owner on alnoor_private.report_export_jobs(owner_id);
create index alnoor_report_jobs_expiry on alnoor_private.report_export_jobs(expires_at);
create table alnoor_private.report_export_rows(
 job_id uuid not null references alnoor_private.report_export_jobs(id) on delete cascade,
 ordinal integer not null check(ordinal>0),payload jsonb not null,primary key(job_id,ordinal)
);
alter table alnoor_private.report_export_jobs enable row level security;
alter table alnoor_private.report_export_rows enable row level security;
revoke all on alnoor_private.report_export_jobs,alnoor_private.report_export_rows from public,anon,authenticated;
grant select,insert,delete on alnoor_private.report_export_jobs to authenticated;
grant select,insert on alnoor_private.report_export_rows to authenticated;
create policy report_jobs_own_read on alnoor_private.report_export_jobs for select to authenticated using(owner_id=(select auth.uid()) and expires_at>now() and alnoor_private.staff_has_role(array[role_key]));
create policy report_jobs_own_insert on alnoor_private.report_export_jobs for insert to authenticated with check(owner_id=(select auth.uid()) and (select alnoor_private.staff_has_role(array['general_manager','district_manager','outages'])) and role_key in ('general_manager','district_manager','outages'));
create policy report_jobs_own_delete on alnoor_private.report_export_jobs for delete to authenticated using(owner_id=(select auth.uid()));
create policy report_rows_own_read on alnoor_private.report_export_rows for select to authenticated using(job_id in(select id from alnoor_private.report_export_jobs where owner_id=(select auth.uid()) and expires_at>now()));
create policy report_rows_own_insert on alnoor_private.report_export_rows for insert to authenticated with check(job_id in(select id from alnoor_private.report_export_jobs where owner_id=(select auth.uid()) and expires_at>now()));

create function alnoor_private.report_scope_key() returns text language sql stable security invoker set search_path='' as $$
 select md5(coalesce(string_agg(area||':'||mahala,',' order by area,mahala),'')) from public.staff_mahala_assignments where staff_user_id=(select auth.uid());
$$;
revoke all on function alnoor_private.report_scope_key() from public,anon,authenticated;
grant execute on function alnoor_private.report_scope_key() to authenticated;
create function alnoor_private.purge_expired_report_jobs() returns void language plpgsql security definer set search_path='' as $$
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['general_manager','district_manager','outages'])) then raise exception 'Not authorized';end if;
 delete from alnoor_private.report_export_jobs where expires_at<now();
end $$;
revoke all on function alnoor_private.purge_expired_report_jobs() from public,anon,authenticated;
grant execute on function alnoor_private.purge_expired_report_jobs() to authenticated;

create function public.alnoor_report_export_page(p_job uuid,p_page int default 1) returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare j alnoor_private.report_export_jobs%rowtype; result jsonb; pages int;
begin
 select * into j from alnoor_private.report_export_jobs where id=p_job and owner_id=(select auth.uid());
 if not found or j.scope_key is distinct from alnoor_private.report_scope_key() then raise exception 'Export expired or not authorized';end if;
 pages:=greatest(1,(j.total+499)/500);
 if p_page is null or p_page<1 or p_page>pages then raise exception 'Invalid export page';end if;
 select coalesce(jsonb_agg(payload order by ordinal),'[]'::jsonb) into result from alnoor_private.report_export_rows where job_id=p_job and ordinal>(p_page-1)*500 and ordinal<=p_page*500;
 return jsonb_build_object('job',p_job,'count',j.total,'pages',pages,'page',p_page,'rows',result);
end $$;
create function public.alnoor_report_export_begin(p_kind text,p_args jsonb default '{}'::jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
declare actor uuid:=(select auth.uid()); staff_role_key text; result jsonb; new_job uuid; total_count int; scope_before text;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['general_manager','district_manager','outages'])) then raise exception 'Not authorized';end if;
 if p_args is null or jsonb_typeof(p_args)<>'object' or octet_length(p_args::text)>4000 then raise exception 'Invalid export filters';end if;
 select staff_role into staff_role_key from public.staff_members where user_id=actor and active;
 if staff_role_key is null then raise exception 'Not authorized';end if;
 scope_before:=alnoor_private.report_scope_key();
 perform pg_advisory_xact_lock(hashtextextended(actor::text,72053010));
 perform alnoor_private.purge_expired_report_jobs();
 -- One active snapshot per actor. No historical business records are changed.
 delete from alnoor_private.report_export_jobs where owner_id=actor;
 case p_kind
 when 'alnoor_aged_report' then result:=alnoor_private.export_aged_rows((p_args->>'p_as_of')::date,(p_args->>'p_from')::date,coalesce((p_args->>'p_min_days')::int,0),coalesce(p_args->>'p_area',''),coalesce(p_args->>'p_mahala',''),coalesce(p_args->>'p_query',''),1);
 when 'alnoor_credit_report' then result:=alnoor_private.export_credit_rows(coalesce(p_args->>'p_area',''),coalesce(p_args->>'p_mahala',''),coalesce(p_args->>'p_query',''),1);
 when 'alnoor_unpaid_report' then result:=alnoor_private.export_unpaid_rows(coalesce(p_args->>'p_area',''),coalesce(p_args->>'p_mahala',''),1);
 when 'alnoor_director_report' then result:=alnoor_private.export_director_rows(p_args->>'p_mode',coalesce(p_args->>'p_query',''),1);
 when 'alnoor_outage_review_list' then result:=alnoor_private.export_outage_rows(p_args->>'p_mode',p_args->>'p_status',coalesce(p_args->>'p_area',''),coalesce(p_args->>'p_mahala',''),coalesce(p_args->>'p_query',''),1);
 when 'alnoor_manager_overdue_review_list' then result:=alnoor_private.export_overdue_rows(coalesce(p_args->>'p_area',''),coalesce(p_args->>'p_mahala',''),coalesce(p_args->>'p_query',''),1);
 when 'alnoor_imported_records_export' then result:=alnoor_private.export_imported_rows(coalesce(p_args->>'p_query',''),1);
 else raise exception 'Unknown report';end case;
 total_count:=(result->>'count')::int;
 if total_count is null or jsonb_typeof(result->'rows')<>'array' or jsonb_array_length(result->'rows')<>total_count or scope_before is distinct from alnoor_private.report_scope_key() then raise exception 'Report count or scope changed';end if;
 insert into alnoor_private.report_export_jobs(owner_id,kind,role_key,scope_key,total) values(actor,p_kind,staff_role_key,scope_before,total_count) returning id into new_job;
 insert into alnoor_private.report_export_rows(job_id,ordinal,payload) select new_job,ordinality::int,value from jsonb_array_elements(result->'rows') with ordinality;
 return public.alnoor_report_export_page(new_job,1);
end $$;
create function public.alnoor_report_export_finish(p_job uuid) returns boolean language plpgsql security invoker set search_path='' as $$
begin
 delete from alnoor_private.report_export_jobs where id=p_job and owner_id=(select auth.uid());return found;
end $$;
revoke all on function public.alnoor_report_export_begin(text,jsonb),public.alnoor_report_export_page(uuid,int),public.alnoor_report_export_finish(uuid) from public,anon,authenticated;
grant execute on function public.alnoor_report_export_begin(text,jsonb),public.alnoor_report_export_page(uuid,int),public.alnoor_report_export_finish(uuid) to authenticated;
